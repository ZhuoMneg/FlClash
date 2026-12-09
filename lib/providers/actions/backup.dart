part of '../action.dart';

typedef BackupDelivery = Future<bool> Function(String archivePath);

/// Returns the archive to restore, or null when the user backed out. A source
/// that downloads writes to [downloadPath], which is removed afterwards.
typedef BackupFetch = Future<String?> Function(String downloadPath);

@Riverpod(keepAlive: true)
class BackupAction extends _$BackupAction {
  @override
  void build() {}

  Future<bool> backup(BackupDelivery deliver) {
    return _withWorkDir((workDir) async {
      return deliver(await _createArchive(workDir));
    });
  }

  Future<bool> restore(RestoreOption option, BackupFetch fetch) {
    return _withWorkDir((workDir) async {
      final archivePath = await fetch(join(workDir, 'download.zip'));
      if (archivePath == null) {
        return false;
      }
      final stagingDirPath = join(workDir, 'staging');
      try {
        final data = await restoreTask((
          archivePath: archivePath,
          stagingDirPath: stagingDirPath,
        ));
        await applyRestore(data, option, stagingDirPath: stagingDirPath);
      } on BackupException catch (e) {
        throw MessageException(switch (e.failure) {
          BackupFailure.invalid => currentAppLocalizations.invalidBackupFile,
          BackupFailure.newerVersion =>
            currentAppLocalizations.backupFromNewerVersion,
        });
      }
      return true;
    });
  }

  Future<bool> _withWorkDir(Future<bool> Function(String workDir) run) async {
    final workDir = Directory(join(await appPath.tempPath, 'backup$uniqueId'));
    await workDir.create(recursive: true);
    try {
      return await run(workDir.path);
    } finally {
      await workDir.safeDelete(recursive: true);
      await _discardLegacyStaging();
    }
  }

