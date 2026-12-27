import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';
import '../helpers/downloads.dart';
import '../helpers/test_profiles.dart';

class _MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

class _DelayedDetach extends TestProfiles {
  _DelayedDetach(super.initial);

  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> deleteScript(int id) async {
    entered.complete();
    await release.future;
    await super.deleteScript(id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ProfilesAction', () {
    test('keeps edited profile data when remote update fails', () async {
      final home = Directory.systemTemp.createTempSync('profile-no-file-');
      addTearDown(() => home.deleteSync(recursive: true));
      await useAppPaths(home);
      final original = Profile.normal(label: 'old label', url: 'bad-url');
      final edited = original.copyWith(
        label: 'new label',
        url: 'still-bad-url',
      );
      final container = ProviderContainer(
        overrides: [
          currentProfileIdProvider.overrideWithBuild((_, _) => null),
          profilesProvider.overrideWith(() => TestProfiles([original])),
        ],
      );
      addTearDown(container.dispose);

      expect(
        container.read(profilesProvider).getProfile(original.id),
        original,
      );

      await expectLater(
        container.read(profilesActionProvider.notifier).updateProfile(edited),
        throwsA(anything),
      );

      final profile = container.read(profilesProvider).getProfile(original.id);
      expect(profile?.label, edited.label);
      expect(profile?.url, edited.url);
    });

    test('updates selection and inserts the first profile', () {
      final first = Profile.normal(label: 'First');
      final second = Profile.normal(label: 'Second');
      final container = ProviderContainer(
        overrides: [
          currentProfileIdProvider.overrideWithBuild((_, _) => first.id),
          profilesProvider.overrideWith(() => TestProfiles([first])),
        ],
      );
      addTearDown(container.dispose);
      final action = container.read(profilesActionProvider.notifier);

      action.updateCurrentSelectedMap('Group', 'Proxy');
      final updatedFirst = container.read(profilesProvider).single;
      expect(updatedFirst.selectedMap['Group'], 'Proxy');

      action.updateCurrentSelectedMap('Group', 'Proxy');
      expect(container.read(profilesProvider), hasLength(1));

      container.read(currentProfileIdProvider.notifier).value = null;
      action.putProfile(second);
      expect(container.read(currentProfileIdProvider), second.id);
      expect(container.read(profilesProvider), [updatedFirst, second]);
    });

    test(
      'skips profile updates that are disabled, fresh, or file-based',
      () async {
        final profiles = [
          Profile.normal(label: 'Disabled').copyWith(autoUpdate: false),
          Profile.normal(label: 'Fresh').copyWith(
            autoUpdate: true,
            lastUpdateDate: DateTime.now().add(const Duration(days: 1)),
          ),
          Profile.normal(label: 'File').copyWith(
            autoUpdate: true,
            lastUpdateDate: DateTime.now().subtract(const Duration(days: 1)),
          ),
        ];
        final container = ProviderContainer(
          overrides: [
            currentProfileIdProvider.overrideWithBuild((_, _) => null),
            profilesProvider.overrideWith(() => TestProfiles(profiles)),
          ],
        );
        addTearDown(container.dispose);
        final action = container.read(profilesActionProvider.notifier);

        await action.autoUpdateProfiles();
        await action.updateProfiles();

        expect(container.read(profilesProvider), profiles);
      },
    );
  });

