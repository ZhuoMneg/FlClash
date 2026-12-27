part of '../action.dart';

typedef BackupDelivery = Future<bool> Function(String archivePath);

/// Returns the archive to restore, or null when the user backed out. A source
/// that downloads writes to [downloadPath], which is removed afterwards.
typedef BackupFetch = Future<String?> Function(String downloadPath);

// Drift reads script and profile timestamps back in whole seconds.
bool _samePersistedTime(DateTime? current, DateTime? expected) =>
    current == expected ||
    expected != null &&
        current?.microsecondsSinceEpoch ==
            expected.microsecondsSinceEpoch ~/
                Duration.microsecondsPerSecond *
                Duration.microsecondsPerSecond;

@Riverpod(keepAlive: true)
class BackupAction extends _$BackupAction {
  final _archives = SerialTaskScheduler();

  @override
  void build() {}

  Future<void> _discardTemporary(FileSystemEntity entry) async {
    try {
      await entry.safeDelete(recursive: entry is Directory);
    } on FileSystemException catch (error) {
      commonPrint.log(
        'Backup cleanup failed for ${entry.path}: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
  }

  Future<T?> _publishFile<T>(
    File staged,
    File target, {
    required bool Function() current,
    required Future<T?> Function() persist,
  }) {
    return _archives.run(() async {
      if (!current()) return null;
      final previous = File('${staged.path}.previous');
      final replaced = await target.exists();
      var restoring = false;
      try {
        if (replaced) await target.copy(previous.path);
        if (!current()) return null;
        staged.renameSync(target.path);
        try {
          return await persist();
        } catch (writeError) {
          if (replaced) {
            restoring = true;
            try {
              previous.renameSync(target.path);
            } on FileSystemException catch (error) {
              throw FileSystemException(
                'Database write failed (${writeError.runtimeType}). Previous file retained: ${error.message}',
                previous.path,
                error.osError,
              );
            }
          } else {
            await target.safeDelete();
          }
          rethrow;
        }
      } finally {
        if (!restoring) await _discardTemporary(previous);
      }
    });
  }

  Future<bool> backup(BackupDelivery deliver) {
    return _withWorkDir((workDir) async {
      final archive = await _archives.run(() => _createArchive(workDir));
      return deliver(archive);
    });
  }

  Future<bool> restore(RestoreOption option, BackupFetch fetch) {
    return _withWorkDir((workDir) async {
      final archivePath = await fetch(join(workDir, 'download.zip'));
      if (archivePath == null) {
        return false;
      }
      final stagingDirPath = join(workDir, 'staging');
      final MigrationData data;
      try {
        data = await restoreTask((
          archivePath: archivePath,
          stagingDirPath: stagingDirPath,
        ));
      } on BackupException catch (e) {
        throw MessageException(switch (e.failure) {
          BackupFailure.invalid => currentAppLocalizations.invalidBackupFile,
          BackupFailure.newerVersion =>
            currentAppLocalizations.backupFromNewerVersion,
        });
      }
      await applyRestore(data, option, stagingDirPath: stagingDirPath);
      return true;
    });
  }

  Future<bool> _withWorkDir(Future<bool> Function(String workDir) run) async {
    final workDir = Directory(join(await appPath.tempPath, 'backup$uniqueId'));
    await workDir.create(recursive: true);
    try {
      return await run(workDir.path);
    } finally {
      await _discardTemporary(workDir);
      await _discardLegacyStaging();
    }
  }

  /// Earlier versions staged restores in the home directory and never removed
  /// the downloaded archive.
  Future<void> _discardLegacyStaging() async {
    final homeDirPath = await appPath.homeDirPath;
    await _discardTemporary(File(join(homeDirPath, 'backup.zip')));
    await _discardTemporary(Directory(join(homeDirPath, 'restore')));
  }

  Future<String> _createArchive(String workDir) async {
    final databaseSnapshotPath = join(workDir, backupDatabaseName);
    await database.customStatement('VACUUM INTO ?', [databaseSnapshotPath]);
    final config = ref.read(configProvider);
    final configMap = config
        .copyWith(
          networkProps: config.networkProps.copyWith(
            networkTunnel: const NetworkTunnelSettings(),
          ),
        )
        .toJson();
    configMap['version'] = await preferences.getVersion();
    final archivePath = join(workDir, 'backup.zip');
    await backupTask((
      archivePath: archivePath,
      configMap: configMap,
      databaseSnapshotPath: databaseSnapshotPath,
      homeDirPath: await appPath.homeDirPath,
    ));
    return archivePath;
  }

  @visibleForTesting
  Future<void> applyRestore(
    MigrationData data,
    RestoreOption option, {
    String? stagingDirPath,
  }) => _archives.run(() async {
    final configMap = data.configMap;
    final config = option == RestoreOption.onlyProfiles || configMap == null
        ? null
        : Config.fromJson(configMap);
    final isOverride =
        ref.read(appSettingProvider).restoreStrategy ==
        RestoreStrategy.override;
    final previousProviders = await database.clashProvidersDao.query().get();
    final profiles = ref.read(profilesActionProvider.notifier);
    final scripts = ref.read(scriptsActionProvider.notifier);
    late final bool restored;
    Future<void> persist() async {
      restored = await database.restore(
        data.profiles,
        data.scripts,
        data.rules,
        data.disabledRules,
        data.proxyGroups,
        clashProviders: data.clashProviders,
        customProxies: data.customProxies,
        proxyDialers: data.proxyDialers,
        mitmModules: data.mitmModules,
        isOverride: isOverride,
      );
      if (isOverride && restored) {
        profiles._downloads.clear();
        profiles._sourceEdits.clear();
        scripts._downloads.clear();
        return;
      }
      for (final profile in data.profiles) {
        profiles._forgetDownload(profile.id);
      }
      for (final script in data.scripts) {
        scripts._downloads.remove(script.id);
      }
    }

    await _applyStagedFiles(data, stagingDirPath, persist);
    await _clearReplacedProviderCaches(previousProviders);
    final active = ref.read(currentProfileIdProvider);
    var selected = config == null ? active : config.currentProfileId;
    if (isOverride &&
        restored &&
        selected != null &&
        data.profiles.getProfile(selected) == null) {
      selected = data.profiles.firstOrNull?.id;
    }
    if (config == null) {
      if (selected != active) {
        ref.read(currentProfileIdProvider.notifier).value = selected;
      }
    } else {
      _restoreConfig(config.copyWith(currentProfileId: selected), configMap);
    }
    await _restoreMitmModules();
    // A changed ID already triggers fullSetup in CoreManager.
    if (restored &&
        active != null &&
        selected == active &&
        ref.read(initProvider) &&
        ref.read(currentProfileIdProvider) == active) {
      ref.invalidate(setupStateProvider(active));
      final setup = ref.read(setupActionProvider.notifier);
      setup._inputRevision++;
      setup.applyProfileDebounce(force: true);
    }
  });

  void _restoreConfig(Config config, Map<String, Object?>? configMap) {
    // A desktop backup carries no package lists; the apps picked here stay.
    final accessControlProps = config.vpnProps.accessControlProps.hasPackages
        ? config.vpnProps.accessControlProps
        : ref.read(vpnSettingProvider).accessControlProps;
    writeConfig(
      ref,
      config.copyWith(
        davProps: config.davProps ?? ref.read(davSettingProvider),
        networkProps: config.networkProps.networkTunnel.configured
            ? config.networkProps
            : config.networkProps.copyWith(
                networkTunnel: ref.read(networkSettingProvider).networkTunnel,
              ),
        vpnProps: config.vpnProps.copyWith(
          accessControlProps: accessControlProps,
        ),
      ),
    );
    if (unusableMixedPort(configMap?['patchClashConfig']) case final value?) {
      dialogs.showMixedPortReset(value, config.patchClashConfig.mixedPort);
    }
  }

  Future<void> _restoreMitmModules() async {
    final action = ref.read(mitmModulesActionProvider.notifier);
    await action.recheckConsent();
    await action.clean();
    if (ref.mounted) {
      unawaited(action.autoUpdate());
    }
  }

  Future<void> _applyStagedFiles(
    MigrationData data,
    String? stagingDirPath,
    Future<void> Function() persist,
  ) async {
    final homeDirPath = await appPath.homeDirPath;
    final originals = Directory(join(homeDirPath, 'restore-$uniqueId'));
    final copied = <String, bool>{};
    final requiredFiles = BackupEntries.requiredFiles(data);
    final previousProfiles = {
      for (final p in await database.profilesDao.query().get()) p.id: p,
    };
    final previousScripts = {
      for (final s in await database.scriptsDao.query().get()) s.id: s,
    };
    final incompatible = {
      for (final p in data.profiles)
        if (p.type == ProfileType.url &&
            (previousProfiles[p.id]?.url != p.url ||
                previousProfiles[p.id]?.ageSecretKey != p.ageSecretKey))
          BackupEntries.profile(p.id),
      for (final s in data.scripts)
        if (s.url?.isNotEmpty == true && previousScripts[s.id]?.url != s.url)
          BackupEntries.script(s.id),
    };
    final oldCaches = {
      for (final p in previousProfiles.values)
        if (p.type == ProfileType.url) BackupEntries.profile(p.id),
      for (final s in previousScripts.values)
        if (s.url?.isNotEmpty == true) BackupEntries.script(s.id),
    };
    Future<void> copy(File source, File target) async {
      await target.parent.create(recursive: true);
      await source.copy(target.path);
    }

    final failures = <FileSystemException>[];
    try {
      final entries = stagingDirPath == null
          ? const <String>[]
          : BackupEntries.ofData(data);
      for (final entry in entries) {
        final staged = File(BackupEntries.resolve(stagingDirPath!, entry));
        final present = await BackupEntries.present(staged, entry);
        if (!present) {
          if (requiredFiles.contains(entry)) {
            throw FileSystemException(
              'Incomplete backup: missing local file',
              entry,
            );
          }
          if (!incompatible.contains(entry)) continue;
        }
        final target = File(BackupEntries.resolve(homeDirPath, entry));
        final replaced = await target.exists();
        if (!present && !replaced) continue;
        if (!present && !oldCaches.contains(entry)) {
          throw FileSystemException(
            'Cannot replace an unrelated local file',
            entry,
          );
        }
        if (replaced) {
          await copy(
            target,
            File(BackupEntries.resolve(originals.path, entry)),
          );
        }
        copied[entry] = replaced;
        if (present) {
          await copy(staged, target);
        } else if (replaced) {
          await target.delete();
        }
      }
      // The Core reads these files directly, so they must roll back with the source.
      for (final provider in data.clashProviders) {
        if (provider.isRemote) continue;
        final entry = '${BackupEntries.provider(provider)}.mrs';
        final compiled = File(await provider.compiledPath);
        final replaced = await compiled.exists();
        if (replaced) {
          final backup = File(BackupEntries.resolve(originals.path, entry));
          await backup.parent.create(recursive: true);
          await compiled.rename(backup.path);
        }
        copied[entry] = replaced;
      }
      await persist();
    } catch (error) {
      for (final MapEntry(key: entry, value: replaced) in copied.entries) {
        final target = File(BackupEntries.resolve(homeDirPath, entry));
        try {
          if (replaced) {
            await copy(
              File(BackupEntries.resolve(originals.path, entry)),
              target,
            );
          } else {
            await target.safeDelete();
          }
        } on FileSystemException catch (failure) {
          failures.add(failure);
        }
      }
      if (failures.isNotEmpty) {
        throw FileSystemException(
          'Restore failed (${error.runtimeType}). Incomplete rollback: ${failures.join(", ")}',
          originals.path,
          failures.first.osError,
        );
      }
      rethrow;
    } finally {
      if (failures.isEmpty) await _discardTemporary(originals);
    }
  }

  Future<void> _clearReplacedProviderCaches(
    List<ClashProvider> previousProviders,
  ) async {
    final kept = (await database.clashProvidersDao.fileNames().get()).toSet();
    for (final provider in previousProviders) {
      if (kept.contains(provider.fileName)) {
        continue;
      }
      await _discardTemporary(File(await provider.path));
      await _discardTemporary(File(await provider.compiledPath));
    }
  }
}
