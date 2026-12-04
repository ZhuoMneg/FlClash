import 'dart:io';

import 'package:drift/drift.dart';
import 'package:fl_clash/common/app_data.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/preferences_store.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../helpers/app_paths.dart';
import '../helpers/preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;

  setUpAll(() async {
    home = Directory.systemTemp.createTempSync('flclash-app-data-');
    await useAppPaths(home);
  });

  tearDownAll(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  test('clears what a startup failure left behind without the Core', () async {
    await mockPreferences();
    await preferences.setVersion(7);
    final databaseFile = File(await appPath.databasePath)
      ..writeAsStringSync('not a database');
    final profilesDir = Directory(join(await appPath.profilesPath, '1'))
      ..createSync(recursive: true);
    final broken = db.Database(
      LazyDatabase(() async => throw const FileSystemException('corrupt')),
    );
    final previous = db.database;
    db.database = broken;
    addTearDown(() => db.database = previous);
    await expectLater(broken.profilesDao.query().get(), throwsA(anything));

    await clearAppData();

    expect(await preferences.getVersion(), 0);
    expect(
      databaseFile.existsSync(),
      isFalse,
      reason:
          'a database that failed to open rethrows from close, and it is '
          'the file most likely to be why startup failed',
    );
    expect(profilesDir.parent.existsSync(), isFalse);
  });

  test(
    'resetting startup preferences preserves the database and profiles',
    () async {
      final prefs = File(await appPath.sharedPreferencesPath)
        ..writeAsStringSync('broken JSON');
      final dbFile = File(await appPath.databasePath)
        ..writeAsStringSync('existing db');
      final profile = File(join(await appPath.profilesPath, 'kept.yaml'));
      await profile.parent.create(recursive: true);
      await profile.writeAsString('existing nodes');
      await resetUnreadablePreferences();
      expect(prefs.existsSync(), isFalse);
      final backup = prefs.parent.listSync().whereType<File>().singleWhere(
        (f) =>
            f.path.startsWith('${prefs.path}.') && f.path.endsWith('.previous'),
      );
      expect(backup.readAsStringSync(), 'broken JSON');
      expect(dbFile.readAsStringSync(), 'existing db');
      expect(profile.readAsStringSync(), 'existing nodes');
    },
  );

  test(
    'clears a corrupt desktop preference file when the store cannot open',
    () async {
      if (!Platform.isWindows && !Platform.isLinux) return;
      final path = await appPath.sharedPreferencesPath;
      final file = File(path)..writeAsStringSync('{"flutter.config":');
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesStorePlatform.instance = AtomicFilePreferencesStore(
        Future.value(path),
      );
      await preferences.rebind();
      expect(await preferences.isInit, isFalse);

      final broken = db.Database(
        LazyDatabase(() async => throw const FileSystemException('corrupt')),
      );
      final previous = db.database;
      db.database = broken;
      addTearDown(() async {
        db.database = previous;
        await mockPreferences();
      });

      await clearAppData();

      expect(await file.exists(), isFalse);
    },
  );
}