  group('ScriptsAction', () {
    ProviderContainer scriptsContainer(
      Profile profile,
      _ApplyRecordingSetupAction setupAction,
    ) {
      final container = ProviderContainer(
        overrides: [
          currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
          profilesProvider.overrideWith(() => TestProfiles([profile])),
          scriptsProvider.overrideWith(_MemoryScripts.new),
          setupActionProvider.overrideWith(() => setupAction),
        ],
      );
      addTearDown(container.dispose);
      container.listen(scriptsProvider, (_, _) {});
      return container;
    }

    Script script(int id, {String? url}) => Script(
      id: id,
      label: 'Script $id',
      lastUpdateTime: DateTime(2026),
      url: url,
    );

    test('putScript re-applies only a current profile running that script', () {
      final profile = Profile.normal().copyWith(scriptId: 1);
      final setupAction = _ApplyRecordingSetupAction();
      final container = scriptsContainer(profile, setupAction);
      final action = container.read(scriptsActionProvider.notifier);

      action.putScript(script(2));
      expect(setupAction.applyCount, 0);

      action.putScript(script(1));
      expect(setupAction.applyCount, 1);
      expect(container.read(scriptsProvider).value?.map((item) => item.id), [
        2,
        1,
      ]);

      container
          .read(profilesProvider.notifier)
          .put(profile.copyWith(scriptId: null));
      action.putScript(script(1));
      expect(setupAction.applyCount, 1);
    });

    test(
      'deleteScript takes the script off every profile running it',
      () async {
        final home = Directory.systemTemp.createTempSync('script-delete-');
        addTearDown(() => home.deleteSync(recursive: true));
        await useAppPaths(home);
        final current = Profile.normal(label: 'current').copyWith(scriptId: 1);
        final other = Profile.normal(label: 'other').copyWith(scriptId: 1);
        final unrelated = Profile.normal(
          label: 'unrelated',
        ).copyWith(scriptId: 2);
        final setupAction = _ApplyRecordingSetupAction();
        final container = scriptsContainer(current, setupAction);
        await container.read(scriptsProvider.future);
        container.read(profilesProvider.notifier).put(other);
        container.read(profilesProvider.notifier).put(unrelated);
        final action = container.read(scriptsActionProvider.notifier);
        action.putScript(script(1));
        action.putScript(script(2));
        final appliesBefore = setupAction.applyCount;

        await action.deleteScript(1);

        expect(container.read(scriptsProvider).value?.map((item) => item.id), [
          2,
        ]);
        expect(
          {
            for (final profile in container.read(profilesProvider))
              profile.label: profile.scriptId,
          },
          {'current': null, 'other': null, 'unrelated': 2},
        );
        expect(setupAction.applyCount, appliesBefore + 1);

        await action.deleteScript(2);
        expect(setupAction.applyCount, appliesBefore + 1);
      },
    );

    for (final linked in [false, true]) {
      test(
        'script removal checks the profile selected during the transaction (linked: $linked)',
        () async {
          final home = Directory.systemTemp.createTempSync('script-detach-');
          addTearDown(() => home.deleteSync(recursive: true));
          await useAppPaths(home);
          final first = Profile.normal(
            label: 'first',
          ).copyWith(scriptId: linked ? null : 1);
          final second = Profile.normal(
            label: 'second',
          ).copyWith(scriptId: linked ? 1 : null);
          final profiles = _DelayedDetach([first, second]);
          final setup = _ApplyRecordingSetupAction();
          final container = ProviderContainer(
            overrides: [
              currentProfileIdProvider.overrideWithBuild((_, _) => first.id),
              profilesProvider.overrideWith(() => profiles),
              scriptsProvider.overrideWith(_MemoryScripts.new),
              setupActionProvider.overrideWith(() => setup),
            ],
          );
          addTearDown(container.dispose);
          container.listen(scriptsProvider, (_, _) {});
          await container.read(scriptsProvider.future);
          container.read(scriptsProvider.notifier).put(script(1));
          final remove = container
              .read(scriptsActionProvider.notifier)
              .deleteScript(1);
          await profiles.entered.future;
          container.read(currentProfileIdProvider.notifier).value = second.id;
          expect(setup.applyCount, 0);
          profiles.release.complete();
          await remove;
          expect(container.read(currentProfileProvider)?.scriptId, isNull);
          expect(setup.applyCount, linked ? 1 : 0);
        },
      );
    }

    for (final rejectDelete in [false, true]) {
      test(
        'script deletion rolls back a refused ${rejectDelete ? "delete" : "profile detach"}',
        () async {
          final home = Directory.systemTemp.createTempSync('script-delete-');
          addTearDown(() => home.deleteSync(recursive: true));
          await useAppPaths(home);
          loadAppLocalizations(const Locale('en'));
          final database = db.Database(NativeDatabase.memory());
          db.database = database;
          addTearDown(database.close);
          final local = script(1);
          final file = File(await local.path)..createSync(recursive: true);
          await file.writeAsString('important');
          final profile = Profile.normal().copyWith(scriptId: 1);
          await database.scriptsDao.putAll([local.toCompanion()]);
          await database.profilesDao.putAll([profile.toCompanion()]);
          final trigger = rejectDelete
              ? 'DELETE ON scripts'
              : 'UPDATE ON profiles';
          await database.customStatement(
            'CREATE TRIGGER refuse_delete BEFORE $trigger '
            "BEGIN SELECT RAISE(ABORT, 'refused'); END",
          );
          final setup = _ApplyRecordingSetupAction();
          final container = ProviderContainer(
            overrides: [
              currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
              setupActionProvider.overrideWith(() => setup),
            ],
          );
          addTearDown(container.dispose);
          globalState.container = container;
          container.listen(scriptsProvider, (_, _) {});
          container.listen(profilesProvider, (_, _) {});
          await container.read(profilesStreamProvider.future);
          await container.read(scriptsProvider.future);
          final action = container.read(scriptsActionProvider.notifier);
          await expectLater(
            action.deleteScript(1),
            throwsA(predicate((error) => error.toString().contains('refused'))),
          );
          expect(container.read(scriptsProvider).value!.single.id, 1);
          expect(container.read(profilesProvider).single.scriptId, 1);
          expect((await database.scriptsDao.query().get()).single.id, 1);
          expect((await database.profilesDao.get(profile.id))!.scriptId, 1);
          expect(await file.readAsString(), 'important');
          expect(setup.applyCount, 0);
          await database.customStatement('DROP TRIGGER refuse_delete');
          await action.deleteScript(1);
          expect(await database.scriptsDao.query().get(), isEmpty);
          expect(
            (await database.profilesDao.get(profile.id))!.scriptId,
            isNull,
          );
          expect(await file.exists(), isFalse);
          expect(setup.applyCount, 1);
        },
      );
    }

    for (final fromResources in [false, true]) {
      test(
        'a stale ${fromResources ? "resource" : "menu"} refresh cannot revert a script URL saved in the same second',
        () async {
          final home = Directory.systemTemp.createTempSync('script-resource-');
          addTearDown(() => home.deleteSync(recursive: true));
          await useAppPaths(home);
          loadAppLocalizations(const Locale('en'));
          useLoopbackDownloads();
          globalState.packageInfo = PackageInfo(
            appName: 'FlClash',
            packageName: 'com.follow.clash',
            version: '1.0.0',
            buildNumber: '1',
          );
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => server.close(force: true));
          final hits = <String>[];
          server.listen((request) async {
            hits.add(request.uri.path);
            request.response.write(request.uri.path);
            await request.response.close();
          });
          final url = 'http://127.0.0.1:${server.port}';
          final original = script(1, url: '$url/old');
          final current = original.copyWith(url: '$url/new');
          final container = scriptsContainer(
            Profile.normal(),
            _ApplyRecordingSetupAction(),
          );
          globalState.container = container;
          await container.read(scriptsProvider.future);
          container.read(scriptsActionProvider.notifier).putScript(current);
          if (fromResources) {
            await container
                .read(resourcesActionProvider.notifier)
                .updateScript(original);
          } else {
            await container
                .read(scriptsActionProvider.notifier)
                .updateScript(original);
          }
          expect(hits, ['/new']);
          expect(
            container.read(scriptsProvider).value!.single.url,
            current.url,
          );
          expect(await File(await current.path).readAsString(), '/new');
        },
      );
    }

    for (final creating in [false, true]) {
      test(
        'a refused script ${creating ? "import" : "edit"} leaves no uncommitted content',
        () async {
          final home = Directory.systemTemp.createTempSync('script-editor-');
          addTearDown(() => home.deleteSync(recursive: true));
          await useAppPaths(home);
          loadAppLocalizations(const Locale('en'));
          final database = db.Database(NativeDatabase.memory());
          db.database = database;
          addTearDown(database.close);
          final local = script(1);
          final file = File(await local.path);
          if (!creating) {
            await database.scriptsDao.putAll([local.toCompanion()]);
            await file.create(recursive: true);
            await file.writeAsString('old');
          }
          await database.customStatement(
            'CREATE TRIGGER refuse_save BEFORE INSERT ON scripts '
            "BEGIN SELECT RAISE(ABORT, 'refused'); END",
          );
          final setup = _ApplyRecordingSetupAction();
          final profile = Profile.normal().copyWith(scriptId: local.id);
          final container = ProviderContainer(
            overrides: [
              currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
              profilesProvider.overrideWith(() => TestProfiles([profile])),
              setupActionProvider.overrideWith(() => setup),
            ],
          );
          addTearDown(container.dispose);
          globalState.container = container;
          container.listen(scriptsProvider, (_, _) {});
          await container.read(scriptsProvider.future);
          final action = container.read(scriptsActionProvider.notifier);
          final draft = local.copyWith(label: 'changed');
          Future<void> save() async {
            await action.saveScript(
              draft,
              () async => 'new',
              creating: creating,
            );
          }

          await expectLater(
            save(),
            throwsA(predicate((error) => error.toString().contains('refused'))),
          );
          for (final rows in [
            container.read(scriptsProvider).value!,
            await database.scriptsDao.query().get(),
          ]) {
            expect(rows.get(1)?.label, creating ? null : local.label);
          }
          expect(await file.exists(), !creating);
          if (!creating) expect(await file.readAsString(), 'old');
          expect(setup.applyCount, 0);
          await database.customStatement('DROP TRIGGER refuse_save');
          await save();
          expect(await file.readAsString(), 'new');
          expect(
            (await database.scriptsDao.query().get()).single.label,
            'changed',
          );
          expect(setup.applyCount, 1);
        },
      );
    }

    test(
      'a script editor survives a whole-second database read-back',
      () async {
        final home = Directory.systemTemp.createTempSync('script-readback-');
        addTearDown(() => home.deleteSync(recursive: true));
        await useAppPaths(home);
        loadAppLocalizations(const Locale('en'));
        final container = scriptsContainer(
          Profile.normal(),
          _ApplyRecordingSetupAction(),
        );
        globalState.container = container;
        await container.read(scriptsProvider.future);
        final action = container.read(scriptsActionProvider.notifier);
        final stored = script(1);
        final snapshot = stored.copyWith(
          lastUpdateTime: stored.lastUpdateTime.add(
            const Duration(milliseconds: 80),
          ),
        );
        action.putScript(snapshot);
        await action.saveScript(snapshot, () async {
          container.read(scriptsProvider.notifier).put(stored);
          return 'after read-back';
        }, creating: false);
        expect(await File(await stored.path).readAsString(), 'after read-back');
      },
    );

    test(
      'a stale URL dialog does not displace an active editor save',
      () async {
        final home = Directory.systemTemp.createTempSync('script-url-save-');
        addTearDown(() => home.deleteSync(recursive: true));
        await useAppPaths(home);
        loadAppLocalizations(const Locale('en'));
        final container = scriptsContainer(
          Profile.normal(),
          _ApplyRecordingSetupAction(),
        );
        globalState.container = container;
        await container.read(scriptsProvider.future);
        final action = container.read(scriptsActionProvider.notifier);
        final current = script(1, url: 'current');
        action.putScript(current);
        final entered = Completer<void>();
        final release = Completer<String>();
        final save = action.saveScript(current, () {
          entered.complete();
          return release.future;
        }, creating: false);
        await entered.future;
        await expectLater(
          action.changeScriptUrl(current.copyWith(url: 'old'), 'other'),
          throwsA(isA<MessageException>()),
        );
        release.complete('valid');
        expect((await save).url, current.url);
        expect(await File(await current.path).readAsString(), 'valid');
      },
    );

    test(
      'an editor read in flight cannot overwrite a later save or revive a deleted script',
      () async {
        final home = Directory.systemTemp.createTempSync('script-local-');
        addTearDown(() => home.deleteSync(recursive: true));
        await useAppPaths(home);
        loadAppLocalizations(const Locale('en'));
        final container = scriptsContainer(
          Profile.normal(),
          _ApplyRecordingSetupAction(),
        );
        globalState.container = container;
        await container.read(scriptsProvider.future);
        final action = container.read(scriptsActionProvider.notifier);
        final original = script(1);
        action.putScript(original);
        final entered = Completer<void>();
        final release = Completer<String>();
        final first = expectLater(
          action.saveScript(original, () {
            entered.complete();
            return release.future;
          }, creating: false),
          throwsA(isA<MessageException>()),
        );
        await entered.future;
        final current = await action.saveScript(
          original,
          () async => 'latest',
          creating: false,
        );
        release.complete('stale');
        await first;
        final file = File(await original.path);
        expect(await file.readAsString(), 'latest');
        await action.deleteScript(current.id);
        expect(await file.exists(), isFalse);
        await expectLater(
          action.saveScript(current, () async => 'stale', creating: false),
          throwsA(isA<MessageException>()),
        );
        expect(await file.exists(), isFalse);
        expect(container.read(scriptsProvider).value, isEmpty);
      },
    );

    for (final deleted in [false, true]) {
      test(
        'a late script response cannot undo a ${deleted ? "deletion" : "newer refresh"}',
        () async {
          final home = Directory.systemTemp.createTempSync('script-download-');
          addTearDown(() => home.deleteSync(recursive: true));
          await useAppPaths(home);
          loadAppLocalizations(const Locale('en'));
          useLoopbackDownloads();
          globalState.packageInfo = PackageInfo(
            appName: 'FlClash',
            packageName: 'com.follow.clash',
            version: '1.0.0',
            buildNumber: '1',
          );
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => server.close(force: true));
          final entered = Completer<void>();
          final release = Completer<void>();
          server.listen((incoming) async {
            if (incoming.uri.path == '/old') {
              entered.complete();
              await release.future;
            }
            incoming.response.write(incoming.uri.path);
            await incoming.response.close();
          });
          final url = 'http://127.0.0.1:${server.port}';
          final remote = script(1, url: '$url/old');
          final container = scriptsContainer(
            Profile.normal(),
            _ApplyRecordingSetupAction(),
          );
          globalState.container = container;
          final action = container.read(scriptsActionProvider.notifier);
          await container.read(scriptsProvider.future);
          action.putScript(remote);
          final pending = action.updateScript(remote);
          await entered.future;
          if (deleted) {
            await action.deleteScript(1);
          } else {
            await action.changeScriptUrl(remote, '$url/new');
          }
          release.complete();
          await pending;
          final file = File(await remote.path);
          if (deleted) {
            expect(container.read(scriptsProvider).value, isEmpty);
            expect(await file.exists(), isFalse);
          } else {
            expect(
              container.read(scriptsProvider).value!.single.url,
              '$url/new',
            );
            expect(await file.readAsString(), '/new');
          }
          expect(
            container.read(isUpdatingProvider(remote.updatingKey)),
            isFalse,
          );
        },
      );
    }

