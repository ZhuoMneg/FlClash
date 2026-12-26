part of '../action.dart';

@Riverpod(keepAlive: true)
class ProfilesAction extends _$ProfilesAction {
  CoreController get _core => ref.read(coreHandlerProvider);
  final _downloads = <int, Future<Profile?>>{};
  final _sourceEdits = <int>{};

  SerialTaskScheduler get _archives =>
      ref.read(backupActionProvider.notifier)._archives;

  @override
  void build() {}

  void updateCurrentSelectedMap(String groupName, String proxyName) {
    final currentProfile = ref.read(currentProfileProvider);
    if (currentProfile != null &&
        currentProfile.selectedMap[groupName] != proxyName) {
      final selectedMap = Map<String, String>.from(currentProfile.selectedMap)
        ..[groupName] = proxyName;
      ref
          .read(profilesProvider.notifier)
          .put(currentProfile.copyWith(selectedMap: selectedMap));
    }
  }

  /// An empty [proxyName] forgets the group's pick.
  void setSelection(int profileId, String groupName, String proxyName) {
    final profile = ref.read(profilesProvider).getProfile(profileId);
    if (profile == null ||
        (profile.selectedMap[groupName] ?? '') == proxyName) {
      return;
    }
    final selectedMap = Map<String, String>.from(profile.selectedMap);
    if (proxyName.isEmpty) {
      selectedMap.remove(groupName);
    } else {
      selectedMap[groupName] = proxyName;
    }
    ref
        .read(profilesProvider.notifier)
        .put(profile.copyWith(selectedMap: selectedMap));
  }

  void _forgetDownload(int id) {
    unawaited(_downloads.remove(id));
    _sourceEdits.remove(id);
  }

  Future<void> deleteProfile(int id) async {
    _forgetDownload(id);
    await ref.read(profilesProvider.notifier).del(id);
    await clearEffect(id);
    final currentProfileId = ref.read(currentProfileIdProvider);
    if (currentProfileId == id) {
      final profiles = ref.read(profilesProvider);
      if (profiles.isNotEmpty) {
        final updateId = profiles.first.id;
        ref.read(currentProfileIdProvider.notifier).value = updateId;
      } else {
        ref.read(currentProfileIdProvider.notifier).value = null;
        unawaited(ref.read(setupActionProvider.notifier).setRunning(false));
      }
    }
  }

  Future<String?> validateConfigWithData(List<int> data) async {
    return _core.validateConfigWithData(data);
  }

  Future<void> autoUpdateProfiles() async {
    for (final id in [
      for (final profile in ref.read(profilesProvider)) profile.id,
    ]) {
      final profile = ref.read(profilesProvider).getProfile(id);
      if (profile == null || !profile.autoUpdate) continue;
      final isNotNeedUpdate = profile.lastUpdateDate
          ?.add(profile.autoUpdateDuration)
          .isBeforeNow;
      if (isNotNeedUpdate == false || profile.type != ProfileType.url) {
        continue;
      }
      try {
        await updateProfile(profile);
      } catch (e) {
        commonPrint.log(compactError(e), logLevel: LogLevel.warning);
      }
    }
  }

  void putProfile(Profile profile) {
    if (_sourceEdits.contains(profile.id)) _forgetDownload(profile.id);
    ref.read(profilesProvider.notifier).put(profile);
    if (ref.read(currentProfileIdProvider) != null) return;
    ref.read(currentProfileIdProvider.notifier).value = profile.id;
  }

  Future<List<Profile>> providerUsers(Profile profile) async {
    if (profile.type == ProfileType.custom) {
      return const [];
    }
    final users = await ref
        .read(clashProvidersActionProvider.notifier)
        .profilesReferencing(ProviderKind.proxy, profile.realLabel);
    return [
      for (final user in users)
        if (user.id != profile.id) user,
    ];
  }

  /// Where a profile's own group takes a name, the name stands for that group.
  Future<List<Profile>> proxyUsers(Set<String> names) async {
    final (ruleTargets, dialerTargets) = await (
      database.rulesDao.targetsNaming(names),
      database.proxyDialersDao.targetsNaming(names),
    ).wait;
    final users = <Profile>[];
    for (final profile in ref.read(profilesProvider)) {
      if (profile.type != ProfileType.custom) {
        continue;
      }
      final groups = await database.proxyGroupsDao.query(profile.id).get();
      final inUse = proxyNamesInUse(
        names.difference({for (final group in groups) group.name}),
        groups: groups,
        ruleTargets: ruleTargets[profile.id] ?? const {},
        dialerTargets: dialerTargets[profile.id] ?? const {},
        overrides: profile.overrides,
      );
      if (inUse.isNotEmpty) {
        users.add(profile);
      }
    }
    return users;
  }

