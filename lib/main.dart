import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'config/device_config.dart';
import 'data/repositories/history_repository.dart';
import 'data/repositories/smart_home_repository.dart';
import 'data/repositories/smart_home_repository_impl.dart';
import 'data/services/firebase_service.dart';
import 'data/services/mqtt_service.dart';
import 'firebase_options.dart';
import 'pages/history_page.dart';
import 'pages/home_page.dart';
import 'state/cubit/history_cubit.dart';
import 'state/cubit/smart_home_cubit.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  const config = DeviceConfig();
  final firebase = FirebaseService(root: config.firebaseRoot);
  final mqtt = MqttService(
    host: config.mqttHost,
    port: config.mqttPort,
    subscriptions: [
      config.stateTopic,
      config.telemetryTopic,
      config.ackTopic,
      config.statusTopic,
    ],
  );
  final repository = SmartHomeRepositoryImpl(
    config: config,
    mqtt: mqtt,
    firebase: firebase,
  );

  runApp(
    SmartHome(
      repository: repository,
      historyRepository: HistoryRepository(firebase),
      deviceId: config.deviceId,
    ),
  );
}

class SmartHome extends StatelessWidget {
  const SmartHome({
    super.key,
    required this.repository,
    required this.historyRepository,
    this.deviceId = 'esp32-01',
  });

  final SmartHomeRepository repository;
  final HistoryRepository historyRepository;
  final String deviceId;

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<SmartHomeRepository>.value(value: repository),
        RepositoryProvider<HistoryRepository>.value(value: historyRepository),
      ],
      // Single app-wide cubit => single set of listeners; closed (and all
      // subscriptions cancelled) when the provider is disposed.
      child: BlocProvider(
        create: (_) => SmartHomeCubit(repository)..start(),
        child: MaterialApp(
          title: 'OUK Smart Home Project',
          theme: ThemeData(
            colorScheme: .fromSeed(seedColor: Colors.deepPurple),
          ),
          initialRoute: Routes.home,
          routes: {
            Routes.home: (_) => HomePage(deviceId: deviceId),
            Routes.history: (context) => BlocProvider(
              create: (_) =>
                  HistoryCubit(context.read<HistoryRepository>())..load(),
              child: const HistoryPage(),
            ),
          },
        ),
      ),
    );
  }
}
