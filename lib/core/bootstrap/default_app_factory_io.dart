import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

import '../../data/repositories/in_memory_auth_repository.dart';
import '../../data/repositories/in_memory_quiz_repository.dart';
import '../../domain/services/quiz_sync_server.dart';
import '../config/app_config.dart';
import '../config/quiz_runtime_config.dart';
import 'compositions/offline_runtime_composition.dart';
import 'compositions/online_runtime_composition.dart';
import 'quiz_core.dart';
import 'runtime_config_loader.dart';

Future<Widget> buildDefaultApp() async {
  final config = await loadRuntimeConfig();
  return buildAppFromConfig(config);
}

Future<Widget> buildAppFromConfig(QuizRuntimeConfig config) async {
  final core = await buildCoreFromConfig(config);
  return core.createQuizScreen();
}

Future<QuizCore> buildCoreFromConfig(QuizRuntimeConfig config) async {
  final desktopHost = !kIsWeb &&
      const {
        TargetPlatform.windows,
        TargetPlatform.macOS,
        TargetPlatform.linux,
      }.contains(defaultTargetPlatform);
  final runtimeConfig = desktopHost
      ? QuizRuntimeConfig.offline(
          settings: config.settings,
          localServerPort: config.localServerPort,
          startLocalServer: true,
        )
      : config;
  AppConfig.localServerPort = runtimeConfig.localServerPort;
  AppConfig.defaultQuestionTime = runtimeConfig.settings.defaultDurationSeconds;
  AppConfig.questionTimeOptions = runtimeConfig.settings.durationOptions;

  final composition = runtimeConfig.isOnline
      ? await buildOnlineRuntimeComposition(runtimeConfig)
      : await buildOfflineRuntimeComposition(runtimeConfig);

  return QuizCore(
    baseConfig: runtimeConfig,
    authRepositoryFactory: composition.createAuthRepository,
    quizRepositoryFactory: composition.createQuizRepository,
    syncServerFactory: composition.createSyncServer,
  );
}

Future<Widget> buildInMemoryApp(QuizRuntimeConfig config) async {
  final core = QuizCore(
    baseConfig: config,
    authRepositoryFactory: () => InMemoryAuthRepository(
      settings: config.settings,
      students: config.students,
    ),
    quizRepositoryFactory: (stateService) => InMemoryQuizRepository(
      stateService: stateService,
      students: config.students,
      quizzes: config.quizzes,
      questions: config.questions,
      initialQuizName: config.initialQuizName,
    ),
    syncServerFactory: () => const HostedQuizSyncServer(serverUrl: ''),
  );
  return core.createQuizScreen();
}
