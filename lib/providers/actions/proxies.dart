part of '../action.dart';

class _DelayTestTarget {
  const _DelayTestTarget({
    required this.proxyName,
    required this.groupName,
    required this.testUrl,
    required this.key,
  });

  final String proxyName;
  final String groupName;
  final String testUrl;
  final String key;
}

typedef _DelayTestBatch = ({
  List<Proxy> proxies,
  String? testUrl,
  String groupName,
});

class _ProxySelectionState {
  _ProxySelectionState(this.confirmed);
  String confirmed;
  int latest = 0;
  int confirmedSequence = 0;
  int inFlight = 0;
  bool waiting = false;
  bool latestFailed = false;
  bool effectsPending = false;
}

class _DelayTestJob {
  _DelayTestJob(Iterable<String> keys, this.timeout) : held = keys.toSet();

  final Set<String> held;
  final Duration timeout;
  final Set<String> startedOnDispatch = {};
  bool cancelled = false;
}

@Riverpod(keepAlive: true)
class ProxiesAction extends _$ProxiesAction {
  CoreController get _core => ref.read(coreHandlerProvider);

  final TaskPool _delayTestPool = TaskPool(maxConcurrentDelayTests);

  final List<_DelayTestJob> _delayTestJobs = [];

  final List<Delay> _bufferedDelays = [];

  final List<String> _bufferedStarts = [];

  final List<String> _bufferedFinishes = [];

  Timer? _delayFlushTimer;

  final Map<(int?, String), _ProxySelectionState> _selections = {};

  @override
  void build() {
    ref.onDispose(() => _delayFlushTimer?.cancel());
    ref.listen(coreStatusProvider, (_, next) {
      if (next != CoreStatus.connected) {
        cancelDelayTests();
      }
    });
  }

  void cancelDelayTests() {
    for (final job in _delayTestJobs) {
      job.cancelled = true;
      job.held.clear();
    }
    _delayFlushTimer?.cancel();
    _delayFlushTimer = null;
    _bufferedDelays.clear();
    _bufferedStarts.clear();
    _bufferedFinishes.clear();
    ref.read(pendingDelayTestsProvider.notifier).clear();
  }

  void _scheduleDelayFlush() {
    _delayFlushTimer ??= Timer(renderThrottleDuration, _flushDelayResults);
  }

  void _flushDelayResults() {
    _delayFlushTimer?.cancel();
    _delayFlushTimer = null;
    if (_bufferedDelays.isNotEmpty) {
      final delays = List.of(_bufferedDelays);
      _bufferedDelays.clear();
      ref.read(delayDataSourceProvider.notifier).setDelays(delays);
    }
    if (_bufferedStarts.isNotEmpty || _bufferedFinishes.isNotEmpty) {
      final started = List.of(_bufferedStarts);
      final finished = List.of(_bufferedFinishes);
      _bufferedStarts.clear();
      _bufferedFinishes.clear();
      ref
          .read(pendingDelayTestsProvider.notifier)
          .apply(started: started, finished: finished);
    }
  }

  void updateGroupsDebounce([Duration? duration]) {
    debouncer.call(FunctionTag.updateGroups, updateGroups, duration: duration);
  }

  void changeProxyDebounce(String groupName, String proxyName) {
    final profileId = ref.read(currentProfileIdProvider);
    final key = (profileId, groupName);
    final state = _selectionState(key);
    final sequence = _beginSelection(key, state, proxyName);
    state.waiting = true;
    debouncer.call((FunctionTag.changeProxy, profileId, groupName), () async {
      if (state.latest != sequence) return;
      state.waiting = false;
      if (ref.read(currentProfileIdProvider) != profileId) {
        _rollbackSelection(key, state, sequence);
        await _finishSelection(key, state);
        return;
      }
      await _sendSelection(key, state, sequence, proxyName);
      if (ref.read(currentProfileIdProvider) == profileId &&
          state.latest == sequence) {
        updateGroupsDebounce();
      }
    });
  }

  _ProxySelectionState _selectionState((int?, String) key) {
    return _selections.putIfAbsent(key, () {
      final profile = ref.read(profilesProvider).getProfile(key.$1);
      return _ProxySelectionState(profile?.selectedMap[key.$2] ?? '');
    });
  }