  Future<Set<String>> groupsInUse(int profileId, Set<int> groupIds) async {
    final groups = await database.proxyGroupsDao.query(profileId).get();
    final names = {
      for (final group in groups)
        if (groupIds.contains(group.id)) group.name,
    };
    final (ruleTargets, dialerTargets) = await (
      database.rulesDao.targetsNaming(names),
      database.proxyDialersDao.targetsNaming(names),
    ).wait;
    return proxyNamesInUse(
      names,
      groups: groups.where((group) => !groupIds.contains(group.id)),
      ruleTargets: ruleTargets[profileId] ?? const {},
      dialerTargets: dialerTargets[profileId] ?? const {},
      overrides:
          ref.read(profilesProvider).getProfile(profileId)?.overrides ??
          const ProfileOverrides(),
    );
  }

  Future<void> updateProfiles() async {
    for (final id in [
      for (final profile in ref.read(profilesProvider)) profile.id,
    ]) {
      final profile = ref.read(profilesProvider).getProfile(id);
      if (profile == null || profile.type != ProfileType.url) continue;
      await updateProfile(profile, showLoading: true);
    }
  }

  Future<void> ensureProfileFile(Profile profile) async {
    if (profile.type != ProfileType.url) return;
    final file = File(await appPath.getProfilePath(profile.id.toString()));
    final stat = await file.stat();
    if (stat.type == FileSystemEntityType.file && stat.size > 0 ||
        !_sameSource(profile)) {
      return;
    }
    var active = _downloads[profile.id] ?? _refresh(profile);
    while (true) {
      await active;
      final next = _downloads[profile.id];
      if (next == null) return;
      active = next;
    }
  }

  Future<void> refreshProfile(int id) async {
    final profile = ref.read(profilesProvider).getProfile(id);
    if (profile == null || profile.type != ProfileType.url) return;
    await updateProfile(profile, showLoading: true);
  }

  Future<Profile> saveEditedProfile(
    Profile original,
    Profile edited,
    Uint8List bytes,
  ) {
    return edited.saveFile(
      bytes,
      validate: (path, key) => _core.validateProfile(path, key),
      commit: (updated, staged, target) async {
        final saved = await _publish(
          original,
          updated,
          staged,
          target,
          editing: true,
        );
        if (saved == null) {
          throw MessageException(currentAppLocalizations.updateFailed);
        }
      },
    );
  }

  bool _sameSource(Profile profile, {bool persisted = false}) {
    final latest = ref.read(profilesProvider).getProfile(profile.id);
    final updated = profile.lastUpdateDate;
    return latest != null &&
        latest.type == profile.type &&
        latest.url == profile.url &&
        latest.ageSecretKey == profile.ageSecretKey &&
        latest.scriptId == profile.scriptId &&
        (latest.lastUpdateDate == updated ||
            // Drift reads this column back in whole seconds.
            persisted &&
                updated != null &&
                latest.lastUpdateDate?.microsecondsSinceEpoch ==
                    updated.microsecondsSinceEpoch ~/
                        Duration.microsecondsPerSecond *
                        Duration.microsecondsPerSecond);
  }

  Profile _mergeEdit(Profile original, Profile updated) {
    final latest = ref.read(profilesProvider).getProfile(original.id)!;
    return latest.copyWith(
      url: updated.url,
      ageSecretKey: updated.ageSecretKey,
      label: latest.label == original.label ? updated.label : latest.label,
      autoUpdate: latest.autoUpdate == original.autoUpdate
          ? updated.autoUpdate
          : latest.autoUpdate,
      autoUpdateDuration:
          latest.autoUpdateDuration == original.autoUpdateDuration
          ? updated.autoUpdateDuration
          : latest.autoUpdateDuration,
      subscriptionInfo: updated.subscriptionInfo,
      lastUpdateDate: updated.lastUpdateDate,
    );
  }

