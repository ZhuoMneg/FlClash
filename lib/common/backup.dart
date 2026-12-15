import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/migration.dart';
import 'package:fl_clash/common/mitm_module.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart';

enum BackupFailure { invalid, newerVersion }

const _maxBackupEntries = 10000;
const _maxBackupBytes = 1024 * 1024 * 1024;
const _maxBackupConfigBytes = 16 * 1024 * 1024;

final class BackupException implements Exception {
  final BackupFailure failure;

  const BackupException(this.failure);

  @override
  String toString() => 'BackupException(${failure.name})';
}

/// Archive entries mirror the data directory, so an entry name is also the
/// file's path relative to the home directory.
abstract final class BackupEntries {
  static String profile(Object id) => '$profilesDirectoryName/$id.yaml';

  static String script(Object id) => 'scripts/$id.js';

  static String provider(ClashProvider provider) =>
      '$providersDirectoryName/$rulesProviderDirectoryName/${provider.fileName}';

  static String mitmModule(MitmModule module) =>
      '$mitmDirectoryName/$mitmModulesDirectoryName/${module.fileName}';

  static String mitmResource(String name) =>
      '$mitmDirectoryName/$mitmResourcesDirectoryName/$name';

  /// A remote provider's cache belongs to the Core and downloads again, as
  /// does what a module downloads; only a local module's attachments do not.
  static List<String> of({
    required Iterable<int> profileIds,
    required Iterable<int> scriptIds,
    required Iterable<ClashProvider> providers,
    Iterable<MitmModule> mitmModules = const [],
  }) {
    final localModules = mitmModules.where((item) => !item.isRemote);
    return [
      ...profileIds.map(profile),
      ...scriptIds.map(script),
      ...providers.where((item) => !item.isRemote).map(provider),
      ...localModules.map(mitmModule),
      ...{
        for (final module in localModules) ...mitmAttachments(module).values,
      }.where(_isResourceName).map(mitmResource),
    ];
  }

  static List<String> ofData(MigrationData data) {
    return of(
      profileIds: data.profiles.map((item) => item.id),
      scriptIds: data.scripts.map((item) => item.id),
      providers: data.clashProviders,
      mitmModules: data.mitmModules,
    );
  }

  static Iterable<String> requiredProfiles(Iterable<Profile> profiles) =>
      profiles
          .where((item) => item.type == ProfileType.file)
          .map((item) => profile(item.id));

