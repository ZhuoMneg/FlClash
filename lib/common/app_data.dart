import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';

Future<void> resetUnreadablePreferences() async {
  final file = File(await appPath.sharedPreferencesPath);
  if (await file.exists()) await file.rename('${file.path}.$uniqueId.previous');
}

Future<void> clearAppData() async {
  if (await preferences.isInit) {
    await preferences.clearPreferences();
  } else if (system.isWindows || system.isLinux) {
    final file = File(await appPath.sharedPreferencesPath);
    if (await file.exists()) await file.delete();
  } else {
    await preferences.clearPreferences();
  }
  try {
    await database.close();
  } catch (error) {
    // Drift rethrows a failed open from close; that file still has to go.
    commonPrint.log(
      'close database failed: $error',
      logLevel: LogLevel.warning,
    );
  }
  final databasePath = await appPath.databasePath;
  await File(databasePath).safeDelete(recursive: true);
  await File('$databasePath-wal').safeDelete(recursive: true);
  await File('$databasePath-shm').safeDelete(recursive: true);
  await Directory(await appPath.profilesPath).safeDelete(recursive: true);
}
