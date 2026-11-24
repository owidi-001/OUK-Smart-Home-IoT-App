import 'dart:async';
import 'dart:convert';

import '../../config/device_config.dart';
import '../models/connection_status.dart';
import '../models/device_command.dart';
import '../models/device_state.dart';
import '../models/json_utils.dart';
import '../models/sensor_data.dart';
import '../services/firebase_service.dart';
import '../services/mqtt_service.dart';
import 'smart_home_repository.dart';

/// Synchronization strategy (documented in README):
///
/// * Commands: published on MQTT `…/cmd` (fast path) AND written to Firebase
///   `control/{target}` (durable path). The ESP32 dedupes by command id, so
///   whichever arrives first wins and the other is ignored.
/// * Confirmed state / telemetry / acks: received from both MQTT and Firebase
///   and merged here; anything that does not supersede the last accepted
///   message (bootId/seq ordering) is dropped, which also removes duplicate
///   and out-of-order MQTT deliveries.
/// * Device availability: MQTT LWT status topic + Firebase heartbeat
///   (`state.serverTs`) + live (non-retained) MQTT traffic.
class SmartHomeRepositoryImpl implements SmartHomeRepository {
  SmartHomeRepositoryImpl({
    required this.config,
    required this.mqtt,
    required this.firebase,
    DateTime Function()? clock,
    this.heartbeatTimeout = const Duration(seconds: 45),
    this.evaluateEvery = const Duration(seconds: 5),
  }) : _clock = clock ?? DateTime.now;

  final DeviceConfig config;
  final MqttService mqtt;
  final FirebaseService firebase;
  final DateTime Function() _clock;
  final Duration heartbeatTimeout;
  final Duration evaluateEvery;

  final _stateCtrl = StreamController<DeviceState>.broadcast();
  final _telemetryCtrl = StreamController<SensorData>.broadcast();
  final _ackCtrl = StreamController<CommandAck>.broadcast();
  final _connCtrl = StreamController<ConnectionSnapshot>.broadcast();
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _evalTimer;

  DeviceState? _lastState;
  SensorData? _lastTelemetry;
  final List<String> _seenAckIds = [];
  static const _ackMemory = 64;

  int _serverOffsetMs = 0;
  String? _mqttDeviceStatus; // "online" | "offline" | null
  DateTime? _lastLiveMqttAt;
  int? _lastFirebaseHeartbeatServerMs;
  LinkStatus _firebaseLink = LinkStatus.connecting;
  ConnectionSnapshot _connection = const ConnectionSnapshot();

  @override
  Stream<DeviceState> get deviceStates => _stateCtrl.stream;
  @override
  Stream<SensorData> get telemetry => _telemetryCtrl.stream;
  @override
  Stream<CommandAck> get acks => _ackCtrl.stream;
  @override
  Stream<ConnectionSnapshot> get connection => _connCtrl.stream;
  @override
  ConnectionSnapshot get currentConnection => _connection;

  @override
  int nowMs() => _clock().millisecondsSinceEpoch + _serverOffsetMs;

  @override
  Future<void> start() async {
    _subs
      ..add(mqtt.status.listen((_) => _evaluateConnection()))
      ..add(mqtt.messages.listen(_onMqttMessage))
      ..add(
        firebase.connectedStream().listen((up) {
          _firebaseLink = up ? LinkStatus.connected : LinkStatus.disconnected;
          _evaluateConnection();
        }, onError: (_) => _setFirebaseDown()),
      )
      ..add(
        firebase.serverTimeOffsetStream().listen(
          (o) => _serverOffsetMs = o,
          onError: (_) {},
        ),
      )
      ..add(
        firebase.stateStream().listen(
          _onFirebaseState,
          onError: (_) => _setFirebaseDown(),
        ),
      )
      ..add(
        firebase.telemetryStream().listen(
          (m) => _acceptTelemetry(SensorData.fromJson(m)),
          onError: (_) => _setFirebaseDown(),
        ),
      );
    _evalTimer = Timer.periodic(evaluateEvery, (_) => _evaluateConnection());
    mqtt.start();
    _evaluateConnection();
  }

  void _setFirebaseDown() {
    _firebaseLink = LinkStatus.disconnected;
    _evaluateConnection();
  }

