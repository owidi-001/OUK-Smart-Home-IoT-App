import 'dart:async';
import 'dart:math';

import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

import '../models/connection_status.dart';

/// Raw inbound MQTT message.
class MqttInbound {
  const MqttInbound(this.topic, this.payload, {required this.retained});
  final String topic;
  final String payload;

  /// True when the broker replayed a retained message on (re)subscribe.
  final bool retained;
}

/// Thin lifecycle wrapper around [MqttServerClient]:
/// - one connection, owned here;
/// - reconnects with exponential backoff (1 s → 30 s, jittered);
/// - re-subscribes to [subscriptions] after every successful connect;
/// - exposes link status and inbound messages as broadcast streams.
///
/// Built-in `autoReconnect` is NOT used because it retries without backoff.
class MqttService {
  MqttService({
    required this.host,
    required this.port,
    required this.subscriptions,
    this.clientFactory,
    Random? random,
  }) : _random = random ?? Random();

  final String host;
  final int port;
  final List<String> subscriptions;
  final Random _random;
  final MqttServerClient Function(String clientId)? clientFactory;

  static const _minBackoff = Duration(seconds: 1);
  static const _maxBackoff = Duration(seconds: 30);

  final _statusCtrl = StreamController<LinkStatus>.broadcast();
  final _messagesCtrl = StreamController<MqttInbound>.broadcast();

  MqttServerClient? _client;
  StreamSubscription<List<MqttReceivedMessage<MqttMessage>>>? _updatesSub;
  Timer? _retryTimer;
  Duration _backoff = _minBackoff;
  bool _disposed = false;
  bool _connecting = false;
  LinkStatus _status = LinkStatus.disconnected;

  Stream<LinkStatus> get status => _statusCtrl.stream;
  Stream<MqttInbound> get messages => _messagesCtrl.stream;
  LinkStatus get currentStatus => _status;
  bool get isConnected => _status == LinkStatus.connected;

  void start() {
    if (_disposed || _connecting || _client != null) return;
    unawaited(_connect());
  }

  Future<void> _connect() async {
    if (_disposed) return;
    _connecting = true;
    _setStatus(LinkStatus.connecting);

    // Unique per app instance so two phones never kick each other off the
    // public broker.
    final clientId =
        'ouk-app-${_random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0')}';
    final client =
        clientFactory?.call(clientId) ??
        MqttServerClient.withPort(host, clientId, port);
    client
      ..logging(on: false)
      ..keepAlivePeriod = 20
      ..connectTimeoutPeriod = 8000
      ..autoReconnect = false
      ..setProtocolV311()
      ..onDisconnected = _onDisconnected
      ..connectionMessage = MqttConnectMessage()
          .withClientIdentifier(clientId)
          .startClean();
    _client = client;

    try {
      await client.connect();
    } on Exception {
      // fall through to status check
    }

    _connecting = false;
    if (_disposed) {
      client.disconnect();
      return;
    }
    if (client.connectionStatus?.state != MqttConnectionState.connected) {
      _teardownClient();
      _scheduleReconnect();
      return;
    }

    _backoff = _minBackoff;
    _updatesSub = client.updates?.listen(_onUpdates);
    for (final topic in subscriptions) {
      client.subscribe(topic, MqttQos.atLeastOnce);
    }
    _setStatus(LinkStatus.connected);
  }

  void _onUpdates(List<MqttReceivedMessage<MqttMessage>> batch) {
    for (final m in batch) {
      final msg = m.payload;
      if (msg is! MqttPublishMessage) continue;
      final payload = MqttPublishPayload.bytesToStringAsString(
        msg.payload.message,
      );
      _messagesCtrl.add(
        MqttInbound(m.topic, payload, retained: msg.header?.retain ?? false),
      );
    }
  }

  void _onDisconnected() {
    if (_disposed) return;
    // onDisconnected also fires for failed connect attempts; _connect handles
    // those itself.
    if (_connecting) return;
    _teardownClient();
    _scheduleReconnect();
  }

  void _teardownClient() {
    _updatesSub?.cancel();
    _updatesSub = null;
    _client?.onDisconnected = null;
    _client = null;
    _setStatus(LinkStatus.disconnected);
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    _retryTimer?.cancel();
    final jitterMs = _random.nextInt(500);
    final delay = _backoff + Duration(milliseconds: jitterMs);
    _retryTimer = Timer(delay, () => unawaited(_connect()));
    final next = _backoff * 2;
    _backoff = next > _maxBackoff ? _maxBackoff : next;
  }

  /// Publishes [payload]. Returns false (without throwing) if not connected,
  /// so callers can decide on a fallback.
  bool publish(
    String topic,
    String payload, {
    MqttQos qos = MqttQos.atLeastOnce,
    bool retain = false,
  }) {
    final client = _client;
    if (!isConnected || client == null) return false;
    final builder = MqttClientPayloadBuilder()..addString(payload);
    try {
      client.publishMessage(topic, qos, builder.payload!, retain: retain);
      return true;
    } on Exception {
      return false;
    }
  }

  void _setStatus(LinkStatus s) {
    if (_status == s || _statusCtrl.isClosed) return;
    _status = s;
    _statusCtrl.add(s);
  }

  Future<void> dispose() async {
    _disposed = true;
    _retryTimer?.cancel();
    await _updatesSub?.cancel();
    final client = _client;
    _client = null;
    client?.onDisconnected = null;
    client?.disconnect();
    await _statusCtrl.close();
    await _messagesCtrl.close();
  }
}
