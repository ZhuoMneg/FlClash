import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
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

class _LockedOriginals extends Fake implements Directory {
  _LockedOriginals(this.path);

  @override
  final String path;

  @override
  Future<bool> exists() async => true;

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async {
    throw FileSystemException('in use', path);
  }
}

class _LockedCache extends Fake implements File {
  _LockedCache(this.path);

  @override
  final String path;

  @override
  Future<File> rename(String newPath) async {
    throw FileSystemException('in use', path);
  }

  @override
  Future<bool> exists() async => true;

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async {
    throw FileSystemException('in use', path);
  }
}

class _RestoreSetup extends SetupAction {
  final applies = <bool>[];

  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {
    applies.add(force);
  }
}

class _BlockedRollback extends Database {
  _BlockedRollback(this.file) : super(NativeDatabase.memory());

  final File file;

  @override
  Future<bool> restore(
    List<Profile> profiles,
    List<Script> scripts,
    List<Rule> rules,
    List<DisabledRule> disabledRules,
    List<ProxyGroup> proxyGroups, {
    List<ClashProvider> clashProviders = const [],
    List<CustomProxy> customProxies = const [],
    List<ProxyDialer> proxyDialers = const [],
    List<MitmModule> mitmModules = const [],
    bool isOverride = false,
  }) async {
    await file.delete();
    await Directory(file.path).create();
    throw StateError('refused');
  }
}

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
      'locked rollback copies do not interrupt committed restore settings',
      () async {
        final incoming = _profile(63, 'Incoming');
        final original = await incoming.file;
        await original.writeAsString('old');
        File(BackupEntries.resolve(kept.path, BackupEntries.profile(63)))
          ..createSync(recursive: true)
          ..writeAsStringSync('new');
        final source = buildContainer();
        source.read(excludeSSIDsProvider.notifier).value = ['home-wifi'];
        final target = buildContainer();
        final parent = Zone.current;
        String? retained;
        await IOOverrides.runZoned(
          () => actionOf(target).applyRestore(
            MigrationData(profiles: [incoming], configMap: configMapOf(source)),
            RestoreOption.all,
            stagingDirPath: kept.path,
          ),
          createDirectory: (path) {
            if (retained == null && basename(path).startsWith('restore-')) {
              retained = path;
              return _LockedOriginals(path);
            }
            return parent.run(() => Directory(path));
          },
        );
        expect((await testDatabase.profilesDao.get(63))?.label, 'Incoming');
        expect(await original.readAsString(), 'new');
        expect(target.read(excludeSSIDsProvider), ['home-wifi']);
        expect(
          await File(
            BackupEntries.resolve(retained!, BackupEntries.profile(63)),
          ).readAsString(),
          'old',
        );
      },
    );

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

    test(
      'zero-byte placeholders are not valid local backup payloads',
      () async {
        final profile = _profile(53, 'Empty');
        await testDatabase.profilesDao.putAll([profile.toCompanion()]);
        final file = await profile.file;
        expect(await file.length(), 0);
        await expectLater(
          backupToKept(actionOf(buildContainer())),
          throwsA(isA<FileSystemException>()),
        );
        File(
          BackupEntries.resolve(kept.path, BackupEntries.profile(53)),
        ).createSync(recursive: true);
        await file.writeAsString('keep');
        await expectLater(
          actionOf(buildContainer()).applyRestore(
            MigrationData(profiles: [profile]),
            RestoreOption.onlyProfiles,
            stagingDirPath: kept.path,
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(await file.readAsString(), 'keep');
      },
    );

    for (final fail in [false, true]) {
      test(
        'missing remote payloads ${fail ? "roll back" : "detach only different sources"}',
        () async {
          final original = Profile.normal(url: 'https://old.test/sub');
          final keptProfile = Profile.normal(url: 'https://keep.test/sub');
          final script = Script.create(label: 'A', url: 'https://old.test/s');
          await testDatabase.profilesDao.putAll([
            original.toCompanion(),
            keptProfile.toCompanion(),
          ]);
          await testDatabase.scriptsDao.putAll([script.toCompanion()]);
          final profileFile = await original.file;
          await profileFile.writeAsString('old');
          final sameFile = await keptProfile.file;
          await sameFile.writeAsString('keep');
          final scriptFile = File(await script.path);
          await scriptFile.safeWriteAsString('old');
          if (fail) {
            await testDatabase.customStatement(
              'CREATE TRIGGER refuse_profiles BEFORE INSERT ON profiles '
              "BEGIN SELECT RAISE(ABORT, 'refused'); END",
            );
          }
          final restore = actionOf(buildContainer()).applyRestore(
            MigrationData(
              profiles: [
                original.copyWith(url: 'https://new.test/sub'),
                keptProfile,
              ],
              scripts: [script.copyWith(url: 'https://new.test/s')],
            ),
            RestoreOption.onlyProfiles,
            stagingDirPath: kept.path,
          );
          if (fail) {
            await expectLater(restore, throwsA(anything));
            expect(await profileFile.readAsString(), 'old');
            expect(await scriptFile.readAsString(), 'old');
          } else {
            await restore;
            expect(await profileFile.exists(), isFalse);
            expect(await scriptFile.exists(), isFalse);
          }
          expect(await sameFile.readAsString(), 'keep');
        },
      );
    }

    test(
      'a missing remote payload cannot discard an unowned local file',
      () async {
        final incoming = Profile.normal(url: 'https://new.test/sub');
        final file = await incoming.file;
        await file.writeAsString('not a cache');
        await expectLater(
          actionOf(buildContainer()).applyRestore(
            MigrationData(profiles: [incoming]),
            RestoreOption.onlyProfiles,
            stagingDirPath: kept.path,
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(await file.readAsString(), 'not a cache');
        expect(await testDatabase.profilesDao.query().get(), isEmpty);
      },
    );

    test('a snapshot cannot lose a deleted local profile silently', () async {
      final profile = _profile(51, 'Local');
      await testDatabase.profilesDao.putAll([profile.toCompanion()]);
      final snapshot = join(kept.path, backupDatabaseName);
      await testDatabase.customStatement('VACUUM INTO ?', [snapshot]);
      await testDatabase.delete(testDatabase.profiles).go();
      await expectLater(
        backupTask((
          archivePath: join(kept.path, 'missing.zip'),
          configMap: const {'version': 1},
          databaseSnapshotPath: snapshot,
          homeDirPath: home.path,
        )),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        actionOf(buildContainer()).applyRestore(
          MigrationData(profiles: [profile]),
          RestoreOption.onlyProfiles,
          stagingDirPath: kept.path,
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(await testDatabase.profilesDao.query().get(), isEmpty);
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

    test(
      'a blocked rollback retains the originals and restores other entries',
      () async {
        final first = _profile(61, 'First');
        final second = _profile(62, 'Second');
        await testDatabase.profilesDao.putAll([
          first.toCompanion(0),
          second.toCompanion(1),
        ]);
        final blocked = await first.file;
        final other = await second.file;
        await blocked.writeAsString('backup first');
        await other.writeAsString('backup second');
        final action = actionOf(buildContainer());
        final archive = await backupToKept(action);
        await blocked.writeAsString('current first');
        await other.writeAsString('current second');
        final failing = _BlockedRollback(blocked);
        database = failing;
        addTearDown(failing.close);
        await expectLater(
          action.restore(RestoreOption.onlyProfiles, (_) async => archive),
          throwsA(
            isA<FileSystemException>().having(
              (error) => File(
                BackupEntries.resolve(
                  error.path!,
                  BackupEntries.profile(first.id),
                ),
              ).readAsStringSync(),
              'retained original',
              'current first',
            ),
          ),
        );
        expect(await other.readAsString(), 'current second');
      },
    );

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
    test(
      'replacing the active profile reapplies the new file even with the same ID',
      () async {
        final setup = _RestoreSetup();
        final target = ProviderContainer(
          overrides: [
            initProvider.overrideWithBuild((_, _) => true),
            setupActionProvider.overrideWith(() => setup),
          ],
        )..listen(configProvider, (_, _) {});
        addTearDown(target.dispose);
        const id = 57;
        final profile = _profile(id, 'Active');
        await testDatabase.profilesDao.putAll([profile.toCompanion()]);
        target.read(currentProfileIdProvider.notifier).value = id;
        final file = await profile.file;
        await file.writeAsString('old');
        final staged = Directory.systemTemp.createTempSync('restored-profile-');
        addTearDown(() => staged.deleteSync(recursive: true));
        File(BackupEntries.resolve(staged.path, BackupEntries.profile(id)))
          ..createSync(recursive: true)
          ..writeAsStringSync('new');
        await actionOf(target).applyRestore(
          MigrationData(profiles: [profile]),
          RestoreOption.onlyProfiles,
          stagingDirPath: staged.path,
        );
        expect(await file.readAsString(), 'new');
        expect(setup.applies, [true]);
        expect(target.read(currentProfileIdProvider), id);
      },
    );

    for (final replace in [true, false]) {
      test(
        'restoring only profiles keeps a valid selection (override: $replace)',
        () async {
          final target = buildContainer();
          await testDatabase.profilesDao.putAll([
            _profile(91, 'Selected').toCompanion(),
          ]);
          target.read(currentProfileIdProvider.notifier).value = 91;
          target
              .read(appSettingProvider.notifier)
              .update(
                (state) => state.copyWith(
                  restoreStrategy: replace
                      ? RestoreStrategy.override
                      : RestoreStrategy.compatible,
                ),
              );
          await actionOf(
            target,
          ).applyRestore(const MigrationData(), RestoreOption.onlyProfiles);
          expect(target.read(currentProfileIdProvider), 91);
          await actionOf(target).applyRestore(
            MigrationData(
              profiles: [_profile(95, 'First'), _profile(94, 'Second')],
            ),
            RestoreOption.onlyProfiles,
          );
          expect(target.read(currentProfileIdProvider), replace ? 95 : 91);
        },
      );
    }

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

    test(
      'an obsolete locked cache does not skip settings or other caches',
      () async {
        const dropped = ClashProvider(
          id: 81,
          label: 'Old',
          url: 'https://example.test/old',
        );
        const incoming = ClashProvider(id: 82, label: 'New');
        await testDatabase.clashProvidersDao.putAll([dropped.toCompanion()]);
        final locked = await dropped.path;
        final compiled = File(await dropped.compiledPath)
          ..createSync(recursive: true);
        final source = buildContainer();
        source.read(excludeSSIDsProvider.notifier).value = ['restored'];
        final target = buildContainer();
        target
            .read(appSettingProvider.notifier)
            .update(
              (state) =>
                  state.copyWith(restoreStrategy: RestoreStrategy.override),
            );
        final parent = Zone.current;
        await IOOverrides.runZoned(
          () => actionOf(target).applyRestore(
            MigrationData(
              clashProviders: [incoming],
              configMap: configMapOf(source),
            ),
            RestoreOption.all,
          ),
          createFile: (path) => path == locked
              ? _LockedCache(path)
              : parent.run(() => File(path)),
        );
        expect(compiled.existsSync(), isFalse);
        expect(target.read(excludeSSIDsProvider), ['restored']);
      },
    );

    test(
      'a locked compiled rule set cannot leave a new source paired with old rules',
      () async {
        const old = ClashProvider(
          id: 83,
          label: 'Old',
          behavior: RuleProviderBehavior.domain,
        );
        final incoming = old.copyWith(label: 'New');
        await testDatabase.clashProvidersDao.putAll([old.toCompanion()]);
        final source = File(await old.path)
          ..createSync(recursive: true)
          ..writeAsStringSync('old');
        final compiled = File(await old.compiledPath)
          ..writeAsStringSync('compiled');
        final kept = Directory.systemTemp.createTempSync('ruleset-stage-');
        addTearDown(() => kept.deleteSync(recursive: true));
        File(BackupEntries.resolve(kept.path, BackupEntries.provider(incoming)))
          ..createSync(recursive: true)
          ..writeAsStringSync('new');
        final parent = Zone.current;
        final target = buildContainer();
        await expectLater(
          IOOverrides.runZoned(
            () => actionOf(target).applyRestore(
              MigrationData(clashProviders: [incoming]),
              RestoreOption.onlyProfiles,
              stagingDirPath: kept.path,
            ),
            createFile: (path) => path == compiled.path
                ? _LockedCache(path)
                : parent.run(() => File(path)),
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(source.readAsStringSync(), 'old');
        expect(compiled.readAsStringSync(), 'compiled');
        expect(
          (await testDatabase.clashProvidersDao.query().get()).single.label,
          'Old',
        );
      },
    );

    test(
      'a rejected restore returns compiled rules with their source',
      () async {
        const old = ClashProvider(
          id: 84,
          label: 'Old',
          behavior: RuleProviderBehavior.domain,
        );
        final incoming = old.copyWith(label: 'New');
        await testDatabase.clashProvidersDao.putAll([old.toCompanion()]);
        final source = File(await old.path)
          ..createSync(recursive: true)
          ..writeAsStringSync('old');
        final compiled = File(await old.corePath)
          ..writeAsStringSync('compiled');
        final staging = Directory.systemTemp.createTempSync('ruleset-stage-');
        addTearDown(() => staging.deleteSync(recursive: true));
        File(
            BackupEntries.resolve(
              staging.path,
              BackupEntries.provider(incoming),
            ),
          )
          ..createSync(recursive: true)
          ..writeAsStringSync('new');
        await testDatabase.customStatement(
          'CREATE TRIGGER refuse_provider BEFORE INSERT ON clash_providers '
          "BEGIN SELECT RAISE(ABORT, 'refused'); END",
        );
        final action = actionOf(buildContainer());
        Future<void> restore() => action.applyRestore(
          MigrationData(clashProviders: [incoming]),
          RestoreOption.onlyProfiles,
          stagingDirPath: staging.path,
        );
        await expectLater(
          restore(),
          throwsA(predicate((error) => '$error'.contains('refused'))),
        );
        expect(source.readAsStringSync(), 'old');
        expect(compiled.readAsStringSync(), 'compiled');
        await testDatabase.customStatement('DROP TRIGGER refuse_provider');
        await restore();
        expect(source.readAsStringSync(), 'new');
        expect(compiled.existsSync(), isFalse);
      },
    );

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
        final localTunnel = NetworkTunnelSettings(
          enabled: true,
          extension: true,
          host: '192.0.2.10',
          port: 27034,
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
      },
    );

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