    for (final reorder in [false, true]) {
      test(
        'a rejected script update keeps the old source and file${reorder ? " during reorder" : ""}',
        () async {
          final home = Directory.systemTemp.createTempSync('script-save-');
          addTearDown(() => home.deleteSync(recursive: true));
          await useAppPaths(home);
          loadAppLocalizations(const Locale('en'));
          useLoopbackDownloads();
          globalState.packageInfo = PackageInfo(
            appName: 'FlClash',
            packageName: 'com.follow.clash',
            version: '1.0.0',
            buildNumber: '1',
          );
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => server.close(force: true));
          server.listen((request) async {
            request.response.write('new');
            await request.response.close();
          });
          final remote = script(1, url: 'http://127.0.0.1:${server.port}/old');
          final database = db.Database(NativeDatabase.memory());
          db.database = database;
          addTearDown(database.close);
          await database.scriptsDao.putAll([
            remote.toCompanion(0),
            if (reorder) script(2).toCompanion(1),
          ]);
          await database.customStatement(
            'CREATE TRIGGER refuse_edit BEFORE INSERT ON scripts '
            "WHEN NEW.url LIKE '%/new' AND NEW.\"order\" = 0 BEGIN SELECT RAISE(ABORT, 'refused'); END",
          );
          final profile = Profile.normal().copyWith(scriptId: 1);
          final setup = _ApplyRecordingSetupAction();
          final container = ProviderContainer(
            overrides: [
              currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
              profilesProvider.overrideWith(() => TestProfiles([profile])),
              setupActionProvider.overrideWith(() => setup),
            ],
          );
          addTearDown(container.dispose);
          globalState.container = container;
          var moved = false;
          container.listen(scriptsProvider, (_, next) {
            if (!reorder ||
                moved ||
                next.value?.get(1)?.url?.endsWith('/new') != true) {
              return;
            }
            moved = true;
            scheduleMicrotask(
              () => container.read(scriptsProvider.notifier).order(0, 1),
            );
          });
          await container.read(scriptsProvider.future);
          final file = File(await remote.path)..createSync(recursive: true);
          await file.writeAsString('old');
          final action = container.read(scriptsActionProvider.notifier);
          await expectLater(
            action.changeScriptUrl(
              remote,
              'http://127.0.0.1:${server.port}/new',
            ),
            throwsA(predicate((e) => e.toString().contains('refused'))),
          );
          await pumpEventQueue();
          expect(moved, reorder);
          for (final rows in [
            container.read(scriptsProvider).value!,
            await database.scriptsDao.query().get(),
          ]) {
            expect(rows.get(1)!.url, remote.url);
            expect(rows.get(1)!.order, reorder ? 1 : 0);
          }
          expect(await file.readAsString(), 'old');
          expect(setup.applyCount, 0);
        },
      );
    }

    test(
      'updateScript releases the updating key when the download fails',
      () async {
        final profile = Profile.normal().copyWith(scriptId: 1);
        final setupAction = _ApplyRecordingSetupAction();
        final container = scriptsContainer(profile, setupAction);
        final remote = script(1, url: 'bad-url');

        await expectLater(
          container.read(scriptsActionProvider.notifier).updateScript(remote),
          throwsA(anything),
        );

        expect(container.read(isUpdatingProvider(remote.updatingKey)), isFalse);
        expect(container.read(scriptsProvider).value, isEmpty);
        expect(setupAction.applyCount, 0);
      },
    );
  });

  group('GeoResourceAction', () {
    test('GeoResource has correct updatingKey', () {
      expect(GeoResource.MMDB.updatingKey, 'geo_resource_MMDB');
      expect(GeoResource.ASN.updatingKey, 'geo_resource_ASN');
      expect(GeoResource.GEOIP.updatingKey, 'geo_resource_GEOIP');
      expect(GeoResource.GEOSITE.updatingKey, 'geo_resource_GEOSITE');
    });

    test('IsUpdating provider works with geo resource key', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final key = GeoResource.MMDB.updatingKey;
      expect(container.read(isUpdatingProvider(key)), false);

      final operation = container
          .read(updatingKeysProvider.notifier)
          .start(key);
      expect(container.read(isUpdatingProvider(key)), true);

      container.read(updatingKeysProvider.notifier).stop(key, operation);
      expect(container.read(isUpdatingProvider(key)), false);
    });

    test('forwards a manual resource update to Core', () async {
      final core = _MockCoreHandlerInterface();
      when(() => core.updateGeoData('MMDB')).thenAnswer((_) async {});
      final container = ProviderContainer(
        overrides: [
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        ],
      );
      addTearDown(container.dispose);
      final action = container.read(geoResourceActionProvider.notifier);

      await action.updateGeoResource(GeoResource.MMDB);

      verify(() => core.updateGeoData('MMDB')).called(1);
    });

    test('propagates a failed manual Core request', () async {
      final core = _MockCoreHandlerInterface();
      when(
        () => core.updateGeoData('MMDB'),
      ).thenThrow(StateError('disconnected'));
      final container = ProviderContainer(
        overrides: [
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        ],
      );
      addTearDown(container.dispose);
      final action = container.read(geoResourceActionProvider.notifier);

      await expectLater(
        action.updateGeoResource(GeoResource.MMDB),
        throwsStateError,
      );
      verify(() => core.updateGeoData('MMDB')).called(1);
    });

    test('updates valid resource URLs and rejects malformed URLs', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final action = container.read(geoResourceActionProvider.notifier);

      expect(
        () => action.updateGeoResourceUrl(GeoResource.MMDB, 'not-a-url'),
        throwsA(isA<ArgumentError>()),
      );

      const url = 'https://example.com/Country.mmdb';
      action.updateGeoResourceUrl(GeoResource.MMDB, url);
      expect(
        container.read(patchClashConfigProvider).geoXUrl[GeoResource.MMDB],
        url,
      );
    });
  });

  group('CoreAction', () {
    test('reports a network change to the Core only while connected', () async {
      final core = _MockCoreHandlerInterface();
      when(core.reportNetworkChange).thenAnswer((_) async => true);
      final container = ProviderContainer(
        overrides: [
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        ],
      );
      addTearDown(container.dispose);
      final action = container.read(coreActionProvider.notifier);

      await action.reportNetworkChange();
      verifyNever(core.reportNetworkChange);

      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      await action.reportNetworkChange();
      verify(core.reportNetworkChange).called(1);

      when(core.reportNetworkChange).thenThrow(StateError('disconnected'));
      await expectLater(action.reportNetworkChange(), completes);
    });

    test('a core that fails to start keeps why for the stopped card', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      loadAppLocalizations(const Locale('en'));
      final container = ProviderContainer(
        overrides: [coreActionProvider.overrideWith(_TestCoreAction.new)],
      );
      addTearDown(container.dispose);
      final coreAction =
          container.read(coreActionProvider.notifier) as _TestCoreAction;
      coreAction.startCompleter = Completer()
        ..completeError(StateError('launch refused'));

      await coreAction.startCore();

      expect(container.read(coreStatusProvider), CoreStatus.disconnected);
      expect(
        container.read(coreStopReasonProvider),
        'Bad state: launch refused',
      );
    });

    test('applies the profile after restarting a stopped core', () async {
      final container = ProviderContainer(
        overrides: [
          coreActionProvider.overrideWith(_TestCoreAction.new),
          setupActionProvider.overrideWith(_TestSetupAction.new),
        ],
      );
      addTearDown(container.dispose);
      final coreAction =
          container.read(coreActionProvider.notifier) as _TestCoreAction;
      final setupAction =
          container.read(setupActionProvider.notifier) as _TestSetupAction;

      await coreAction.restartCore();

      expect(coreAction.lifecycleRestartCount, 1);
      expect(setupAction.setRunningCount, 0);
      expect(setupAction.applyProfileCount, 1);
    });

    test(
      'restores the started state after restarting a running core',
      () async {
        final container = ProviderContainer(
          overrides: [
            coreActionProvider.overrideWith(_TestCoreAction.new),
            setupActionProvider.overrideWith(_TestSetupAction.new),
          ],
        );
        addTearDown(container.dispose);
        container.read(runTimeProvider.notifier).value = 0;
        final coreAction =
            container.read(coreActionProvider.notifier) as _TestCoreAction;
        final setupAction =
            container.read(setupActionProvider.notifier) as _TestSetupAction;

        await coreAction.restartCore();

        expect(coreAction.lifecycleRestartCount, 1);
        expect(setupAction.setRunningCount, 1);
        expect(setupAction.applyProfileCount, 0);
      },
    );

    test(
      'a rejected setup while running reports restartCore as unsuccessful',
      () async {
        final container = ProviderContainer(
          overrides: [
            coreActionProvider.overrideWith(_TestCoreAction.new),
            setupActionProvider.overrideWith(_TestSetupAction.new),
          ],
        );
        addTearDown(container.dispose);
        container.read(runTimeProvider.notifier).value = 0;
        final coreAction =
            container.read(coreActionProvider.notifier) as _TestCoreAction;
        final setupAction =
            container.read(setupActionProvider.notifier) as _TestSetupAction;
        setupAction.setRunningResult = false;

        final applied = await coreAction.restartCore();

        expect(applied, isFalse);
        expect(setupAction.setRunningCount, 1);
      },
    );

    test('a restart resumes a run a lost Core session ended', () async {
      final container = ProviderContainer(
        overrides: [
          coreActionProvider.overrideWith(_TestCoreAction.new),
          setupActionProvider.overrideWith(_TestSetupAction.new),
        ],
      );
      addTearDown(container.dispose);
      final coreAction =
          container.read(coreActionProvider.notifier) as _TestCoreAction;
      final setupAction =
          container.read(setupActionProvider.notifier) as _TestSetupAction;
      setupAction.resumeOnRestart();

      await coreAction.restartCore();

      expect(setupAction.setRunningCount, 1);
      expect(setupAction.applyProfileCount, 0);
    });

    test(
      'starting on a stopped Core restarts it and resumes the run',
      () async {
        final container = ProviderContainer(
          overrides: [
            coreActionProvider.overrideWith(_TestCoreAction.new),
            setupActionProvider.overrideWith(_TestSetupAction.new),
            commonActionProvider.overrideWith(_RaceCommonAction.new),
          ],
        );
        addTearDown(container.dispose);
        final coreAction =
            container.read(coreActionProvider.notifier) as _TestCoreAction;
        final setupAction =
            container.read(setupActionProvider.notifier) as _TestSetupAction;
        container.read(coreStatusProvider.notifier).value =
            CoreStatus.disconnected;

        container.read(commonActionProvider.notifier).toggleRunning();
        await pumpEventQueue();

        expect(coreAction.lifecycleRestartCount, 1);
        expect(setupAction.setRunningCount, 1);
        expect(container.read(coreStatusProvider), CoreStatus.connected);
      },
    );

    test(
      'coalesces concurrent restart requests into one lifecycle restart',
      () async {
        final container = ProviderContainer(
          overrides: [
            coreActionProvider.overrideWith(_TestCoreAction.new),
            setupActionProvider.overrideWith(_TestSetupAction.new),
          ],
        );
        addTearDown(container.dispose);
        final coreAction =
            container.read(coreActionProvider.notifier) as _TestCoreAction;
        final setupAction =
            container.read(setupActionProvider.notifier) as _TestSetupAction;
        final restartCompleter = Completer<CoreLifecycleResult>();
        coreAction.restartCompleter = restartCompleter;

        final first = coreAction.restartCore();
        final second = coreAction.restartCore();
        await Future<void>.delayed(Duration.zero);

        expect(coreAction.lifecycleRestartCount, 1);
        restartCompleter.complete(_restartResult);
        await Future.wait([first, second]);

        expect(setupAction.applyProfileCount, 1);
      },
    );

    test('reapplies the latest request without restarting twice', () async {
      final container = ProviderContainer(
        overrides: [
          coreActionProvider.overrideWith(_TestCoreAction.new),
          setupActionProvider.overrideWith(_TestSetupAction.new),
        ],
      );
      addTearDown(container.dispose);
      final coreAction =
          container.read(coreActionProvider.notifier) as _TestCoreAction;
      final setupAction =
          container.read(setupActionProvider.notifier) as _TestSetupAction;
      final restartCompleter = Completer<CoreLifecycleResult>();
      final firstApplyStarted = Completer<void>();
      final firstApplyCompleter = Completer<void>();
      coreAction.restartCompleter = restartCompleter;
      setupAction.firstApplyStarted = firstApplyStarted;
      setupAction.firstApplyCompleter = firstApplyCompleter;

      final first = coreAction.restartCore();
      await Future<void>.delayed(Duration.zero);
      restartCompleter.complete(_restartResult);
      await firstApplyStarted.future;

      final second = coreAction.restartCore();
      firstApplyCompleter.complete();
      await Future.wait([first, second]);

      expect(coreAction.lifecycleRestartCount, 1);
      expect(setupAction.applyProfileCount, 2);
    });

    test('surfaces a failed restart to its caller as a rejection', () async {
      final container = ProviderContainer(
        overrides: [
          coreActionProvider.overrideWith(_TestCoreAction.new),
          setupActionProvider.overrideWith(_TestSetupAction.new),
        ],
      );
      addTearDown(container.dispose);
      final coreAction =
          container.read(coreActionProvider.notifier) as _TestCoreAction;
      final restartCompleter = Completer<CoreLifecycleResult>();
      coreAction.restartCompleter = restartCompleter;

      final restart = coreAction.restartCore();
      restartCompleter.completeError(StateError('core is gone'));

      await expectLater(restart, throwsA(isA<StateError>()));
      expect(container.read(coreStatusProvider), CoreStatus.disconnected);

      // The failed operation must not latch: a later restart still runs.
      coreAction.restartCompleter = null;
      await coreAction.restartCore();
      expect(coreAction.lifecycleRestartCount, 2);
      expect(container.read(coreStatusProvider), CoreStatus.connected);
    });

    test(
      'startCore leaves status and initCore to the superseding operation',
      () async {
        final container = ProviderContainer(
          overrides: [coreActionProvider.overrideWith(_TestCoreAction.new)],
        );
        addTearDown(container.dispose);
        final coreAction =
            container.read(coreActionProvider.notifier) as _TestCoreAction;
        coreAction.startResult = const CoreLifecycleResult(
          revision: 1,
          outcome: CoreLifecycleOutcome.superseded,
        );

        await coreAction.startCore();

        expect(coreAction.initCoreCount, 0);
        expect(container.read(coreStatusProvider), CoreStatus.connecting);
      },
    );

    test('startCore treats a coalesced outcome as applied', () async {
      final container = ProviderContainer(
        overrides: [coreActionProvider.overrideWith(_TestCoreAction.new)],
      );
      addTearDown(container.dispose);
      final coreAction =
          container.read(coreActionProvider.notifier) as _TestCoreAction;
      coreAction.startResult = const CoreLifecycleResult(
        revision: 1,
        outcome: CoreLifecycleOutcome.coalesced,
      );

      await coreAction.startCore();

      expect(coreAction.initCoreCount, 1);
      expect(container.read(coreStatusProvider), CoreStatus.connected);
    });

    test(
      'restartCore leaves status and initCore to the superseding operation',
      () async {
        final container = ProviderContainer(
          overrides: [
            coreActionProvider.overrideWith(_TestCoreAction.new),
            setupActionProvider.overrideWith(_TestSetupAction.new),
          ],
        );
        addTearDown(container.dispose);
        final coreAction =
            container.read(coreActionProvider.notifier) as _TestCoreAction;
        final setupAction =
            container.read(setupActionProvider.notifier) as _TestSetupAction;
        coreAction.restartCompleter = Completer<CoreLifecycleResult>()
          ..complete(
            const CoreLifecycleResult(
              revision: 1,
              outcome: CoreLifecycleOutcome.superseded,
            ),
          );

        final applied = await coreAction.restartCore();

        expect(applied, isFalse);
        expect(coreAction.initCoreCount, 0);
        expect(container.read(coreStatusProvider), CoreStatus.connecting);
        expect(setupAction.setRunningCount, 0);
        expect(setupAction.applyProfileCount, 0);
      },
    );

    test('restartCore treats a coalesced outcome as applied', () async {
      final container = ProviderContainer(
        overrides: [
          coreActionProvider.overrideWith(_TestCoreAction.new),
          setupActionProvider.overrideWith(_TestSetupAction.new),
        ],
      );
      addTearDown(container.dispose);
      final coreAction =
          container.read(coreActionProvider.notifier) as _TestCoreAction;
      coreAction.restartCompleter = Completer<CoreLifecycleResult>()
        ..complete(
          const CoreLifecycleResult(
            revision: 1,
            outcome: CoreLifecycleOutcome.coalesced,
          ),
        );

      await coreAction.restartCore();

      expect(coreAction.initCoreCount, 1);
      expect(container.read(coreStatusProvider), CoreStatus.connected);
    });
  });

  group('SetupAction', () {
    group('rapid status changes', () {
      test('updates runtime and traffic while core start is pending', () async {
        final startCompleter = Completer<bool>();
        final container = ProviderContainer(
          overrides: [
            initProvider.overrideWithBuild((_, _) => true),
            commonActionProvider.overrideWith(_RaceCommonAction.new),
            setupActionProvider.overrideWith(_RaceSetupAction.new),
          ],
        );
        addTearDown(container.dispose);
        final action =
            container.read(setupActionProvider.notifier) as _RaceSetupAction;
        final commonAction =
            container.read(commonActionProvider.notifier) as _RaceCommonAction;
        action.startCompleter = startCompleter;

        final startFuture = action.setRunning(true);
        final initialRunTime = container.read(runTimeProvider)!;
        await Future<void>.delayed(const Duration(milliseconds: 1100));

        expect(container.read(runTimeProvider), greaterThan(initialRunTime));
        expect(commonAction.updateTrafficCount, greaterThanOrEqualTo(2));

        startCompleter.complete(true);
        await startFuture;

        expect(action.transitions, [true]);
        await action.setRunning(false);
      });

      test('serializes listener changes while latest start owns UI', () async {
        final stopCompleter = Completer<bool>();
        final container = ProviderContainer(
          overrides: [
            initProvider.overrideWithBuild((_, _) => true),
            commonActionProvider.overrideWith(_RaceCommonAction.new),
            setupActionProvider.overrideWith(_RaceSetupAction.new),
          ],
        );
        addTearDown(container.dispose);
        final action =
            container.read(setupActionProvider.notifier) as _RaceSetupAction;
        await action.setRunning(true);
        action.transitions.clear();
        action.applyProfileDebounceCount = 0;
        action.stopCompleter = stopCompleter;

        final stopFuture = action.setRunning(false);
        await Future<void>.delayed(Duration.zero);
        expect(action.transitions, [false]);

        final startFuture = action.setRunning(true);

        expect(container.read(runTimeProvider), isNotNull);

        stopCompleter.complete(true);
        await Future.wait([stopFuture, startFuture]);

        expect(action.transitions, [false, true]);
        expect(container.read(runTimeProvider), isNotNull);
        expect(container.read(isStartProvider), isTrue);
        expect(action.applyProfileDebounceCount, 1);
        expect(action.resetCoreTrafficCount, 0);

        await action.setRunning(false);
      });

      test('newer stop prevents stale start continuation', () async {
        final startCompleter = Completer<bool>();
        final container = ProviderContainer(
          overrides: [
            initProvider.overrideWithBuild((_, _) => true),
            commonActionProvider.overrideWith(_RaceCommonAction.new),
            setupActionProvider.overrideWith(_RaceSetupAction.new),
            // Bypassing private addresses computes the routes in an isolate,
            // which outlasts the zero delay below.
            networkSettingProvider.overrideWithBuild(
              (_, _) => const NetworkProps(bypassPrivateRoute: false),
            ),
          ],
        );
        addTearDown(container.dispose);
        final action =
            container.read(setupActionProvider.notifier) as _RaceSetupAction;
        action.startCompleter = startCompleter;

        final startFuture = action.setRunning(true);
        await Future<void>.delayed(Duration.zero);
        expect(action.transitions, [true]);

        final stopFuture = action.setRunning(false);
        expect(container.read(runTimeProvider), isNull);

        startCompleter.complete(true);
        await Future.wait([startFuture, stopFuture]);

        expect(action.transitions, [true, false]);
        expect(container.read(runTimeProvider), isNull);
        expect(container.read(isStartProvider), isFalse);
        expect(action.applyProfileDebounceCount, 0);
        expect(action.resetCoreTrafficCount, 1);
      });

      test('skips an intermediate stop when a newer start is queued', () async {
        final startCompleter = Completer<bool>();
        final container = ProviderContainer(
          overrides: [
            initProvider.overrideWithBuild((_, _) => true),
            commonActionProvider.overrideWith(_RaceCommonAction.new),
            setupActionProvider.overrideWith(_RaceSetupAction.new),
          ],
        );
        addTearDown(container.dispose);
        final action =
            container.read(setupActionProvider.notifier) as _RaceSetupAction;
        action.startCompleter = startCompleter;

        await container.read(vpnOptionsProvider.future);
        final firstStart = action.setRunning(true);
        await Future<void>.delayed(Duration.zero);
        expect(action.transitions, [true]);
        final stop = action.setRunning(false);
        final latestStart = action.setRunning(true);

        startCompleter.complete(true);
        await Future.wait([firstStart, stop, latestStart]);

        expect(action.transitions, [true, true]);
        expect(container.read(isStartProvider), isTrue);
        expect(action.applyProfileDebounceCount, 1);
        expect(action.resetCoreTrafficCount, 0);

        await action.setRunning(false);
      });

      test('stale initialization cannot start after a newer stop', () async {
        final container = ProviderContainer(
          overrides: [
            initProvider.overrideWithBuild((_, _) => true),
            commonActionProvider.overrideWith(_RaceCommonAction.new),
            setupActionProvider.overrideWith(_InitializingSetupAction.new),
          ],
        );
        addTearDown(container.dispose);
        final action =
            container.read(setupActionProvider.notifier)
                as _InitializingSetupAction;

        final start = action.setRunning(true, initialize: true);
        final stop = action.setRunning(false);
        await stop;

        expect(action.transitions, [false]);
        expect(container.read(isStartProvider), isFalse);

        action.continueInitialization();
        await start;

        expect(action.transitions, [false]);
        expect(container.read(isStartProvider), isFalse);
      });

      test(
        'keeps suspended startup local until the listener resumes',
        () async {
          final container = ProviderContainer(
            overrides: [
              initProvider.overrideWithBuild((_, _) => true),
              suspendProvider.overrideWithValue(true),
              commonActionProvider.overrideWith(_RaceCommonAction.new),
              setupActionProvider.overrideWith(_RaceSetupAction.new),
            ],
          );
          addTearDown(container.dispose);
          final action =
              container.read(setupActionProvider.notifier) as _RaceSetupAction;

          await action.setRunning(true);

          expect(action.transitions, isEmpty);
          expect(container.read(isStartProvider), isTrue);
          expect(action.applyProfileDebounceCount, 1);

          await action.setRunning(false);
          expect(action.transitions, [false]);
        },
      );
    });

    test(
      'restarts core after newly granting admin during config update',
      () async {
        late _AuthorizationSetupAction setupAction;
        late _RestartRecordingCoreAction coreAction;
        final container = ProviderContainer(
          overrides: [
            setupActionProvider.overrideWith(() {
              setupAction = _AuthorizationSetupAction([AuthorizeCode.success]);
              return setupAction;
            }),
            coreActionProvider.overrideWith(() {
              coreAction = _RestartRecordingCoreAction();
              return coreAction;
            }),
          ],
        );
        addTearDown(container.dispose);
        container
            .read(patchClashConfigProvider.notifier)
            .update((state) => state.copyWith.tun(enable: true));
        container.read(setupActionProvider);
        container.read(coreActionProvider);

        await setupAction.updateConfig();

        expect(setupAction.authorizationRequestCount, 1);
        expect(
          container.read(authorizedTunEnableProvider),
          TunAuthorizationState.authorized,
        );
        expect(coreAction.restartCount, 1);
      },
    );

    test(
      'a config Core rejects on the handoff path reports failure, not success',
      () async {
        late _AuthorizationSetupAction setupAction;
        late _RestartRecordingCoreAction coreAction;
        final container = ProviderContainer(
          overrides: [
            currentProfileProvider.overrideWithValue(null),
            setupActionProvider.overrideWith(() {
              setupAction = _AuthorizationSetupAction([AuthorizeCode.success]);
              return setupAction;
            }),
            coreActionProvider.overrideWith(() {
              coreAction = _RestartRecordingCoreAction()..restartResult = false;
              return coreAction;
            }),
          ],
        );
        addTearDown(container.dispose);
        container
            .read(patchClashConfigProvider.notifier)
            .update((state) => state.copyWith.tun(enable: true));
        container.read(setupActionProvider);
        container.read(coreActionProvider);

        final succeeded = await setupAction.applyProfile(force: true);

        expect(coreAction.restartCount, 1);
        expect(succeeded, isFalse);
      },
    );

    test('a restart whose apply needs TUN authorization asks before it '
        'restarts the Core, so it never waits on itself', () async {
      late _HandoffSetupAction setupAction;
      final container = ProviderContainer(
        overrides: [
          coreActionProvider.overrideWith(_TestCoreAction.new),
          setupActionProvider.overrideWith(() {
            setupAction = _HandoffSetupAction([AuthorizeCode.success]);
            return setupAction;
          }),
        ],
      );
      addTearDown(container.dispose);
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith.tun(enable: true));
      container.read(setupActionProvider);
      final coreAction =
          container.read(coreActionProvider.notifier) as _TestCoreAction;

      final applied = await coreAction.restartCore().timeout(
        const Duration(seconds: 5),
      );

      expect(applied, isTrue);
      expect(setupAction.authorizationRequestCount, 1);
      expect(coreAction.lifecycleRestartCount, 1);
      expect(
        container.read(authorizedTunEnableProvider),
        TunAuthorizationState.authorized,
      );
    });

    test('reopens authorization and propagates a failed restart', () async {
      late _AuthorizationSetupAction setupAction;
      final container = ProviderContainer(
        overrides: [
          currentProfileProvider.overrideWithValue(null),
          setupActionProvider.overrideWith(() {
            setupAction = _AuthorizationSetupAction([AuthorizeCode.success]);
            return setupAction;
          }),
          coreActionProvider.overrideWith(_FailingRestartCoreAction.new),
        ],
      );
      addTearDown(container.dispose);
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith.tun(enable: true));
      container.read(setupActionProvider);
      container.read(coreActionProvider);

      await expectLater(
        setupAction.applyProfile(force: true),
        throwsA(same(_restartFailure)),
      );

      expect(
        container.read(authorizedTunEnableProvider),
        TunAuthorizationState.none,
      );
    });

    test('asks once while an authorization request is pending', () async {
      final pending = Completer<AuthorizeCode>();
      late _AuthorizationSetupAction setupAction;
      final container = ProviderContainer(
        overrides: [
          setupActionProvider.overrideWith(() {
            setupAction = _AuthorizationSetupAction([], pending: pending);
            return setupAction;
          }),
        ],
      );
      addTearDown(container.dispose);
      container.read(setupActionProvider);

      final first = setupAction.requestAdmin(true);
      expect(
        container.read(authorizedTunEnableProvider),
        TunAuthorizationState.unauthorized,
      );

      expect(await setupAction.requestAdmin(true), isTrue);
      expect(setupAction.authorizationRequestCount, 1);

      pending.complete(AuthorizeCode.success);
      expect(await first, isFalse);
    });

    test('a failed authorization leaves tun and system DNS off', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      loadAppLocalizations(const Locale('en'));
      late _AuthorizationSetupAction setupAction;
      final container = ProviderContainer(
        overrides: [
          setupActionProvider.overrideWith(() {
            setupAction = _AuthorizationSetupAction([AuthorizeCode.error]);
            return setupAction;
          }),
        ],
      );
      addTearDown(container.dispose);
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith.tun(enable: true));
      container.read(setupActionProvider);

      expect(await setupAction.requestAdmin(true), isTrue);

      expect(container.read(patchClashConfigProvider).tun.enable, isFalse);
      expect(
        await setupAction.requestAdmin(
          container.read(patchClashConfigProvider).tun.enable,
        ),
        isTrue,
      );
      expect(setupAction.authorizationRequestCount, 1);
    });
  });
}