  /// One that climbed out of the resources directory could carry the CA key.
  static bool _isResourceName(String name) =>
      name.isNotEmpty &&
      name != '.' &&
      name != '..' &&
      !name.contains('/') &&
      !name.contains(r'\');

  static String resolve(String root, String entry) {
    return joinAll([root, ...posix.split(entry)]);
  }
}

typedef BackupArchiveRequest = ({
  String archivePath,
  Map<String, Object?> configMap,
  String databaseSnapshotPath,
  String homeDirPath,
});

typedef RestoreArchiveRequest = ({String archivePath, String stagingDirPath});

Future<void> backupTask(BackupArchiveRequest request) {
  return compute(_backupTask, request);
}

Future<void> _backupTask(BackupArchiveRequest request) async {
  final snapshot = _openBackupDatabase(request.databaseSnapshotPath);
  final (profiles, scripts, providers, modules) = await () async {
    try {
      return await (
        snapshot.profilesDao.query().get(),
        snapshot.scriptsDao.query().get(),
        snapshot.clashProvidersDao.query().get(),
        snapshot.mitmModulesDao.query().get(),
      ).wait;
    } finally {
      await snapshot.close();
    }
  }();
  return writeBackupArchive(
    archivePath: request.archivePath,
    configMap: request.configMap,
    databaseSnapshotPath: request.databaseSnapshotPath,
    homeDirPath: request.homeDirPath,
    entries: BackupEntries.of(
      profileIds: profiles.map((item) => item.id),
      scriptIds: scripts.map((item) => item.id),
      providers: providers,
      mitmModules: modules,
    ),
    requiredEntries: BackupEntries.requiredProfiles(profiles).toSet(),
  );
}

Future<MigrationData> restoreTask(RestoreArchiveRequest request) {
  return compute(_restoreTask, request);
}

Future<MigrationData> _restoreTask(RestoreArchiveRequest request) {
  return readBackupArchive(
    archivePath: request.archivePath,
    stagingDirPath: request.stagingDirPath,
  );
}

@visibleForTesting
Future<void> writeBackupArchive({
  required String archivePath,
  required Map<String, Object?> configMap,
  required String databaseSnapshotPath,
  required String homeDirPath,
  required Iterable<String> entries,
  Set<String> requiredEntries = const {},
}) async {
  final config = ArchiveFile.string(configJsonName, json.encode(configMap));
  if (config.size > _maxBackupConfigBytes) {
    throw const BackupException(BackupFailure.invalid);
  }
  final encoder = ZipFileEncoder()..create(archivePath);
  var count = 1;
  var bytes = config.size;
  Future<void> add(File file, String entry) async {
    final input = InputFileStream(file.path);
    try {
      count++;
      bytes += input.length;
      if (count > _maxBackupEntries || bytes > _maxBackupBytes) {
        throw const BackupException(BackupFailure.invalid);
      }
      encoder.addArchiveFile(ArchiveFile.stream(entry, input));
    } finally {
      await input.close();
    }
  }

  try {
    encoder.addArchiveFile(config);
    await add(File(databaseSnapshotPath), backupDatabaseName);
    for (final entry in entries.toSet()) {
      final file = File(BackupEntries.resolve(homeDirPath, entry));
      if (await file.exists()) {
        await add(file, entry);
      } else if (requiredEntries.contains(entry)) {
        throw const BackupException(BackupFailure.invalid);
      }
    }
  } finally {
    await encoder.close();
  }
}

Database _openBackupDatabase(String path) => Database(
  driftDatabase(
    name: basenameWithoutExtension(path),
    native: DriftNativeOptions(
      databaseDirectory: () async => Directory(dirname(path)),
      tempDirectoryPath: () async => dirname(path),
    ),
  ),
);

/// Writes nothing outside [stagingDirPath]; the files the result names are left
/// there at their [BackupEntries] paths.
@visibleForTesting
Future<MigrationData> readBackupArchive({
  required String archivePath,
  required String stagingDirPath,
}) async {
  final configMap = await _extract(archivePath, stagingDirPath);
  final version = configMap['version'] ?? 0;
  if (version == 0) {
    return migrateLegacyConfig(
      configMap: configMap,
      sourcePath: stagingDirPath,
      targetPath: stagingDirPath,
    );
  }
  final databaseFile = File(join(stagingDirPath, backupDatabaseName));
  if (!await databaseFile.exists()) {
    return MigrationData(configMap: configMap);
  }
  final schemaVersion = await _readSchemaVersion(databaseFile);
  final database = _openBackupDatabase(databaseFile.path);
  try {
    if (schemaVersion > database.schemaVersion) {
      throw const BackupException(BackupFailure.newerVersion);
    }
    final results = await Future.wait([
      database.profilesDao.query().get(),
      database.scriptsDao.query().get(),
      (database.select(database.rules)..orderBy([
            (t) => OrderingTerm(expression: t.order, nulls: NullsOrder.last),
          ]))
          .map((item) => item.toRule())
          .get(),
      database
          .select(database.disabledRules)
          .map((item) => item.toDisabledRule())
          .get(),
      (database.select(database.proxyGroups)..orderBy([
            (t) => OrderingTerm(expression: t.order, nulls: NullsOrder.last),
          ]))
          .map((item) => item.toProxyGroup())
          .get(),
      database.clashProvidersDao.query().get(),
      database.customProxiesDao.query().get(),
      database.proxyDialers.readable((row) => row.toProxyDialer()).get(),
      database.mitmModulesDao.query().get(),
      database.iconSetsDao.query().get(),
    ]);
    return MigrationData(
      configMap: configMap,
      profiles: results[0].cast<Profile>(),
      scripts: results[1].cast<Script>(),
      rules: results[2].cast<Rule>(),
      disabledRules: results[3].cast<DisabledRule>(),
      proxyGroups: results[4].cast<ProxyGroup>(),
      clashProviders: results[5].cast<ClashProvider>(),
      customProxies: results[6].cast<CustomProxy>(),
      proxyDialers: results[7].cast<ProxyDialer>(),
      mitmModules: results[8].cast<MitmModule>(),
      iconSets: results[9].cast<IconSet>(),
    );
  } finally {
    await database.close();
  }
}

class _BackupOutput extends OutputFileStream {
  _BackupOutput(String path, this.limit)
    : super.withFileHandle(FileHandle(path, mode: FileAccess.write));

