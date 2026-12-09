import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';
import '../helpers/preferences.dart';

Profile _profile(int id, String label) =>
    Profile(id: id, label: label, autoUpdateDuration: Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database testDatabase;
  late Directory home;

  setUpAll(() async {
    await mockPreferences({'version': 1});
    loadAppLocalizations(const Locale('en'));
    home = Directory.systemTemp.createTempSync('flclash-backup-action-');
    await useAppPaths(home);
  });

  tearDownAll(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  setUp(() {
    testDatabase = Database(NativeDatabase.memory());
    database = testDatabase;
  });

  tearDown(() async {
    await testDatabase.close();
  });

  // AppStateManager's listen keeps the settings alive while a restore awaits.
  ProviderContainer buildContainer() {
    final container = ProviderContainer()..listen(configProvider, (_, _) {});
    addTearDown(container.dispose);
    return container;
  }

  BackupAction actionOf(ProviderContainer container) =>
      container.read(backupActionProvider.notifier);

  Map<String, Object?> configMapOf(ProviderContainer container) =>
      jsonDecode(jsonEncode(container.read(configProvider).toJson()))
          as Map<String, Object?>;

  group('backup and restore round trip', () {
    late Directory kept;

    setUp(() {
      kept = Directory.systemTemp.createTempSync('flclash-backup-kept-');
      addTearDown(() => kept.deleteSync(recursive: true));
    });

    Set<String> workDirs() => home
        .listSync()
        .map((entity) => basename(entity.path))
        .where((name) => name.startsWith('backup'))
        .toSet();

    Future<String> backupToKept(BackupAction action) async {
      final keptPath = join(kept.path, 'kept.zip');
      final delivered = await action.backup((archivePath) async {
        File(archivePath).copySync(keptPath);
        return true;
      });
      expect(delivered, isTrue);
      return keptPath;
    }

    test(
      'refuses to deliver a backup missing a required local profile',
      () async {
        await testDatabase.profilesDao.putAll([
          _profile(1234, 'Missing source').toCompanion(0),
        ]);
        final action = actionOf(buildContainer());
        await expectLater(
          action.backup((_) async => fail('Incomplete backup was delivered')),
          throwsA(isA<BackupException>()),
        );
        expect(workDirs(), isEmpty);
      },
    );

    test('an empty database backup clears rows in override mode', () async {
      final archive = await backupToKept(actionOf(buildContainer()));
      await testDatabase.profilesDao.putAll([
        _profile(1235, 'Remove on override').toCompanion(0),
      ]);
      final target = buildContainer();
      target
          .read(appSettingProvider.notifier)
          .update(
            (state) =>
                state.copyWith(restoreStrategy: RestoreStrategy.override),
          );
      expect(
        await actionOf(
          target,
        ).restore(RestoreOption.onlyProfiles, (_) async => archive),
        isTrue,
      );
      expect(await testDatabase.profilesDao.query().get(), isEmpty);
    });

    test('restores the rows, files and settings a backup carries', () async {
      await testDatabase.profilesDao.putAll([
        _profile(1, 'Backed up').toCompanion(0),
      ]);
      final profileFile = File(await appPath.getProfilePath('1'))
        ..createSync(recursive: true)
        ..writeAsStringSync('proxies: []');
      final source = buildContainer();
      source.read(excludeSSIDsProvider.notifier).value = ['home-wifi'];
      final archivePath = await backupToKept(actionOf(source));

      await testDatabase.delete(testDatabase.profiles).go();
      profileFile.deleteSync();
      final target = buildContainer();
      final restored = await actionOf(
        target,
      ).restore(RestoreOption.all, (_) async => archivePath);

      expect(restored, isTrue);
      final stored = await testDatabase.profilesDao.query().get();
      expect(stored.map((item) => item.label), ['Backed up']);
      expect(profileFile.readAsStringSync(), 'proxies: []');
      expect(target.read(excludeSSIDsProvider), ['home-wifi']);
      expect(workDirs(), isEmpty);
    });

    test('restores imported icon sets from the database snapshot', () async {
      const iconSet = IconSet(
        id: 71,
        name: 'Local icons',
        icons: [IconSetIcon(name: 'Home', url: 'https://example.com/home.png')],
      );
      await testDatabase.iconSetsDao.putAll([iconSet.toCompanion()]);
      final archive = await backupToKept(actionOf(buildContainer()));
      await testDatabase.delete(testDatabase.iconSets).go();

      final restored = await actionOf(
        buildContainer(),
      ).restore(RestoreOption.all, (_) async => archive);

      expect(restored, isTrue);
      expect(await testDatabase.iconSetsDao.query().get(), [iconSet]);
    });

    test('removes old cache when a URL profile backup has no file', () async {
      final profile = _profile(
        81,
        'Restored',
      ).copyWith(type: ProfileType.url, url: 'https://example.com/new.yaml');
      await testDatabase.profilesDao.putAll([profile.toCompanion()]);
      final oldFile = File(await appPath.getProfilePath('81'));
      if (oldFile.existsSync()) oldFile.deleteSync();
      final archive = await backupToKept(actionOf(buildContainer()));
      oldFile
        ..createSync(recursive: true)
        ..writeAsStringSync('old subscription');

      final restored = await actionOf(
        buildContainer(),
      ).restore(RestoreOption.onlyProfiles, (_) async => archive);

      expect(restored, isTrue);
      expect(oldFile.existsSync(), isFalse);
      expect(
        (await testDatabase.profilesDao.query().get()).single.url,
        profile.url,
      );
    });

    test('brings back the attachments of local modules and cleans the '
        'rest', () async {
      final module = MitmModule(
        id: 9,
        name: 'Mine',
        resources: const {'own.json': 'own.json'},
        lastUpdateTime: DateTime(2026),
      );
      await testDatabase.mitmModulesDao.putAll([module.toCompanion()]);
      File(join(home.path, 'mitm', 'modules', module.fileName))
        ..createSync(recursive: true)
        ..writeAsStringSync('[Map Local]\n^https://a data="own.json"\n');
      final resources = join(home.path, 'mitm', 'resources');
      final own = File(join(resources, 'own.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync('{}');
      final archivePath = await backupToKept(actionOf(buildContainer()));

      own.deleteSync();
      final stale = File(join(resources, 'stale.json'))..writeAsStringSync('');
      final target = buildContainer();
      final restored = await actionOf(
        target,
      ).restore(RestoreOption.all, (_) async => archivePath);

      expect(restored, isTrue);
      expect(own.readAsStringSync(), '{}');
      expect(stale.existsSync(), isFalse);
    });

    test('removes the work directory when delivery fails', () async {
      final container = buildContainer();

      await expectLater(
        actionOf(
          container,
        ).backup((_) async => throw const SocketException('offline')),
        throwsA(isA<SocketException>()),
      );

      expect(workDirs(), isEmpty);
    });

    test('a cancelled fetch changes nothing', () async {
      final container = buildContainer();

      final restored = await actionOf(
        container,
      ).restore(RestoreOption.all, (_) async => null);

      expect(restored, isFalse);
    });

    test('an unreadable archive is reported and changes nothing', () async {
      await testDatabase.profilesDao.putAll([
        _profile(9, 'Pre-existing').toCompanion(0),
      ]);
      final bogus = File(join(kept.path, 'bogus.zip'))
        ..writeAsStringSync('not a zip');
      final container = buildContainer();

      await expectLater(
        actionOf(container).restore(RestoreOption.all, (_) async => bogus.path),
        throwsA(
          isA<MessageException>().having(
            (error) => error.message,
            'message',
            currentAppLocalizations.invalidBackupFile,
          ),
        ),
      );

      final stored = await testDatabase.profilesDao.query().get();
      expect(stored.map((item) => item.label), ['Pre-existing']);
      expect(workDirs(), isEmpty);
    });

    test('removes the staging an earlier version left behind', () async {
      final legacyArchive = File(join(home.path, 'backup.zip'))
        ..writeAsStringSync('stale');
      final legacyStaging = Directory(join(home.path, 'restore'))..createSync();
      final container = buildContainer();

      await actionOf(container).restore(RestoreOption.all, (_) async => null);

      expect(legacyArchive.existsSync(), isFalse);
      expect(legacyStaging.existsSync(), isFalse);
    });
  });

  group('applyRestore writes the database', () {
    test('inserts the profiles the backup carries', () async {
      final container = buildContainer();

      await actionOf(container).applyRestore(
        MigrationData(profiles: [_profile(1, 'From backup')]),
        RestoreOption.onlyProfiles,
      );

      final stored = await testDatabase.profilesDao.query().get();
      expect(stored.map((item) => item.label), ['From backup']);
    });

    test('an override restore drops profiles the backup omits', () async {
      final container = buildContainer();
      await testDatabase.profilesDao.putAll([
        _profile(9, 'Pre-existing').toCompanion(0),
      ]);
      container
          .read(appSettingProvider.notifier)
          .update(
            (state) =>
                state.copyWith(restoreStrategy: RestoreStrategy.override),
          );

      await actionOf(container).applyRestore(
        MigrationData(profiles: [_profile(1, 'From backup')]),
        RestoreOption.onlyProfiles,
      );

      final stored = await testDatabase.profilesDao.query().get();
      expect(stored.map((item) => item.label), ['From backup']);
    });

    test('a compatible restore keeps profiles the backup omits', () async {
      final container = buildContainer();
      await testDatabase.profilesDao.putAll([
        _profile(9, 'Pre-existing').toCompanion(0),
      ]);
      container
          .read(appSettingProvider.notifier)
          .update(
            (state) =>
                state.copyWith(restoreStrategy: RestoreStrategy.compatible),
          );

      await actionOf(container).applyRestore(
        MigrationData(profiles: [_profile(1, 'From backup')]),
        RestoreOption.onlyProfiles,
      );

      final stored = await testDatabase.profilesDao.query().get();
      expect(stored.map((item) => item.label).toSet(), {
        'Pre-existing',
        'From backup',
      });
    });

    test('a restore drops the cache of a provider it replaced', () async {
      const dropped = ClashProvider(
        id: 5,
        label: 'Dropped',
        url: 'https://example.com/dropped.yaml',
      );
      const kept = ClashProvider(id: 6, label: 'Kept');
      await testDatabase.clashProvidersDao.putAll(
        [dropped, kept].map((item) => item.toCompanion()),
      );
      for (final path in [
        await dropped.path,
        await dropped.compiledPath,
        await kept.path,
        await kept.compiledPath,
      ]) {
        File(path).createSync(recursive: true);
      }
      final container = buildContainer();
      container
          .read(appSettingProvider.notifier)
          .update(
            (state) =>
                state.copyWith(restoreStrategy: RestoreStrategy.override),
          );

      await actionOf(container).applyRestore(
        const MigrationData(clashProviders: [kept]),
        RestoreOption.onlyProfiles,
      );

      expect(File(await dropped.path).existsSync(), isFalse);
      expect(File(await dropped.compiledPath).existsSync(), isFalse);
      expect(File(await kept.path).existsSync(), isTrue);
      expect(
        File(await kept.compiledPath).existsSync(),
        isFalse,
        reason: 'the restored source is compiled again on first use',
      );
    });

    test('rows that fail to restore take their files back out', () async {
      final replaced = File(await appPath.getProfilePath('41'))
        ..createSync(recursive: true)
        ..writeAsStringSync('current');
      final added = File(await appPath.getProfilePath('42'));
      final staging = Directory.systemTemp.createTempSync('flclash-staging-');
      addTearDown(() => staging.deleteSync(recursive: true));
      for (final id in [41, 42]) {
        File(BackupEntries.resolve(staging.path, BackupEntries.profile(id)))
          ..createSync(recursive: true)
          ..writeAsStringSync('from backup');
      }
      await testDatabase.customStatement(
        'CREATE TRIGGER refuse_profiles BEFORE INSERT ON profiles '
        "BEGIN SELECT RAISE(ABORT, 'refused'); END",
      );

      await expectLater(
        actionOf(buildContainer()).applyRestore(
          MigrationData(profiles: [_profile(41, 'One'), _profile(42, 'Two')]),
          RestoreOption.onlyProfiles,
          stagingDirPath: staging.path,
        ),
        throwsA(anything),
      );

      expect(replaced.readAsStringSync(), 'current');
      expect(added.existsSync(), isFalse);
    });

    test('a backup carrying only proxy groups still writes them', () async {
      await testDatabase.profiles.put(
        const Profile(id: 7, autoUpdateDuration: Duration.zero).toCompanion(),
      );
      final container = buildContainer();

      await actionOf(container).applyRestore(
        const MigrationData(
          proxyGroups: [
            ProxyGroup(
              id: 1,
              profileId: 7,
              name: 'Selector',
              type: GroupType.Selector,
            ),
          ],
        ),
        RestoreOption.onlyProfiles,
      );

      final stored = await testDatabase.proxyGroupsDao.query(7).get();
      expect(
        stored.map((item) => item.name),
        ['Selector'],
        reason:
            'proxyGroups belongs in the guard that decides whether the batch '
            'runs, not only in the batch body',
      );
    });
  });

  group('applyRestore writes the settings providers', () {
    final localTunnel = NetworkTunnelSettings(
      host: '192.0.2.10',
      pin: 'a' * 64,
      token: 't' * 48,
      privateKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
      publicKey: 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=',
      ip: '10.203.77.2',
      dns: '10.203.77.1',
      profileId: 1,
      fallbacks: [
        NetworkTunnelDirectory(
          host: '198.51.100.20',
          pin: 'b' * 64,
          token: 'f' * 48,
        ),
      ],
    );

    test('restores every settings provider the config carries', () async {
      final source = buildContainer();
      source
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(autoLaunch: true));
      source.read(currentProfileIdProvider.notifier).value = 42;
      source
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mixedPort: 7899));
      final configMap = configMapOf(source);

      final target = buildContainer();
      await actionOf(
        target,
      ).applyRestore(MigrationData(configMap: configMap), RestoreOption.all);

      expect(target.read(currentProfileIdProvider), 42);
      expect(target.read(appSettingProvider).autoLaunch, isTrue);
      expect(target.read(patchClashConfigProvider).mixedPort, 7899);
    });

    test(
      'a backup holding a mixed port of 0 restores the default and says so',
      () async {
        final configMap = configMapOf(buildContainer());
        (configMap['patchClashConfig']! as Map<String, Object?>)['mixed-port'] =
            0;
        final banners = <String>[];
        final print = debugPrint;
        debugPrint = (message, {wrapWidth}) => banners.add(message ?? '');
        addTearDown(() => debugPrint = print);
        final target = buildContainer();
        target
            .read(patchClashConfigProvider.notifier)
            .update((state) => state.copyWith(mixedPort: 7899));

        await actionOf(
          target,
        ).applyRestore(MigrationData(configMap: configMap), RestoreOption.all);

        expect(
          target.read(patchClashConfigProvider).mixedPort,
          defaultMixedPort,
        );
        expect(
          banners,
          contains(
            '[APP] banner: The mixed port cannot be 0, so it was set back to 7890',
          ),
        );
      },
    );

    test('keeps the bound WebDAV account when the backup has none', () async {
      final configMap = configMapOf(buildContainer());
      const dav = DAVProps(uri: 'https://dav.example', user: 'me');
      final target = buildContainer();
      target.read(davSettingProvider.notifier).value = dav;

      await actionOf(
        target,
      ).applyRestore(MigrationData(configMap: configMap), RestoreOption.all);

      expect(target.read(davSettingProvider), dav);
    });

    test(
      'strips tunnel secrets on backup and keeps local tunnel on restore',
      () async {
        final tempDir = Directory.systemTemp.createTempSync('flclash-tunnel-');
        addTearDown(() => tempDir.deleteSync(recursive: true));
        final source = buildContainer();
        source
            .read(networkSettingProvider.notifier)
            .update((state) => state.copyWith(networkTunnel: localTunnel));
        final archivePath = join(tempDir.path, 'tunnel-stripped.zip');
        final delivered = await actionOf(source).backup((path) async {
          File(path).copySync(archivePath);
          return true;
        });
        expect(delivered, isTrue);

        final data = await readBackupArchive(
          archivePath: archivePath,
          stagingDirPath: join(tempDir.path, 'staging'),
        );
        final restoredConfig = Config.fromJson(data.configMap!);
        final backupTunnel = restoredConfig.networkProps.networkTunnel;
        expect(backupTunnel.configured, isFalse);
        expect(backupTunnel.privateKey, isEmpty);
        expect(backupTunnel.token, isEmpty);
        expect(backupTunnel.fallbacks, isEmpty);

        final target = buildContainer();
        target
            .read(networkSettingProvider.notifier)
            .update((state) => state.copyWith(networkTunnel: localTunnel));
        await actionOf(target).applyRestore(data, RestoreOption.all);
        expect(target.read(networkSettingProvider).networkTunnel, localTunnel);

        final network =
            data.configMap!['networkProps']! as Map<String, Object?>;
        network['networkTunnel'] = <String, Object?>{};
        await actionOf(target).applyRestore(data, RestoreOption.all);
        expect(target.read(networkSettingProvider).networkTunnel, localTunnel);
      },
    );

    test(
      'rejects partial or malformed tunnels before restoring files or rows',
      () async {
        final target = buildContainer();
        target
            .read(networkSettingProvider.notifier)
            .update((state) => state.copyWith(networkTunnel: localTunnel));
        final configMap = configMapOf(target);
        final network = configMap['networkProps']! as Map<String, Object?>;
        const id = 459;
        await testDatabase.profilesDao.putAll([
          _profile(id, 'Existing').toCompanion(0),
        ]);
        final file = File(await appPath.getProfilePath('$id'))
          ..createSync(recursive: true)
          ..writeAsStringSync('current');
        final staging = Directory.systemTemp.createTempSync('flclash-staging-');
        addTearDown(() => staging.deleteSync(recursive: true));
        File(BackupEntries.resolve(staging.path, BackupEntries.profile(id)))
          ..createSync(recursive: true)
          ..writeAsStringSync('from backup');

        for (final invalid in [
          {
            'host': localTunnel.host,
            'token': localTunnel.token,
            'privateKey': localTunnel.privateKey,
          },
          {'host': 123},
          {'port': 0},
          {'port': 12345},
          {...localTunnel.toJson(), 'profileId': 1.5},
        ]) {
          network['networkTunnel'] = invalid;
          await expectLater(
            actionOf(target).applyRestore(
              MigrationData(
                configMap: configMap,
                profiles: [_profile(id, 'Replacement')],
              ),
              RestoreOption.all,
              stagingDirPath: staging.path,
            ),
            throwsA(
              isA<BackupException>().having(
                (error) => error.failure,
                'failure',
                BackupFailure.invalid,
              ),
            ),
          );
          expect(file.readAsStringSync(), 'current');
          expect(
            (await testDatabase.profilesDao.query().get()).single.label,
            'Existing',
          );
          expect(
            target.read(networkSettingProvider).networkTunnel,
            localTunnel,
          );
        }
      },
    );

    test('replaces local credentials with a complete backup tunnel', () async {
      final target = buildContainer();
      target
          .read(networkSettingProvider.notifier)
          .update((state) => state.copyWith(networkTunnel: localTunnel));
      final imported = localTunnel.copyWith(
        host: '203.0.113.25',
        token: 'r' * 48,
        enabled: false,
        profileId: 20,
      );
      final configMap = configMapOf(target);
      (configMap['networkProps']! as Map<String, Object?>)['networkTunnel'] =
          imported.toJson();

      await actionOf(
        target,
      ).applyRestore(MigrationData(configMap: configMap), RestoreOption.all);

      expect(target.read(networkSettingProvider).networkTunnel, imported);
    });

    test('keeps the picked apps when the backup lists none', () async {
      final configMap = configMapOf(buildContainer());
      const picked = AccessControlProps(
        enable: true,
        mode: AccessControlMode.acceptSelected,
        acceptList: ['com.example.browser'],
      );
      final target = buildContainer();
      target
          .read(vpnSettingProvider.notifier)
          .update((state) => state.copyWith(accessControlProps: picked));

      await actionOf(
        target,
      ).applyRestore(MigrationData(configMap: configMap), RestoreOption.all);

      expect(target.read(vpnSettingProvider).accessControlProps, picked);
    });

    test('takes the apps a backup lists from another phone', () async {
      const listed = AccessControlProps(
        enable: true,
        rejectList: ['com.example.bank'],
      );
      final source = buildContainer();
      source
          .read(vpnSettingProvider.notifier)
          .update((state) => state.copyWith(accessControlProps: listed));
      final configMap = configMapOf(source);
      final target = buildContainer();
      target
          .read(vpnSettingProvider.notifier)
          .update(
            (state) => state.copyWith(
              accessControlProps: const AccessControlProps(
                acceptList: ['com.example.browser'],
              ),
            ),
          );

      await actionOf(
        target,
      ).applyRestore(MigrationData(configMap: configMap), RestoreOption.all);

      expect(target.read(vpnSettingProvider).accessControlProps, listed);
    });

    test('leaves the settings untouched for an onlyProfiles restore', () async {
      final source = buildContainer();
      source.read(currentProfileIdProvider.notifier).value = 42;
      final configMap = configMapOf(source);

      final target = buildContainer();
      final before = target.read(currentProfileIdProvider);

      await actionOf(target).applyRestore(
        MigrationData(configMap: configMap, profiles: [_profile(1, 'P')]),
        RestoreOption.onlyProfiles,
      );

      expect(target.read(currentProfileIdProvider), before);
      expect(await testDatabase.profilesDao.query().get(), hasLength(1));
    });

    test('a backup without a config still restores the database', () async {
      final container = buildContainer();
      final before = container.read(currentProfileIdProvider);

      await actionOf(container).applyRestore(
        MigrationData(profiles: [_profile(1, 'P')]),
        RestoreOption.all,
      );

      expect(container.read(currentProfileIdProvider), before);
      expect(await testDatabase.profilesDao.query().get(), hasLength(1));
    });
  });

  group('a config with unreadable values', () {
    test('restores the rest without keeping a dropped profile', () async {
      final container = buildContainer();
      await testDatabase.profilesDao.putAll([
        _profile(9, 'Pre-existing').toCompanion(0),
      ]);
      container.read(currentProfileIdProvider.notifier).value = 9;
      container
          .read(appSettingProvider.notifier)
          .update(
            (state) =>
                state.copyWith(restoreStrategy: RestoreStrategy.override),
          );

      await actionOf(container).applyRestore(
        MigrationData(
          configMap: const {
            'currentProfileId': 'not an int',
            'appSettingProps': {'hideIp': true},
          },
          profiles: [_profile(1, 'From backup')],
        ),
        RestoreOption.all,
      );

      final stored = await testDatabase.profilesDao.query().get();
      expect(stored.map((item) => item.label), ['From backup']);
      expect(container.read(currentProfileIdProvider), isNull);
      expect(container.read(appSettingProvider).hideIp, true);
    });
  });
}