class _TestCoreAction extends CoreAction {
  int lifecycleRestartCount = 0;
  int initCoreCount = 0;
  Completer<CoreLifecycleResult>? restartCompleter;
  Completer<CoreLifecycleResult>? startCompleter;
  CoreLifecycleResult startResult = _restartResult;

  @override
  Future<void> initCore() async {
    initCoreCount++;
  }

  @override
  Future<CoreLifecycleResult> startLifecycle() {
    return startCompleter?.future ?? Future.value(startResult);
  }

  @override
  Future<CoreLifecycleResult> restartLifecycle() {
    lifecycleRestartCount++;
    return restartCompleter?.future ?? Future.value(_restartResult);
  }
}

class _ApplyRecordingSetupAction extends SetupAction {
  int applyCount = 0;

  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {
    applyCount++;
  }
}

class _MemoryScripts extends Scripts {
  @override
  Stream<List<Script>> build() => Stream.value(const []);

  @override
  Future<void> putAndWait(Script script) async => put(script);

  @override
  void put(Script script) {
    state = AsyncData([...value.where((item) => item.id != script.id), script]);
  }
}

class _TestSetupAction extends SetupAction {
  int setRunningCount = 0;
  int applyProfileCount = 0;
  bool setRunningResult = true;
  Completer<void>? firstApplyStarted;
  Completer<void>? firstApplyCompleter;