  Future<Profile?> _publish(
    Profile original,
    Profile updated,
    File staged,
    File target, {
    required bool editing,
    bool Function()? current,
  }) {
    return _archives.run(() async {
      bool stale() => current?.call() == false || !_sameSource(original);
      if (stale()) return null;
      final previous = File('${staged.path}.previous');
      final replaced = await target.exists();
      var restoring = false;
      try {
        if (replaced) await target.copy(previous.path);
        if (stale()) return null;
        final latest = ref.read(profilesProvider).getProfile(original.id)!;
        final merged = editing
            ? _mergeEdit(original, updated)
            : latest.copyWith(
                label: latest.label.takeFirstValid([updated.label]),
                subscriptionInfo: updated.subscriptionInfo,
                lastUpdateDate: updated.lastUpdateDate,
              );
        staged.renameSync(target.path);
        if (current == null) _forgetDownload(original.id);
        try {
          await ref.read(profilesProvider.notifier).putAndWait(merged);
        } catch (writeError) {
          if (replaced) {
            restoring = true;
            try {
              previous.renameSync(target.path);
            } on FileSystemException catch (error) {
              throw FileSystemException(
                'Profile write failed (${writeError.runtimeType}). Previous file retained: ${error.message}',
                previous.path,
                error.osError,
              );
            }
          } else {
            await target.safeDelete();
          }
          rethrow;
        }
        return ref.read(profilesProvider).getProfile(original.id);
      } finally {
        if (!restoring) await previous.safeDelete();
      }
    });
  }

  Future<Profile?> _refresh(Profile profile, {Profile? editing}) {
    late final Future<Profile?> task;
    final original = editing ?? profile;
    bool current() => identical(_downloads[profile.id], task);
    Future<Profile?> download() async {
      Profile? committed;
      var publishing = false;
      try {
        await profile.update(
          validate: (path, key) => _core.validateRemoteProfile(
            path,
            key,
            hasScript: profile.scriptId != null,
          ),
          commit: (updated, staged, target) async {
            publishing = true;
            committed = await _publish(
              original,
              updated,
              staged,
              target,
              editing: editing != null,
              current: current,
            );
          },
        );
        return current() ? committed : null;
      } catch (_) {
        if (!publishing && editing != null && current()) {
          await _saveWithoutFile(original, profile, current);
        }
        rethrow;
      } finally {
        if (current()) _forgetDownload(profile.id);
      }
    }

    if (editing != null) _sourceEdits.add(profile.id);
    task = download();
    return _downloads[profile.id] = task;
  }