  int _beginSelection(
    (int?, String) key,
    _ProxySelectionState state,
    String name,
  ) {
    state.latestFailed = false;
    final sequence = ++state.latest;
    if (key.$1 case final id?) {
      ref.read(profilesActionProvider.notifier).setSelection(id, key.$2, name);
    }
    return sequence;
  }

  void _rollbackSelection(
    (int?, String) key,
    _ProxySelectionState state,
    int sequence,
  ) {
    if (state.latest != sequence) return;
    state.latestFailed = true;
    if (key.$1 case final id?) {
      ref
          .read(profilesActionProvider.notifier)
          .setSelection(id, key.$2, state.confirmed);
    }
  }

  void _releaseSelection((int?, String) key, _ProxySelectionState state) {
    if (!state.waiting &&
        state.inFlight == 0 &&
        identical(_selections[key], state)) {
      _selections.remove(key);
    }
  }

  Future<void> updateGroups() async {
    try {
      ref.read(groupsProvider.notifier).value = await retry(
        task: () async {
          final sortType = ref.read(
            proxiesStyleSettingProvider.select((state) => state.sortType),
          );
          final delayMap = ref.read(delayDataSourceProvider);
          final testUrl = ref.read(
            patchClashConfigProvider.select((state) => state.testUrl),
          );
          final selectedMap = ref.read(
            currentProfileProvider.select((state) => state?.selectedMap ?? {}),
          );
          try {
            return await _core.getProxiesGroups(
              selectedMap: selectedMap,
              sortType: sortType,
              delayMap: delayMap,
              defaultTestUrl: testUrl,
            );
          } catch (e) {
            commonPrint.log(
              'updateGroups error: $e',
              logLevel: coreFailureLogLevel(e),
            );
            return [];
          }
        },
        retryIf: (res) => res.isEmpty,
      );
    } catch (e) {
      // The Core failure path already runs inside the retry task above; a
      // throw here only means ref.read hit a disposed container or the
      // groupsProvider write itself failed.
      commonPrint.log(
        'updateGroups failed: $e',
        logLevel: coreFailureLogLevel(e),
      );
    }
  }

  void updateCurrentGroupName(String groupName) {
    final profile = ref.read(currentProfileProvider);
    if (profile == null || profile.currentGroupName == groupName) return;
    ref
        .read(profilesProvider.notifier)
        .put(profile.copyWith(currentGroupName: groupName));
  }

  void updateCurrentUnfoldSet(Set<String> value) {
    final currentProfile = ref.read(currentProfileProvider);
    if (currentProfile == null) return;
    ref
        .read(profilesProvider.notifier)
        .put(currentProfile.copyWith(unfoldSet: value));
  }

  void setDelay(Delay delay) {
    _bufferedDelays.add(delay);
    _scheduleDelayFlush();
  }

  Future<void> changeProxy({
    required String groupName,
    required String proxyName,
  }) async {
    final key = (ref.read(currentProfileIdProvider), groupName);
    final state = _selectionState(key);
    final sequence = _beginSelection(key, state, proxyName);
    state.waiting = false;
    debouncer.cancel((FunctionTag.changeProxy, key.$1, groupName));
    await _sendSelection(key, state, sequence, proxyName);
  }

  Future<void> _sendSelection(
    (int?, String) key,
    _ProxySelectionState state,
    int sequence,
    String proxyName,
  ) async {
    final groupName = key.$2;
    state.inFlight++;
    final ChangeProxyResult result;
    try {
      result = await _core.changeProxy(
        ChangeProxyParams(groupName: groupName, proxyName: proxyName),
      );
      if (result.message.isNotEmpty) {
        throw MessageException(result.message);
      }
    } catch (error) {
      commonPrint.log(
        'changeProxy($groupName -> $proxyName) failed: $error',
        logLevel: coreFailureLogLevel(error),
      );
      _rollbackSelection(key, state, sequence);
      if (state.latest == sequence &&
          ref.read(currentProfileIdProvider) == key.$1) {
        dialogs.showBanner(
          currentAppLocalizations.changeProxyFailedTip,
          level: BannerLevel.error,
        );
      }
      state.inFlight--;
      await _finishSelection(key, state);
      return;
    }
    if (sequence > state.confirmedSequence) {
      state.confirmed = proxyName;
      state.confirmedSequence = sequence;
      if (state.latestFailed) {
        if (key.$1 case final id?) {
          ref
              .read(profilesActionProvider.notifier)
              .setSelection(id, groupName, proxyName);
        }
      }
    }
    if (result.changed) state.effectsPending = true;
    state.inFlight--;
    await _finishSelection(key, state);
  }

