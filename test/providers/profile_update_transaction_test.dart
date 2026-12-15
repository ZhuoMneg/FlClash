@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_profiles.dart';

class _RejectOnceSetup extends SetupAction {
  final List<String> appliedFiles = [];
  late File target;
  final firstApplyStarted = Completer<void>();
  final releaseFirstApply = Completer<void>();
  bool rejectValidation = false;

  @override
  Future<String?> validateUpdatedProfile(
    int profileId,
    String path,
    String ageSecretKey,
  ) async => rejectValidation ? 'invalid candidate' : null;

  @override
  Future<bool> applyProfile({
    bool silence = false,
    bool force = false,
    Future<void> Function()? preloadInvoke,
  }) async {
    appliedFiles.add(await target.readAsString());
    if (appliedFiles.length == 1) {
      firstApplyStarted.complete();
      await releaseFirstApply.future;
    }
    return appliedFiles.length > 1;
  }
}

class _FailRestoreAction extends ProfilesAction {
  String? backupPath;

  @override
  void restoreProfileBackup(File backup, File target) {
    backupPath = backup.path;
    throw const FileSystemException('simulated rename failure');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'com.follow.clash',
      version: '1.0.0',
      buildNumber: '1',
    );
  });

  test(
    'a Core rejection restores the subscription and its success time',
    () async {
      loadAppLocalizations(const Locale('en'));
      final directory = await Directory.systemTemp.createTemp(
        'profile-update-',
      );
      await useAppPaths(directory);
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.write('rules: [MATCH,DIRECT]');
        await request.response.close();
      });
      addTearDown(() async {
        await server.close(force: true);
        HttpOverrides.global = overrides;
        await directory.delete(recursive: true);
      });

      final previousTime = DateTime(2026, 1, 1);
      final profile = Profile(
        id: 91,
        type: ProfileType.url,
        label: 'Subscription',
        url: 'http://127.0.0.1:${server.port}/subscription',
        lastUpdateDate: previousTime,
        autoUpdateDuration: const Duration(hours: 1),
      );
      final target = File(await appPath.getProfilePath('91'))
        ..createSync(recursive: true)
        ..writeAsStringSync('old working config');
      final setup = _RejectOnceSetup()..target = target;
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(() => TestProfiles([profile])),
          currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
          coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
          setupActionProvider.overrideWith(() => setup),
        ],
      );
      ProviderContainer? previousContainer;
      try {
        previousContainer = globalState.container;
      } catch (_) {}
      globalState.container = container;
      addTearDown(() {
        if (previousContainer != null) {
          globalState.container = previousContainer;
        }
      });
      final previousReader = request.replaceReader(container.read);
      addTearDown(() => request.replaceReader(previousReader));
      addTearDown(container.dispose);

      final action = container.read(profilesActionProvider.notifier);
      final first = expectLater(
        action.updateProfile(profile),
        throwsA(isA<MessageException>()),
      );
      await setup.firstApplyStarted.future;
      setup.rejectValidation = true;
      final second = expectLater(
        action.updateProfile(profile),
        throwsA(isA<MessageException>()),
      );
      setup.releaseFirstApply.complete();
      await Future.wait([first, second]);

      expect(setup.appliedFiles, [
        'rules: [MATCH,DIRECT]',
        'old working config',
      ]);
      expect(await target.readAsString(), 'old working config');
      expect(
        container.read(profilesProvider).single.lastUpdateDate,
        previousTime,
      );
    },
  );

  test(
    'a failed restore leaves the previous file at the reported path',
    () async {
      loadAppLocalizations(const Locale('en'));
      final directory = await Directory.systemTemp.createTemp(
        'profile-restore-',
      );
      await useAppPaths(directory);
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.write('rules: [MATCH,DIRECT]');
        await request.response.close();
      });
      addTearDown(() async {
        await server.close(force: true);
        HttpOverrides.global = overrides;
        await directory.delete(recursive: true);
      });
      final profile = Profile(
        id: 92,
        type: ProfileType.url,
        url: 'http://127.0.0.1:${server.port}/subscription',
        autoUpdateDuration: const Duration(hours: 1),
      );
      final target = File(await appPath.getProfilePath('92'))
        ..createSync(recursive: true)
        ..writeAsStringSync('previous working config');
      final setup = _RejectOnceSetup()..target = target;
      final action = _FailRestoreAction();
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(() => TestProfiles([profile])),
          currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
          coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
          setupActionProvider.overrideWith(() => setup),
          profilesActionProvider.overrideWith(() => action),
        ],
      );
      ProviderContainer? previousContainer;
      try {
        previousContainer = globalState.container;
      } catch (_) {}
      globalState.container = container;
      addTearDown(() {
        if (previousContainer != null) {
          globalState.container = previousContainer;
        }
      });
      final previousReader = request.replaceReader(container.read);
      addTearDown(() => request.replaceReader(previousReader));
      addTearDown(container.dispose);
      final result = expectLater(
        container.read(profilesActionProvider.notifier).updateProfile(profile),
        throwsA(
          isA<MessageException>().having(
            (error) => error.message,
            'recovery path',
            contains('.previous'),
          ),
        ),
      );
      await setup.firstApplyStarted.future;
      setup.releaseFirstApply.complete();
      await result;

      expect(action.backupPath, isNotNull);
      expect(
        await File(action.backupPath!).readAsString(),
        'previous working config',
      );
    },
  );

  test(
    'an active subscription stays unchanged when Core is disconnected',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'profile-offline-',
      );
      await useAppPaths(directory);
      addTearDown(() => directory.delete(recursive: true));
      final profile = Profile(
        id: 93,
        type: ProfileType.url,
        url: 'https://example.invalid/subscription',
        lastUpdateDate: DateTime(2026),
        autoUpdateDuration: const Duration(hours: 1),
      );
      final target = File(await appPath.getProfilePath('93'))
        ..createSync(recursive: true)
        ..writeAsStringSync('previous working config');
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(() => TestProfiles([profile])),
          currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
          coreStatusProvider.overrideWithBuild(
            (_, _) => CoreStatus.disconnected,
          ),
        ],
      );
      addTearDown(container.dispose);

      await expectLater(
        container.read(profilesActionProvider.notifier).updateProfile(profile),
        throwsA(isA<StateError>()),
      );

      expect(await target.readAsString(), 'previous working config');
      expect(
        container.read(profilesProvider).single.lastUpdateDate,
        profile.lastUpdateDate,
      );
    },
  );
}