  final int limit;

  void _reserve(int count) {
    if (count > limit - length) {
      throw const BackupException(BackupFailure.invalid);
    }
  }

  @override
  void writeByte(int value) {
    _reserve(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _reserve(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }
}

Future<Map<String, Object?>> _extract(
  String archivePath,
  String stagingDirPath,
) async {
  await Directory(stagingDirPath).create(recursive: true);
  final input = InputFileStream(archivePath);
  try {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeStream(input);
    } on Exception {
      throw const BackupException(BackupFailure.invalid);
    }
    if (archive.files.length > _maxBackupEntries) {
      throw const BackupException(BackupFailure.invalid);
    }
    final files = LinkedHashMap<String, ArchiveFile>(
      equals: context.equals,
      hashCode: context.hash,
    );
    var declared = 0;
    for (final file in archive.files.where((entry) => entry.isFile)) {
      final outPath = _stagedEntryPath(stagingDirPath, file.name);
      if (outPath == null) continue;
      declared += file.size;
      if (file.size < 0 ||
          declared > _maxBackupBytes ||
          files.containsKey(outPath)) {
        throw const BackupException(BackupFailure.invalid);
      }
      files[outPath] = file;
    }
    Future<int> extract(String path, ArchiveFile file, int limit) async {
      if (file.size > limit) throw const BackupException(BackupFailure.invalid);
      await Directory(dirname(path)).create(recursive: true);
      final output = _BackupOutput(path, limit);
      try {
        file.writeContent(output);
        return output.length;
      } finally {
        await output.close();
      }
    }

    final configPath = join(stagingDirPath, configJsonName);
    final config = files.remove(configPath);
    if (config == null) throw const BackupException(BackupFailure.invalid);
    var remaining =
        _maxBackupBytes -
        await extract(configPath, config, _maxBackupConfigBytes);
    final map = _decodeConfig(await File(configPath).readAsBytes());
    final version = map['version'] ?? 0;
    if (version is! int || version < 0) {
      throw const BackupException(BackupFailure.invalid);
    }
    if (version > Migration.currentVersion) {
      throw const BackupException(BackupFailure.newerVersion);
    }
    for (final entry in files.entries) {
      remaining -= await extract(entry.key, entry.value, remaining);
    }
    return map;
  } finally {
    await input.close();
  }
}

/// `posix.normalize` collapses `a/../b`, but a name that starts with `../`
/// normalizes to itself and an absolute one stays absolute, so either would
/// write wherever the archive asks. A backup file is untrusted input.
String? _stagedEntryPath(String stagingDirPath, String name) {
  final normalized = posix.normalize(name.replaceAll('\\', '/'));
  if (normalized.isEmpty ||
      posix.isAbsolute(normalized) ||
      normalized == '..' ||
      normalized.startsWith('../')) {
    return null;
  }
  final outPath = normalize(BackupEntries.resolve(stagingDirPath, normalized));
  if (!isWithin(stagingDirPath, outPath)) {
    return null;
  }
  return outPath;
}

Map<String, Object?> _decodeConfig(List<int> source) {
  final Object? decoded;
  try {
    decoded = json.decode(utf8.decode(source));
  } on FormatException {
    throw const BackupException(BackupFailure.invalid);
  }
  if (decoded is! Map<String, Object?>) {
    throw const BackupException(BackupFailure.invalid);
  }
  return decoded;
}

/// Opening the database through drift would already run its migrations, so the
/// version is read from the file header: SQLite keeps `user_version` as a
/// big-endian integer at byte 60.
Future<int> _readSchemaVersion(File databaseFile) async {
  final handle = await databaseFile.open();
  try {
    final header = await handle.read(64);
    if (header.length < 64) {
      throw const BackupException(BackupFailure.invalid);
    }
    return ByteData.sublistView(header).getInt32(60);
  } finally {
    await handle.close();
  }
}