  Future<void> _saveWithoutFile(
    Profile original,
    Profile edited,
    bool Function() current,
  ) {
    return _archives.run(() async {
      final file = File(await appPath.getProfilePath(edited.id.toString()));
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.notFound &&
          !(stat.type == FileSystemEntityType.file && stat.size == 0)) {
        return;
      }
      if (!current() || !_sameSource(original)) return;
      final pending = edited.copyWith(
        lastUpdateDate: null,
        subscriptionInfo: null,
      );
      await ref
          .read(profilesProvider.notifier)
          .putAndWait(_mergeEdit(original, pending));
    });
  }

  Future<bool> updateProfile(
    Profile profile, {
    bool showLoading = false,
  }) async {
    final operation = showLoading
        ? ref.read(updatingKeysProvider.notifier).start(profile.updatingKey)
        : null;
    try {
      final previous = ref.read(profilesProvider).getProfile(profile.id);
      if (previous == null) return false;
      final editing =
          previous.url != profile.url ||
          previous.ageSecretKey != profile.ageSecretKey;
      if (!editing && _sourceEdits.contains(profile.id)) return false;
      final newProfile = await _refresh(
        editing ? profile : previous,
        editing: editing ? previous : null,
      );
      if (newProfile == null || !_sameSource(newProfile, persisted: true)) {
        return false;
      }
      if (profile.id == ref.read(currentProfileIdProvider)) {
        ref
            .read(setupActionProvider.notifier)
            .applyProfileDebounce(silence: true);
      } else {
        final label = ref
            .read(profilesProvider.notifier)
            .labeled(newProfile)
            .realLabel;
        unawaited(
          ref.read(clashProvidersActionProvider.notifier).applyIfReferenced(
            ProviderKind.proxy,
            {label},
            force: true,
          ),
        );
      }
      return true;
    } finally {
      if (operation != null) {
        ref
            .read(updatingKeysProvider.notifier)
            .stop(profile.updatingKey, operation);
      }
    }
  }

  Future<void> addProfileFormFile() async {
    final platformFile = await globalState.safeRun(picker.pickerFile);
    if (platformFile == null) return;
    final bytes = await platformFile.readBytes();
    globalState.navigatorKey.currentState?.popUntil((route) => route.isFirst);
    ref.read(currentPageLabelProvider.notifier).toProfiles();
    final profile = await globalState.loadingRun(
      tag: LoadingTag.profiles,
      () => _withAgeSecretKey(
        Profile.normal(label: platformFile.name),
        (profile) => profile.saveFile(
          bytes,
          validate: (path, key) => _core.validateProfile(path, key),
        ),
      ),
      title: currentAppLocalizations.addProfile,
    );
    if (profile != null) {
      putProfile(profile);
    }
  }

  int addCustomProfile(String label) {
    final profile = Profile.custom(label: label);
    putProfile(profile);
    return profile.id;
  }

  void touchProfile(int id) {
    final profile = ref.read(profilesProvider).getProfile(id);
    if (profile == null) return;
    ref
        .read(profilesProvider.notifier)
        .put(profile.copyWith(lastUpdateDate: DateTime.now()));
  }

  Future<CustomProfileImport> readCustomImport(
    int profileId,
    Uint8List bytes,
  ) async {
    final profiles = ref.read(profilesProvider);
    final (ruleProviders, proxies, groupNames) = await (
      database.clashProvidersDao.query().get(),
      database.customProxiesDao.query().get(),
      database.proxyGroupsDao.names(except: profileId).get(),
    ).wait;
    final CustomImportApp app = (
      profileLabels: {
        for (final profile in profiles) ...[profile.label, profile.realLabel],
      },
      profileSources: {
        for (final profile in profiles)
          if (profile.type == ProfileType.url)
            (url: profile.url, ageSecretKey: profile.ageSecretKey):
                profile.realLabel,
      },
      ruleProviderLabels: {
        for (final provider in ruleProviders) provider.label,
      },
      ruleProviderSources: {
        for (final provider in ruleProviders)
          if (provider.isRemote)
            (url: provider.url, ageSecretKey: ''): provider.label,
      },
      proxies: [for (final proxy in proxies) proxy.definition],
      groupNames: groupNames.toSet(),
    );
    try {
      return await compute(readCustomProfileImport, (bytes: bytes, app: app));
    } on CustomImportException catch (error) {
      final appLocalizations = currentAppLocalizations;
      throw MessageException(switch (error.issue) {
        CustomImportIssue.unreadable => appLocalizations.importConfigInvalid,
        CustomImportIssue.ruleType => appLocalizations.failedItem(
          error.item,
          appLocalizations.ruleTextInvalid,
        ),
        CustomImportIssue.entry => appLocalizations.failedItem(
          error.item,
          error.detail,
        ),
      });
    }
  }

  /// [config] replaces what [profileId] holds. The providers it adds are saved
  /// before the groups and rules naming them, and loaded afterwards; the
  /// future completes once they have loaded.
  Future<void> importCustomProfile(int profileId, CustomProfileImport config) {
    final profiles = ref.read(profilesProvider.notifier);
    final clashProviders = ref.read(clashProvidersProvider.notifier);
    final loads = <({String label, Future<void> Function() load})>[];
    for (final (:label, :url, :ageSecretKey, :content)
        in config.proxyProviders) {
      final profile = Profile.normal(
        label: label,
        url: url,
      ).copyWith(ageSecretKey: ageSecretKey);
      profiles.put(profile);
      loads.add((
        label: label,
        load: url.isNotEmpty
            ? () => updateProfile(profile, showLoading: true)
            : () async {
                await saveEditedProfile(profile, profile, utf8.encode(content));
              },
      ));
    }
    for (final (:label, :url, ageSecretKey: _, :content)
        in config.ruleProviders) {
      final provider = ClashProvider.create(label: label, url: url);
      clashProviders.put(provider);
      loads.add((
        label: label,
        load: url.isNotEmpty
            ? () => ref
                  .read(resourcesActionProvider.notifier)
                  .updateRuleProvider(provider)
            : () => ref
                  .read(clashProvidersActionProvider.notifier)
                  .putProvider(provider, content: utf8.encode(content)),
      ));
    }
    final customProxies = ref.read(customProxiesProvider.notifier);
    customProxies.putAll([
      for (final definition in config.proxies)
        CustomProxy.fromDefinition(definition),
    ]);
    final proxyIds = {
      for (final proxy in customProxies.value) proxy.name: proxy.id,
    };
    ref.read(proxyGroupsProvider(profileId).notifier).setAll([
      for (final group in config.proxyGroups) group.copyWith(id: snowflake.id),
    ]);
    ref.read(profileRulesProvider(profileId).notifier).setAll([
      for (final rule in config.rules) rule.copyWith(id: snowflake.id),
    ]);
    ref.read(proxyDialersProvider(profileId).notifier).setAll({
      for (final MapEntry(:key, :value) in config.dialers.entries)
        ?proxyIds[key]: value,
    });
    profiles.updateProfile(
      profileId,
      (profile) => profile.copyWith(overrides: config.overrides),
    );
    return globalState.batchRun(
      loads,
      (item) => item.load(),
      label: (item) => item.label,
      concurrency: maxConcurrentImports,
      tag: null,
    );
  }

  void _showProfiles() {
    if (globalState.navigatorKey.currentState?.canPop() ?? false) {
      globalState.navigatorKey.currentState?.popUntil((route) => route.isFirst);
    }
    ref.read(currentPageLabelProvider.notifier).value = PageLabel.profiles;
  }

  Future<void> addProfileFromLink(
    String link, {
    String? label,
    String ageSecretKey = '',
  }) async {
    _showProfiles();
    final profile = await globalState.loadingRun(
      tag: LoadingTag.profiles,
      () => link.isShareLink
          ? _fromShareLinks(Profile.normal(label: label), [link])
          : _withAgeSecretKey(
              Profile.normal(
                label: label,
                url: link,
              ).copyWith(ageSecretKey: ageSecretKey),
              _download,
            ),
      title: currentAppLocalizations.addProfile,
    );
    if (profile != null) {
      putProfile(profile);
    }
  }

  /// Ids are taken up front so the list keeps the order of [links]; the share
  /// links among them make up one profile, in the place of the first.
  Future<void> addProfilesFromLinks(List<String> links) async {
    _showProfiles();
    final shareLinks = [
      for (final link in links)
        if (link.isShareLink) link,
    ];
    await globalState.batchRun(
      [
        for (final link in links)
          if (!link.isShareLink)
            (profile: Profile.normal(url: link), shareLinks: const <String>[])
          else if (link == shareLinks.first)
            (profile: Profile.normal(), shareLinks: shareLinks),
      ],
      (item) async => putProfile(
        await (item.shareLinks.isEmpty
            ? _download(item.profile)
            : _fromShareLinks(item.profile, item.shareLinks)),
      ),
      label: (item) => item.shareLinks.firstOrNull ?? item.profile.url,
      concurrency: maxConcurrentImports,
      tag: LoadingTag.profiles,
    );
  }

  Future<Profile> _download(Profile profile) {
    return profile.update(
      validate: (path, key) => _core.validateRemoteProfile(
        path,
        key,
        hasScript: profile.scriptId != null,
      ),
    );
  }

  Future<Profile> _withAgeSecretKey(
    Profile profile,
    Future<Profile> Function(Profile profile) save,
  ) async {
    try {
      return await save(profile);
    } on AgeSecretKeyRequiredException {
      final key = (await dialogs.showAgeSecretKeyInput())?.trim();
      if (key == null || key.isEmpty) {
        rethrow;
      }
      return save(profile.copyWith(ageSecretKey: key));
    }
  }

  Future<Profile> _fromShareLinks(Profile profile, List<String> links) async {
    final appLocalizations = currentAppLocalizations;
    final decoded = await _core.decodeShareLinks(links);
    final taken = {...reservedCustomProxyNames};
    final proxies = <Map<String, dynamic>>[];
    for (final (index, definitions) in decoded.indexed) {
      if (definitions.isEmpty) {
        throw MessageException(
          links.length == 1
              ? appLocalizations.shareLinksInvalid
              : appLocalizations.shareLinkUnreadable(links[index]),
        );
      }
      for (final definition in definitions) {
        final name = freeProxyName(linkProxyName(definition), taken);
        proxies.add({...definition, 'name': name});
      }
    }
    final first = proxies.first['name'] as String;
    final label = proxies.length == 1
        ? first
        : appLocalizations.proxiesProfileLabel(first, proxies.length);
    final config = await encodeYamlTask({'proxies': proxies});
    return profile
        .copyWith(label: profile.label.takeFirstValid([label]))
        .saveFile(
          utf8.encode(config),
          validate: (path, _) => _core.validateConfig(path),
        );
  }

  Future<void> addProfileFormQrCode() async {
    final url = await globalState.safeRun(picker.pickerConfigQRCode);
    if (url == null) return;
    unawaited(addProfileFromLink(url));
  }

  Future<void> clearEffect(int profileId) async {
    final profilePath = await appPath.getProfilePath(profileId.toString());
    final profileFile = File(profilePath);
    final isExists = await profileFile.exists();
    if (isExists) {
      await profileFile.safeDelete(recursive: true);
    }
    try {
      await _core.clearEffect(profileId);
    } catch (error) {
      commonPrint.log(
        'clearEffect($profileId) failed: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
  }
}
