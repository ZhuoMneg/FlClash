import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:yaml/yaml.dart';

import '../helpers/app_paths.dart';
import '../helpers/downloads.dart';
import '../helpers/preferences.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

class _LockedProfileFile extends Fake implements File {
  @override
  Future<bool> exists() async => true;

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async {
    throw const FileSystemException('in use');
  }
}

class _BlockedRestore extends TestProfiles {
  _BlockedRestore(Profile profile) : super([profile]);

  @override
  Future<void> putAndWait(Profile profile) async {
    final file = await profile.file;
    await file.delete();
    await Directory(file.path).create();
    throw StateError('refused');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late _MockCoreHandlerInterface core;
  late ProviderContainer container;

  setUpAll(() async {
    loadAppLocalizations(const Locale('en'));
    home = Directory.systemTemp.createTempSync('flclash-profiles-action-');
    await useAppPaths(home);
  });

  tearDownAll(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  setUp(() {
    core = _MockCoreHandlerInterface();
    when(() => core.validateConfig(any())).thenAnswer((_) async => null);
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
  });

  void decodesTo(String link, List<Map<String, dynamic>> proxies) {
    when(
      () => core.decodeShareLinks([link]),
    ).thenAnswer((_) async => [proxies]);
  }

  Future<void> pumpHost(WidgetTester tester) async {
    const size = Size(1200, 1000);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container.read(viewSizeProvider.notifier).value = size;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: SizedBox()),
      ),
    );
  }

  Future<List<Map>> savedProxies(Profile profile) async {
    final config = loadYaml(await (await profile.file).readAsString()) as Map;
    return [for (final proxy in config['proxies'] as List) proxy as Map];
  }

  for (final deleted in [false, true]) {
    test(
      'a file edit finishing after ${deleted ? "deletion" : "selection"} preserves the newer state',
      () async {
        final original = Profile.normal(label: 'original');
        final profiles = container.read(profilesProvider.notifier)
          ..put(original);
        final entered = Completer<void>();
        final resume = Completer<void>();
        when(() => core.validateConfig(any())).thenAnswer((_) async {
          entered.complete();
          await resume.future;
          return null;
        });
        final action = container.read(profilesActionProvider.notifier);
        final save = action.saveEditedProfile(
          original,
          original.copyWith(label: 'edited'),
          Uint8List.fromList('proxies: []'.codeUnits),
        );
        await entered.future;
        if (deleted) {
          await profiles.del(original.id);
        } else {
          action.setSelection(original.id, 'group', 'choice');
        }
        final file = File(await appPath.getProfilePath(original.id.toString()));
        resume.complete();
        if (deleted) {
          await expectLater(save, throwsA(isA<MessageException>()));
          expect(container.read(profilesProvider), isEmpty);
          expect(await file.exists(), isFalse);
        } else {
          await save;
          final stored = container.read(profilesProvider).single;
          expect(stored.label, 'edited');
          expect(stored.selectedMap, {'group': 'choice'});
          expect(await file.readAsString(), 'proxies: []');
        }
      },
    );
  }

  test(
    'a blocked rollback leaves the previous file at the reported path',
    () async {
      final a = Profile.normal(label: 'original');
      final file = await a.file;
      await file.writeAsString('original');
      final blocked = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(() => _BlockedRestore(a)),
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        ],
      );
      addTearDown(blocked.dispose);
      final operation = blocked
          .read(profilesActionProvider.notifier)
          .saveEditedProfile(a, a, Uint8List.fromList('replaced'.codeUnits));
      await expectLater(
        operation,
        throwsA(
          isA<FileSystemException>().having(
            (error) => File(error.path!).readAsStringSync(),
            'previous file',
            'original',
          ),
        ),
      );
    },
  );

  Future<HttpServer> serveSubscriptions() async {
    useLoopbackDownloads();
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'com.follow.clash',
      version: '1.0.0',
      buildNumber: '1',
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    return server;
  }

  test('only a saved source without a file may rebase an open form', () async {
    final server = await serveSubscriptions();
    server.listen((request) async => request.response.close());
    final url = 'http://127.0.0.1:${server.port}';
    final profile = Profile.normal(url: '$url/before');
    final action = container.read(profilesActionProvider.notifier);
    action.putProfile(profile);
    final file = await profile.file;
    final accepted = <Profile>[];
    Future<void> fail(String path) => expectLater(
      action.updateProfile(
        profile.copyWith(url: '$url/$path'),
        onEditPending: accepted.add,
      ),
      throwsA(isA<MessageException>()),
    );
    await fail('empty');
    expect(accepted.single.url, '$url/empty');
    expect(container.read(profilesProvider).single, accepted.single);
    await file.writeAsString('cached');
    await fail('other');
    expect(accepted, hasLength(1));
    expect(container.read(profilesProvider).single, accepted.single);
    expect(await file.readAsString(), 'cached');
  });

  test('a locked YAML cannot leave a deleted profile active', () async {
    final first = Profile.normal(label: 'removed');
    final second = Profile.normal(label: 'remaining');
    final action = container.read(profilesActionProvider.notifier);
    action.putProfile(first);
    action.putProfile(second);
    when(() => core.clearEffect(first.id)).thenAnswer((_) async {});
    final path = await appPath.getProfilePath(first.id.toString());
    final parent = Zone.current;
    await expectLater(
      IOOverrides.runZoned(
        () => action.deleteProfile(first.id),
        createFile: (name) =>
            name == path ? _LockedProfileFile() : parent.run(() => File(name)),
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(container.read(profilesProvider), [second]);
    expect(container.read(currentProfileIdProvider), second.id);
    verify(() => core.clearEffect(first.id)).called(1);
  });

  test('a profile save can start after a whole-second read-back', () async {
    final stored = Profile.normal().copyWith(lastUpdateDate: DateTime(2026));
    final original = stored.copyWith(
      lastUpdateDate: DateTime(2026, 1, 1, 0, 0, 0, 69),
    );
    container.read(profilesProvider.notifier).put(stored);
    final action = container.read(profilesActionProvider.notifier);
    await action.saveEditedProfile(
      original,
      original,
      Uint8List.fromList('valid'.codeUnits),
    );
    expect(await (await stored.file).readAsString(), 'valid');
    await expectLater(
      action.saveEditedProfile(
        original,
        original,
        Uint8List.fromList('stale'.codeUnits),
      ),
      throwsA(isA<MessageException>()),
    );
    expect(await (await stored.file).readAsString(), 'valid');
  });

  for (final remote in [false, true]) {
    test(
      'a later ${remote ? "URL" : "file"} edit wins even when the earlier file validates first',
      () async {
        final server = await serveSubscriptions();
        final entered = [Completer<void>(), Completer<void>()];
        final release = [Completer<void>(), Completer<void>()];
        var validations = 0;
        when(() => core.validateConfig(any())).thenAnswer((_) async {
          final index = validations++;
          if (remote && index == 1) return null;
          entered[index].complete();
          await release[index].future;
          return null;
        });
        server.listen((request) async {
          entered[1].complete();
          await release[1].future;
          request.response.write('later');
          await request.response.close();
        });
        final source = 'http://127.0.0.1:${server.port}';
        final profile = Profile.normal(url: '$source/a').copyWith(scriptId: 5);
        container.read(profilesProvider.notifier).put(profile);
        container.read(currentProfileIdProvider.notifier).value = profile.id;
        final file = await profile.file;
        await file.writeAsString('original');
        final action = container.read(profilesActionProvider.notifier);
        Future<Profile> save(String text) => action.saveEditedProfile(
          profile,
          profile,
          Uint8List.fromList(text.codeUnits),
        );
        final first = expectLater(
          save('earlier'),
          throwsA(isA<MessageException>()),
        );
        await entered[0].future;
        final last = remote
            ? action.updateProfile(profile.copyWith(url: '$source/b'))
            : save('later').then((_) => true);
        await entered[1].future;
        release[0].complete();
        try {
          await first;
          expect(await file.readAsString(), 'original');
        } finally {
          release[1].complete();
          expect(await last, isTrue);
          debouncer.cancel(FunctionTag.applyProfile);
        }
        expect(await file.readAsString(), 'later');
        expect(
          container.read(profilesProvider).single.url,
          remote ? '$source/b' : '$source/a',
        );
      },
    );
  }

  test(
    'a queued edit survives the previous save reading back in whole seconds',
    () async {
      final database = db.Database(NativeDatabase.memory());
      db.database = database;
      addTearDown(database.close);
      final server = await serveSubscriptions();
      final release = Completer<void>();
      server.listen((request) async {
        if (request.uri.path == '/c') await release.future;
        request.response.write(request.uri.path);
        await request.response.close();
      });
      final url = 'http://127.0.0.1:${server.port}';
      final profile = Profile.normal(url: '$url/a').copyWith(scriptId: 5);
      await database.profilesDao.putAll([profile.toCompanion()]);
      final file = await profile.file;
      await file.writeAsString('/a');
      final real = ProviderContainer(
        overrides: [
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        ],
      );
      addTearDown(real.dispose);
      globalState.container = real;
      real.read(currentProfileIdProvider.notifier).value = profile.id;
      final action = real.read(profilesActionProvider.notifier);
      final nextEdit = Completer<bool>();
      real.listen(profilesProvider, (_, next) {
        final current = next.singleOrNull;
        if (current?.url == '$url/b' && !nextEdit.isCompleted) {
          nextEdit.complete(
            action.updateProfile(current!.copyWith(url: '$url/c')),
          );
        }
      });
      await real.read(profilesStreamProvider.future);
      final firstSaved = await action.updateProfile(
        profile.copyWith(url: '$url/b'),
      );
      await pumpEventQueue();
      expect(real.read(profilesProvider).single.lastUpdateDate!.millisecond, 0);
      release.complete();
      final saved = await nextEdit.future;
      debouncer.cancel(FunctionTag.applyProfile);
      expect(firstSaved, isTrue);
      expect(saved, isTrue);
      expect((await database.profilesDao.get(profile.id))!.url, '$url/c');
      expect(await file.readAsString(), '/c');
    },
  );

  for (final replace in [true, false]) {
    test(
      'an override ${replace ? "removing a profile" : "with only settings"} settles a delayed edit against the committed rows',
      () async {
        final database = db.Database(NativeDatabase.memory());
        db.database = database;
        addTearDown(database.close);
        await mockPreferences({'version': 1});
        final profile = Profile.normal(label: 'Before');
        await database.profilesDao.putAll([profile.toCompanion()]);
        final file = await profile.file;
        await file.writeAsString('original');
        final scoped = ProviderContainer(
          overrides: [
            profilesStreamProvider.overrideWith((_) => Stream.value([profile])),
            coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
          ],
        );
        addTearDown(scoped.dispose);
        scoped.listen(configProvider, (_, _) {});
        scoped.listen(profilesProvider, (_, _) {});
        await scoped.read(profilesStreamProvider.future);
        scoped
            .read(appSettingProvider.notifier)
            .update(
              (state) =>
                  state.copyWith(restoreStrategy: RestoreStrategy.override),
            );
        final entered = Completer<void>();
        final ready = Completer<String?>();
        when(() => core.validateConfig(any())).thenAnswer((_) {
          entered.complete();
          return ready.future;
        });
        final edit = scoped
            .read(profilesActionProvider.notifier)
            .saveEditedProfile(
              profile,
              profile,
              Uint8List.fromList('delayed'.codeUnits),
            );
        await entered.future;
        await scoped
            .read(backupActionProvider.notifier)
            .applyRestore(
              MigrationData(
                profiles: [if (replace) Profile.normal(label: 'After')],
              ),
              RestoreOption.onlyProfiles,
            );
        if (replace) expect(await database.profilesDao.get(profile.id), isNull);
        ready.complete(null);
        if (replace) {
          await expectLater(edit, throwsA(isA<MessageException>()));
          expect(await database.profilesDao.get(profile.id), isNull);
          expect(await file.readAsString(), 'original');
        } else {
          await edit;
          expect(await file.readAsString(), 'delayed');
        }
      },
    );
  }

  test('a same-source restore owns the file over an earlier refresh', () async {
    final database = db.Database(NativeDatabase.memory());
    db.database = database;
    addTearDown(database.close);
    await mockPreferences({'version': 1});
    container.listen(configProvider, (_, _) {});
    final server = await serveSubscriptions();
    final entered = Completer<void>();
    final release = Completer<void>();
    server.listen((request) async {
      entered.complete();
      await release.future;
      request.response.write('stale');
      await request.response.close();
    });
    final profile = Profile.normal(
      url: 'http://127.0.0.1:${server.port}/a',
    ).copyWith(scriptId: 5);
    container.read(profilesProvider.notifier).put(profile);
    await database.profilesDao.putAll([profile.toCompanion()]);
    container.read(currentProfileIdProvider.notifier).value = profile.id;
    final file = await profile.file;
    await file.writeAsString('original');
    final staging = '${home.path}/restore-${profile.id}';
    await File(
      BackupEntries.resolve(staging, BackupEntries.profile(profile.id)),
    ).safeWriteAsString('restored');
    final pending = container
        .read(profilesActionProvider.notifier)
        .updateProfile(profile);
    await entered.future;
    await container
        .read(backupActionProvider.notifier)
        .applyRestore(
          MigrationData(profiles: [profile]),
          RestoreOption.onlyProfiles,
          stagingDirPath: staging,
        );
    release.complete();
    final updated = await pending;
    debouncer.cancel(FunctionTag.applyProfile);
    expect(await file.readAsString(), 'restored');
    expect(updated, isFalse);
  });

  for (final outcome in [
    'failure',
    'newer edit',
    'revert',
    'delete',
    'success',
  ]) {
    test(
      'editing a live subscription keeps files paired on $outcome',
      () async {
        final server = await serveSubscriptions();
        final entered = Completer<void>();
        final release = Completer<void>();
        server.listen((incoming) async {
          if (incoming.uri.path == '/b') {
            entered.complete();
            await release.future;
          }
          if (outcome != 'failure') {
            incoming.response.write('proxies: [${incoming.uri.path}]');
          }
          await incoming.response.close();
        });
        final url = 'http://127.0.0.1:${server.port}';
        final a = Profile.normal(
          url: '$url/a',
          label: 'original',
        ).copyWith(ageSecretKey: 'key-a', scriptId: 5);
        final b = a.copyWith(
          url: '$url/b',
          ageSecretKey: 'key-b',
          label: 'edited',
        );
        final profiles = container.read(profilesProvider.notifier)..put(a);
        container.read(currentProfileIdProvider.notifier).value = a.id;
        final action = container.read(profilesActionProvider.notifier);
        final file = await a.file;
        await file.writeAsString('proxies: [/a]');
        final pending = action.updateProfile(b);
        await entered.future;
        expect(container.read(profilesProvider).single, a);
        expect(await file.readAsString(), 'proxies: [/a]');
        action.setSelection(a.id, 'group', 'choice');
        await action.autoUpdateProfiles();
        if (outcome == 'newer edit') {
          expect(
            await action.updateProfile(
              b.copyWith(url: '$url/c', ageSecretKey: 'key-c'),
            ),
            isTrue,
          );
          debouncer.cancel(FunctionTag.applyProfile);
        } else if (outcome == 'revert') {
          action.putProfile(container.read(profilesProvider).single);
        } else if (outcome == 'delete') {
          await profiles.del(a.id);
          await file.delete();
        }
        release.complete();
        if (outcome == 'failure') {
          await expectLater(pending, throwsA(isA<MessageException>()));
        } else {
          expect(await pending, outcome == 'success');
          debouncer.cancel(FunctionTag.applyProfile);
        }
        if (outcome == 'delete') {
          expect(container.read(profilesProvider), isEmpty);
          expect(await file.exists(), isFalse);
          return;
        }
        final source = switch (outcome) {
          'failure' || 'revert' => 'a',
          'newer edit' => 'c',
          _ => 'b',
        };
        final stored = container.read(profilesProvider).single;
        expect(stored.url, '$url/$source');
        expect(stored.ageSecretKey, 'key-$source');
        expect(stored.label, source == 'a' ? 'original' : 'edited');
        expect(stored.selectedMap, {'group': 'choice'});
        expect(await file.readAsString(), 'proxies: [/$source]');
      },
    );
  }

  for (final fail in [false, true]) {
    test(
      'a subscription and queued selection survive a ${fail ? "failed" : "successful"} database write and backup',
      () async {
        await mockPreferences({'version': 1});
        final database = db.Database(NativeDatabase.memory());
        db.database = database;
        addTearDown(database.close);
        final server = await serveSubscriptions();
        server.listen((incoming) async {
          incoming.response.write('proxies: [/b]');
          await incoming.response.close();
        });
        final url = 'http://127.0.0.1:${server.port}';
        final a = Profile.normal(
          url: '$url/a',
          label: 'original',
        ).copyWith(ageSecretKey: 'key-a', scriptId: 5);
        await database.profilesDao.putAll([a.toCompanion()]);
        final file = await a.file;
        await file.writeAsString('proxies: [/a]');
        if (fail) {
          await database.customStatement(
            'CREATE TRIGGER refuse_edit BEFORE INSERT ON profiles '
            "WHEN NEW.url LIKE '%/b' BEGIN SELECT RAISE(ABORT, 'refused'); END",
          );
        }
        final real = ProviderContainer(
          overrides: [
            coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
          ],
        );
        addTearDown(real.dispose);
        globalState.container = real;
        real.listen(configProvider, (_, _) {});
        real.read(currentProfileIdProvider.notifier).value = a.id;
        final action = real.read(profilesActionProvider.notifier);
        final archive = File('${home.path}/${a.id}.zip');
        final backup = Completer<bool>();
        var queued = false;
        real.listen(profilesProvider, (_, next) {
          if (queued || next.singleOrNull?.url != '$url/b') return;
          queued = true;
          scheduleMicrotask(() {
            action.setSelection(a.id, 'group', 'choice');
            backup.complete(
              real.read(backupActionProvider.notifier).backup((path) async {
                await File(path).copy(archive.path);
                return true;
              }),
            );
          });
        });
        await real.read(profilesStreamProvider.future);
        final operation = action.updateProfile(
          a.copyWith(url: '$url/b', ageSecretKey: 'key-b', label: 'edited'),
        );
        if (fail) {
          await expectLater(
            operation,
            throwsA(predicate((e) => e.toString().contains('refused'))),
          );
        } else {
          expect(await operation, isTrue);
          debouncer.cancel(FunctionTag.applyProfile);
        }
        expect(queued, isTrue);
        expect(await backup.future, isTrue);
        final source = fail ? 'a' : 'b';
        final staged = '${home.path}/restore-${a.id}';
        final data = await restoreTask((
          archivePath: archive.path,
          stagingDirPath: staged,
        ));
        for (final row in [
          real.read(profilesProvider).single,
          (await database.profilesDao.get(a.id))!,
          data.profiles.single,
        ]) {
          expect(row.url, '$url/$source');
          expect(row.ageSecretKey, 'key-$source');
        }
        expect((await database.profilesDao.get(a.id))!.selectedMap, {
          'group': 'choice',
        });
        final restored = File(
          BackupEntries.resolve(staged, BackupEntries.profile(a.id)),
        );
        expect(await restored.readAsString(), 'proxies: [/$source]');
        expect(await file.readAsString(), 'proxies: [/$source]');
      },
    );
  }

  for (final (deleted, placeholder) in [
    (false, false),
    (true, false),
    (true, true),
  ]) {
    test(
      'late subscription response after ${deleted ? "delete" : "URL edit"} cannot publish${placeholder ? " over a placeholder" : ""}',
      () async {
        final server = await serveSubscriptions();
        final entered = Completer<void>();
        final release = Completer<void>();
        server.listen((incoming) async {
          if (incoming.uri.path == '/a') {
            entered.complete();
            await release.future;
          }
          incoming.response.write('proxies: [${incoming.uri.path}]');
          await incoming.response.close();
        });
        final url = 'http://127.0.0.1:${server.port}';
        final a = Profile.normal(url: '$url/a').copyWith(scriptId: 5);
        final profiles = container.read(profilesProvider.notifier)..put(a);
        container.read(currentProfileIdProvider.notifier).value = a.id;
        final action = container.read(profilesActionProvider.notifier);
        if (placeholder) {
          expect(await (await a.file).length(), 0);
        }
        final pending = deleted
            ? action.ensureProfileFile(a)
            : action.updateProfile(a);
        await entered.future;
        if (deleted) {
          await profiles.del(a.id);
          if (placeholder) await (await a.file).delete();
        } else {
          final b = a.copyWith(url: '$url/b');
          await action.updateProfile(b);
          debouncer.cancel(FunctionTag.applyProfile);
        }
        release.complete();
        await pending;
        final file = File(await appPath.getProfilePath(a.id.toString()));
        final stored = container.read(profilesProvider).getProfile(a.id);
        if (deleted) {
          expect(stored, isNull);
          expect(await file.exists(), isFalse);
        } else {
          expect(stored?.url, '$url/b');
          expect(await file.readAsString(), 'proxies: [/b]');
        }
      },
    );
  }

  group('addProfileFromLink with a share link', () {
    testWidgets('a rejected import leaves no selected id or orphaned YAML', (
      tester,
    ) async {
      await pumpHost(tester);
      await tester.runAsync(() async {
        const link = 'vless://id@hk.example.com:443#HK';
        decodesTo(link, [
          {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
        ]);
        final database = db.Database(NativeDatabase.memory());
        db.database = database;
        addTearDown(database.close);
        await database.customStatement(
          'CREATE TRIGGER refuse_import BEFORE INSERT ON profiles '
          "BEGIN SELECT RAISE(ABORT, 'refused'); END",
        );
        final real = ProviderContainer(
          overrides: [
            coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
          ],
        );
        addTearDown(real.dispose);
        globalState.container = real;
        real.listen(currentProfileIdProvider, (_, _) {});
        real.read(currentProfileIdProvider.notifier).value = null;
        real.listen(profilesProvider, (_, _) {});
        await real.read(profilesStreamProvider.future);
        final dir = Directory(await appPath.profilesPath);
        await dir.create(recursive: true);
        Set<String> files() => dir.listSync().map((file) => file.path).toSet();
        final before = files();
        final action = real.read(profilesActionProvider.notifier);
        await action.addProfileFromLink(link);
        await pumpEventQueue();
        expect(real.read(profilesProvider), isEmpty);
        expect(files(), before);
        expect(real.read(currentProfileIdProvider), isNull);
        await database.customStatement('DROP TRIGGER refuse_import');
        await action.addProfileFromLink(link);
        final saved = (await database.profilesDao.query().get()).single;
        expect(real.read(currentProfileIdProvider), saved.id);
        expect((await savedProxies(saved)).single['name'], 'HK');
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    test('saves a file profile named after the proxy it holds', () async {
      const link = 'vless://id@hk.example.com:443#HK';
      decodesTo(link, [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);

      final profile = container.read(profilesProvider).single;
      expect(profile.type, ProfileType.file);
      expect(profile.url, isEmpty);
      expect(profile.label, 'HK');
      expect(await savedProxies(profile), [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);
      verify(() => core.validateConfig(any())).called(1);
    });

    test('names an unnamed proxy after its server', () async {
      const link = 'ss://YWVzLTEyOC1nY206cGFzcw@ss.example.com:8388';
      decodesTo(link, [
        {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link, label: 'Mine');

      final profile = container.read(profilesProvider).single;
      expect(profile.label, 'Mine');
      expect((await savedProxies(profile)).single['name'], 'ss.example.com');
    });

    test('moves a proxy off a name mihomo reserves', () async {
      const link = 'trojan://pass@t.example.com:443#DIRECT';
      decodesTo(link, [
        {'name': 'DIRECT', 'type': 'trojan', 'server': 't.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);

      final profile = container.read(profilesProvider).single;
      expect((await savedProxies(profile)).single['name'], 'DIRECT-01');
    });

    testWidgets('reports a link no proxy can be read from and adds nothing', (
      tester,
    ) async {
      const link = 'vmess://not-base64';
      decodesTo(link, const []);
      await pumpHost(tester);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(find.text(currentAppLocalizations.shareLinksInvalid), findsOne);
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => core.validateConfig(any()));
    });
  });

  group('addProfilesFromLinks with share links', () {
    const links = [
      'vless://id@hk.example.com:443#HK',
      'trojan://pass@hk2.example.com:443#HK',
      'ss://YWVzLTEyOC1nY206cGFzcw@ss.example.com:8388',
    ];

    test('makes one profile of all their proxies', () async {
      when(() => core.decodeShareLinks(links)).thenAnswer(
        (_) async => [
          [
            {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
          ],
          [
            {'name': 'HK', 'type': 'trojan', 'server': 'hk2.example.com'},
          ],
          [
            {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
          ],
        ],
      );

      await container
          .read(profilesActionProvider.notifier)
          .addProfilesFromLinks(links);

      final profile = container.read(profilesProvider).single;
      expect(profile.type, ProfileType.file);
      expect(
        profile.label,
        currentAppLocalizations.proxiesProfileLabel('HK', 3),
      );
      expect(
        [for (final proxy in await savedProxies(profile)) proxy['name']],
        ['HK', 'HK-01', 'ss.example.com'],
      );
      verify(() => core.decodeShareLinks(links)).called(1);
    });

    testWidgets('names the link no proxy can be read from and adds nothing', (
      tester,
    ) async {
      when(() => core.decodeShareLinks(links)).thenAnswer(
        (_) async => [
          [
            {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
          ],
          const [],
          [
            {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
          ],
        ],
      );
      await pumpHost(tester);

      await container
          .read(profilesActionProvider.notifier)
          .addProfilesFromLinks(links);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      final l10n = currentAppLocalizations;
      expect(
        find.text(
          l10n.failedItem(links.first, l10n.shareLinkUnreadable(links[1])),
        ),
        findsOne,
      );
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => core.validateConfig(any()));
    });
  });
}