  // ---------------------------------------------------------------- inbound

  void _onMqttMessage(MqttInbound m) {
    if (m.topic == config.statusTopic) {
      final s = m.payload.trim().toLowerCase();
      if (s == 'online' || s == 'offline') _mqttDeviceStatus = s;
      _evaluateConnection();
      return;
    }

    final json = decodeJsonObject(m.payload);
    if (json == null) return; // malformed payloads are dropped

    var accepted = false;
    if (m.topic == config.stateTopic) {
      accepted = _acceptState(DeviceState.fromJson(json));
    } else if (m.topic == config.telemetryTopic) {
      accepted = _acceptTelemetry(SensorData.fromJson(json));
    } else if (m.topic == config.ackTopic) {
      accepted = _acceptAck(CommandAck.fromJson(json));
    }
    if (accepted && !m.retained) {
      _lastLiveMqttAt = _clock();
      _evaluateConnection();
    }
  }

  void _onFirebaseState(Map<String, dynamic>? json) {
    if (json == null) return;
    final hb = asInt(json['serverTs']);
    if (hb != null) _lastFirebaseHeartbeatServerMs = hb;
    _acceptState(DeviceState.fromJson(json));
    _acceptAck(CommandAck.fromJson(asJsonMap(json['lastAck'])));
    _evaluateConnection();
  }

  bool _acceptState(DeviceState? s) {
    if (s == null || !s.supersedes(_lastState)) return false;
    _lastState = s;
    _stateCtrl.add(s);
    return true;
  }

  bool _acceptTelemetry(SensorData? t) {
    if (t == null || !t.supersedes(_lastTelemetry)) return false;
    _lastTelemetry = t;
    _telemetryCtrl.add(t);
    return true;
  }

  bool _acceptAck(CommandAck? a) {
    if (a == null || _seenAckIds.contains(a.id)) return false;
    _seenAckIds.add(a.id);
    if (_seenAckIds.length > _ackMemory) _seenAckIds.removeAt(0);
    _ackCtrl.add(a);
    return true;
  }

  // ----------------------------------------------------------- availability

  void _evaluateConnection() {
    final now = _clock();
    final mqttLink = mqtt.currentStatus;
    final mqttUp = mqttLink == LinkStatus.connected;

    bool? fbFresh;
    final hb = _lastFirebaseHeartbeatServerMs;
    if (hb != null) {
      final ageMs = now.millisecondsSinceEpoch + _serverOffsetMs - hb;
      fbFresh = ageMs < heartbeatTimeout.inMilliseconds;
    }
    final liveFresh =
        _lastLiveMqttAt != null &&
        now.difference(_lastLiveMqttAt!) < heartbeatTimeout;

    final onlineEvidence =
        (mqttUp && _mqttDeviceStatus == 'online') ||
        fbFresh == true ||
        liveFresh;
    final offlineEvidence =
        (mqttUp && _mqttDeviceStatus == 'offline') || fbFresh == false;

    final device = onlineEvidence
        ? DeviceAvailability.online
        : offlineEvidence
        ? DeviceAvailability.offline
        : DeviceAvailability.unknown;

    final next = ConnectionSnapshot(
      mqtt: mqttLink,
      firebase: _firebaseLink,
      device: device,
    );
    if (next != _connection) {
      _connection = next;
      if (!_connCtrl.isClosed) _connCtrl.add(next);
    }
  }

  // --------------------------------------------------------------- outbound

  @override
  Future<void> sendCommand(DeviceCommand command) async {
    final payload = jsonEncode(command.toJson());
    final viaMqtt = mqtt.publish(config.cmdTopic, payload);

    var viaFirebase = false;
    if (_firebaseLink == LinkStatus.connected) {
      try {
        await firebase.writeCommand(command);
        viaFirebase = true;
      } on Object {
        viaFirebase = false;
      }
    }

    if (!viaMqtt && !viaFirebase) {
      throw const CommandSendException(
        'No connection to the broker or Firebase',
      );
    }
  }

  @override
  Future<void> dispose() async {
    _evalTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await mqtt.dispose();
    await _stateCtrl.close();
    await _telemetryCtrl.close();
    await _ackCtrl.close();
    await _connCtrl.close();
  }
}