  Future<void> _finishSelection(
    (int?, String) key,
    _ProxySelectionState state,
  ) async {
    if (state.waiting || state.inFlight != 0) return;
    final effects =
        state.effectsPending && ref.read(currentProfileIdProvider) == key.$1;
    state.effectsPending = false;
    _releaseSelection(key, state);
    if (!effects) return;
    try {
      if (ref.read(appSettingProvider).closeConnections) {
        await _core.closeConnections();
      } else {
        await _core.resetConnections();
      }
    } catch (error) {
      commonPrint.log(
        'changeProxy(${key.$2}) connection reset failed: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
    // After the reset, which closes the probes out through the tunnel too.
    ref.read(routeTrackerProvider.notifier).markPicked();
  }

  Future<void> updateProvider(
    ExternalProvider provider, {
    bool showLoading = false,
  }) async {
    final operation = showLoading
        ? ref
              .read(updatingKeysProvider.notifier)
              .start(provider.updatingKey, scope: UpdatingScope.core)
        : null;
    try {
      final clashProvidersAction = ref.read(
        clashProvidersActionProvider.notifier,
      );
      final ruleSet = await clashProvidersAction.remoteProviderOf(provider);
      if (ruleSet != null && !await clashProvidersAction.syncRemote(ruleSet)) {
        return;
      }
      await _core.updateExternalProvider(provider.name, type: provider.type);
      ref
          .read(providersProvider.notifier)
          .setProvider(
            await _core.getExternalProvider(provider.name, type: provider.type),
          );
    } finally {
      if (operation != null) {
        ref
            .read(updatingKeysProvider.notifier)
            .stop(provider.updatingKey, operation);
      }
    }
  }

  Future<void> sideLoadExternalProvider(
    ExternalProvider provider,
    String data, {
    bool showLoading = false,
  }) async {
    final operation = showLoading
        ? ref
              .read(updatingKeysProvider.notifier)
              .start(provider.updatingKey, scope: UpdatingScope.core)
        : null;
    try {
      await _core.sideLoadExternalProvider(
        providerName: provider.name,
        type: provider.type,
        data: data,
      );
      ref
          .read(providersProvider.notifier)
          .setProvider(
            await _core.getExternalProvider(provider.name, type: provider.type),
          );
    } finally {
      if (operation != null) {
        ref
            .read(updatingKeysProvider.notifier)
            .stop(provider.updatingKey, operation);
      }
    }
  }

  Future<void> addToLocalProxies(String proxyName) async {
    final appLocalizations = currentAppLocalizations;
    final definition = await _core.getProxyDefinition(proxyName);
    if (definition == null) {
      throw MessageException(
        appLocalizations.customIssueMissingProxies(proxyName),
      );
    }
    final (proxies, groupNames) = await (
      database.customProxiesDao.query().get(),
      database.proxyGroupsDao.names().get(),
    ).wait;
    final (:name, :added) = importProxy(
      definition,
      existing: [for (final proxy in proxies) proxy.definition],
      groupNames: groupNames.toSet(),
    );
    if (added == null) {
      dialogs.showBanner(appLocalizations.alreadyInLocalProxies(name));
      return;
    }
    final order = indexing.generateKeyBetween(
      proxies.map((proxy) => proxy.order).nonNulls.lastOrNull,
      null,
    );
    await database.customProxies.put(
      CustomProxy.fromDefinition(added).copyWith(order: order).toCompanion(),
    );
    dialogs.showBanner(appLocalizations.addedToLocalProxies(name));
  }

  Future<void> proxyDelayTest(
    Proxy proxy, [
    String? testUrl,
    String groupName = '',
  ]) {
    return _runDelayTests([
      (proxies: [proxy], testUrl: testUrl, groupName: groupName),
    ]);
  }

  Future<void> delayTest(
    List<Proxy> proxies, [
    String? testUrl,
    String groupName = '',
  ]) async {
    await _runDelayTests([
      (proxies: proxies, testUrl: testUrl, groupName: groupName),
    ]);
    ref.read(sortNumProvider.notifier).add();
  }

  Future<void> delayTestGroups(List<Group> groups) async {
    await _runDelayTests([
      for (final group in groups)
        (proxies: group.all, testUrl: group.testUrl, groupName: group.name),
    ]);
    ref.read(sortNumProvider.notifier).add();
  }

  Future<void> delayTestPageGroup(
    String groupName, {
    bool matchSearch = true,
  }) async {
    final group = ref.read(groupsProvider).getGroup(groupName);
    if (group == null) {
      return;
    }
    final testing = ref.read(delayTestingGroupsProvider.notifier);
    if (!testing.start(groupName)) {
      return;
    }
    try {
      final query = SearchQuery(
        matchSearch ? ref.read(queryProvider(QueryTag.proxies)) : '',
      );
      await delayTest(
        group.all.whereMatches(query, (proxy) => proxy.searchFields).toList(),
        group.testUrl,
        group.name,
      );
    } finally {
      testing.stop(groupName);
    }
  }

  List<_DelayTestTarget> _resolveDelayTestTargets(
    List<_DelayTestBatch> batches,
  ) {
    final groups = ref.read(groupsProvider);
    final selectedMap = ref.read(
      currentProfileProvider.select((state) => state?.selectedMap ?? {}),
    );
    final seen = <String>{};
    final targets = <_DelayTestTarget>[];
    for (final batch in batches) {
      final fallbackTestUrl = ref.read(realTestUrlProvider(batch.testUrl));
      for (final proxy in batch.proxies) {
        final state = computeRealSelectedProxyState(
          proxy.name,
          groupName: batch.groupName,
          groups: groups,
          selectedMap: selectedMap,
        );
        if (state.proxyName.isEmpty) {
          continue;
        }
        final currentTestUrl = state.testUrl.takeFirstValid([fallbackTestUrl]);
        final groupName = selectedProxyGroup(
          proxy.name,
          batch.groupName,
          groups,
          selectedMap,
        );
        final key = delayTestKey(currentTestUrl, state.proxyName, groupName);
        if (!seen.add(key)) {
          continue;
        }
        targets.add(
          _DelayTestTarget(
            proxyName: state.proxyName,
            groupName: groupName,
            testUrl: currentTestUrl,
            key: key,
          ),
        );
      }
    }
    return targets;
  }

  Future<void> _runDelayTests(List<_DelayTestBatch> batches) async {
    final targets = _resolveDelayTestTargets(batches);
    if (targets.isEmpty) {
      return;
    }
    final pending = ref.read(pendingDelayTestsProvider.notifier);
    final job = _DelayTestJob(
      targets.map((target) => target.key),
      Duration(milliseconds: ref.read(appSettingProvider).delayTestTimeout),
    );
    _delayTestJobs.add(job);
    // TaskPool.run starts a task synchronously while it has an idle slot.
    job.startedOnDispatch.addAll(
      targets.take(_delayTestPool.idleSlots).map((target) => target.key),
    );
    pending.apply(acquired: job.held, started: job.startedOnDispatch);
    try {
      await Future.wait(
        targets.map(
          (target) => _delayTestPool.run(() => _runDelayTest(job, target)),
        ),
      );
    } finally {
      _delayTestJobs.remove(job);
      _flushDelayResults();
      final abandoned = job.held.toList();
      job.held.clear();
      pending.apply(
        finished: abandoned.where(job.startedOnDispatch.contains),
        released: abandoned.where(
          (key) => !job.startedOnDispatch.contains(key),
        ),
      );
    }
  }

  Future<void> _runDelayTest(_DelayTestJob job, _DelayTestTarget target) async {
    if (job.cancelled) {
      return;
    }
    if (!job.startedOnDispatch.contains(target.key)) {
      _bufferedStarts.add(target.key);
      _scheduleDelayFlush();
    }
    try {
      final delay = await _core.testDelay(
        TestDelayParams(
          proxyName: target.proxyName,
          groupName: target.groupName,
          testUrl: target.testUrl,
          timeout: job.timeout.inMilliseconds,
        ),
      );
      if (!job.cancelled) {
        setDelay(delay.copyWith(groupName: target.groupName));
      }
    } catch (error) {
      if (error is CoreMethodException && error.isCoreUnavailable) {
        job.cancelled = true;
      }
      commonPrint.log(
        'Delay test failed for ${target.proxyName}: $error',
        logLevel: coreFailureLogLevel(error),
      );
    } finally {
      if (job.held.remove(target.key)) {
        _bufferedFinishes.add(target.key);
        _scheduleDelayFlush();
      }
    }
  }
}