  @override
  Future<bool> setRunning(bool running, {bool initialize = false}) async {
    setRunningCount++;
    return setRunningResult;
  }

  @override
  Future<bool> applyProfile({
    bool silence = false,
    bool force = false,
    Future<void> Function()? preloadInvoke,
  }) async {
    applyProfileCount++;
    if (applyProfileCount == 1) {
      firstApplyStarted?.complete();
      await firstApplyCompleter?.future;
    }
    return true;
  }
}

const _restartResult = CoreLifecycleResult(
  revision: 1,
  outcome: CoreLifecycleOutcome.applied,
);

class _RestartRecordingCoreAction extends CoreAction {
  int restartCount = 0;
  bool restartResult = true;

  @override
  Future<bool> restartCore() async {
    restartCount++;
    return restartResult;
  }
}

class _FailingRestartCoreAction extends CoreAction {
  @override
  Future<bool> restartCore() async {
    throw _restartFailure;
  }
}

final _restartFailure = Exception('restart failed');

class _AuthorizationSetupAction extends SetupAction {
  final List<AuthorizeCode> authorizationResults;
  final Completer<AuthorizeCode>? pending;
  int authorizationRequestCount = 0;

  _AuthorizationSetupAction(this.authorizationResults, {this.pending});

  @override
  Future<AuthorizeCode> authorizeCore() async {
    final index = authorizationRequestCount++;
    final pending = this.pending;
    if (pending != null) {
      return pending.future;
    }
    return authorizationResults[index];
  }
}