  /// Earlier versions staged restores in the home directory and never removed
  /// the downloaded archive.
  Future<void> _discardLegacyStaging() async {
    final homeDirPath = await appPath.homeDirPath;
    await File(join(homeDirPath, 'backup.zip')).safeDelete();
    await Directory(join(homeDirPath, 'restore')).safeDelete(recursive: true);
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
  }) async {
    final configMap = data.configMap;
    final restoreConfig =
        option != RestoreOption.onlyProfiles && configMap != null;
    final network = configMap?['networkProps'];
    if (network case {
      'networkTunnel': final Object tunnel,
    } when restoreConfig) {
      // Config.fromJson salvages malformed fields, including tunnel credentials.
      try {
        decodeNetworkTunnelSettings(tunnel, allowEmpty: true);
      } on FormatException {
        throw const BackupException(BackupFailure.invalid);
      }
    }
    final config = restoreConfig ? Config.fromJson(configMap) : null;
    final isOverride =
        ref.read(appSettingProvider).restoreStrategy ==
        RestoreStrategy.override;
    final hasDatabaseSnapshot =
        stagingDirPath != null &&
        configMap?['version'] != null &&
        configMap?['version'] != 0 &&
        await File(join(stagingDirPath, backupDatabaseName)).exists();
    if (stagingDirPath != null) {
      for (final entry in BackupEntries.requiredProfiles(data.profiles)) {
        if (!await File(
          BackupEntries.resolve(stagingDirPath, entry),
        ).exists()) {
          throw const BackupException(BackupFailure.invalid);
        }
      }
    }
    final previousProviders = await database.clashProvidersDao.query().get();
    final putBack = stagingDirPath == null
        ? null
        : await _copyStagedFiles(data, stagingDirPath);
    try {
      await database.restore(
        data.profiles,
        data.scripts,
        data.rules,
        data.disabledRules,
        data.proxyGroups,
        clashProviders: data.clashProviders,
        customProxies: data.customProxies,
        proxyDialers: data.proxyDialers,
        mitmModules: data.mitmModules,
        iconSets: option == RestoreOption.onlyProfiles || !hasDatabaseSnapshot
            ? null
            : data.iconSets,
        isOverride: isOverride,
        allowEmptyOverride: hasDatabaseSnapshot,
      );
    } catch (_) {
      await putBack?.call();
      rethrow;
    }
    await _clearReplacedProviderCaches(previousProviders);
    await _clearOutdatedCompiledRuleSets(data.clashProviders);
    if (config == null) {
      await _restoreMitmModules();
      await _applyRestoredProfile();
      return;
    }
    // A desktop backup carries no package lists; the apps picked here stay.
    final accessControlProps = config.vpnProps.accessControlProps.hasPackages
        ? config.vpnProps.accessControlProps
        : ref.read(vpnSettingProvider).accessControlProps;
    writeConfig(
      ref,
      config.copyWith(
        davProps: config.davProps ?? ref.read(davSettingProvider),
        networkProps: isNetworkTunnelEmpty(config.networkProps.networkTunnel)
            ? config.networkProps.copyWith(
                networkTunnel: ref.read(networkSettingProvider).networkTunnel,
              )
            : config.networkProps,
        vpnProps: config.vpnProps.copyWith(
          accessControlProps: accessControlProps,
        ),
      ),
    );
    if (unusableMixedPort(configMap?['patchClashConfig']) case final value?) {
      dialogs.showMixedPortReset(value, config.patchClashConfig.mixedPort);
    }
    await _restoreMitmModules();
    await _applyRestoredProfile();
  }

  Future<void> _applyRestoredProfile() async {
    ref.invalidate(setupStateProvider);
    if (!ref.read(initProvider) ||
        ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    ref.invalidate(profilesStreamProvider);
    await ref.read(profilesStreamProvider.future);
    if (!await ref
        .read(setupActionProvider.notifier)
        .applyProfile(force: true)) {
      throw MessageException(currentAppLocalizations.error);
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

  /// The files go in before the rows that name them, so the returned callback
  /// is how a restore whose rows fail takes them back out.
  Future<Future<void> Function()> _copyStagedFiles(
    MigrationData data,
    String stagingDirPath,
  ) async {
    final homeDirPath = await appPath.homeDirPath;
    final replacedDirPath = join(stagingDirPath, 'replaced');
    final copied = <String, bool>{};
    Future<void> putBack() async {
      for (final MapEntry(key: entry, value: replaced) in copied.entries) {
        final target = BackupEntries.resolve(homeDirPath, entry);
        if (replaced) {
          await File(
            BackupEntries.resolve(replacedDirPath, entry),
          ).safeCopy(target);
        } else {
          await File(target).safeDelete();
        }
      }
    }

    try {
      final missingUrlProfiles = {
        for (final profile in data.profiles)
          if (profile.type == ProfileType.url)
            BackupEntries.profile(profile.id),
      };
      for (final entry in BackupEntries.ofData(data)) {
        final staged = File(BackupEntries.resolve(stagingDirPath, entry));
        if (!await staged.exists()) {
          if (missingUrlProfiles.contains(entry)) {
            final target = File(BackupEntries.resolve(homeDirPath, entry));
            if (await target.exists()) {
              await target.safeCopy(
                BackupEntries.resolve(replacedDirPath, entry),
              );
              copied[entry] = true;
              await target.delete();
            }
          }
          continue;
        }
        final target = File(BackupEntries.resolve(homeDirPath, entry));
        final replaced = await target.exists();
        if (replaced) {
          await target.safeCopy(BackupEntries.resolve(replacedDirPath, entry));
        }
        copied[entry] = replaced;
        await staged.safeCopy(target.path);
      }
    } catch (_) {
      await putBack();
      rethrow;
    }
    return putBack;
  }

  Future<void> _clearReplacedProviderCaches(
    List<ClashProvider> previousProviders,
  ) async {
    final kept = (await database.clashProvidersDao.fileNames().get()).toSet();
    for (final provider in previousProviders) {
      if (kept.contains(provider.fileName)) {
        continue;
      }
      await File(await provider.path).safeDelete();
      await File(await provider.compiledPath).safeDelete();
    }
  }

  /// A restored source outdates the mrs compiled from the one it replaced.
  Future<void> _clearOutdatedCompiledRuleSets(
    List<ClashProvider> restored,
  ) async {
    for (final provider in restored) {
      if (!provider.isRemote) {
        await File(await provider.compiledPath).safeDelete();
      }
    }
  }
}