/// Hands off to a Core restart as `_setupConfig` does once TUN was just
/// granted.
class _HandoffSetupAction extends _AuthorizationSetupAction {
  _HandoffSetupAction(super.authorizationResults);

  @override
  Future<bool> applyProfile({
    bool silence = false,
    bool force = false,
    Future<void> Function()? preloadInvoke,
  }) async {
    if (!await requestAdmin(ref.read(patchClashConfigProvider).tun.enable)) {
      return ref.read(coreActionProvider.notifier).restartCore();
    }
    return true;
  }
}

class _RaceSetupAction extends SetupAction {
  int applyProfileDebounceCount = 0;
  int resetCoreTrafficCount = 0;
  final transitions = <bool>[];
  Completer<bool>? startCompleter;
  Completer<bool>? stopCompleter;

  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {
    applyProfileDebounceCount++;
  }

  @override
  Future<bool> setCoreRunning(bool running) async {
    transitions.add(running);
    return running
        ? await startCompleter?.future ?? true
        : await stopCompleter?.future ?? true;
  }

  @override
  void resetCoreTraffic() {
    resetCoreTrafficCount++;
  }
}

class _InitializingSetupAction extends _RaceSetupAction {
  final _initializationCompleter = Completer<void>();

  void continueInitialization() {
    _initializationCompleter.complete();
  }

  @override
  Future<bool> applyProfile({
    bool silence = false,
    bool force = false,
    Future<void> Function()? preloadInvoke,
  }) async {
    await _initializationCompleter.future;
    await preloadInvoke?.call();
    return true;
  }
}

class _RaceCommonAction extends CommonAction {
  int updateTrafficCount = 0;

  @override
  Future<void> updateTraffic() async {
    updateTrafficCount++;
  }
}
