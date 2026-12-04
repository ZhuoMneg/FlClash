import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/models/profile.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge.dart';
import 'models/sky_snapshot.dart';
import 'pages/sky_activity_page.dart';
import 'pages/sky_overview_page.dart';
import 'pages/sky_profiles_page.dart';
import 'pages/sky_proxies_page.dart';
import 'pages/sky_settings_page.dart';
import 'pages/sky_tunnel_page.dart';
import 'sky_shell.dart';
import 'tokens/sky_theme.dart';
import 'widgets/sky_toast.dart';

@visibleForTesting
FutureOr<Object?> dispatchSkyTakeover(
  String action,
  Map<String, Object?> args,
  FutureOr<Object?> Function(String, Map<String, Object?>) dispatch,
) => dispatch('takeover', {
  'key': action == 'toggleSysProxy' ? 'sysProxy' : 'tun',
  'enabled': args['enabled'] as bool,
});

@visibleForTesting
bool setSkyProfileScript({
  required Profile profile,
  required int? scriptId,
  required int? Function() currentProfileId,
  required void Function(int, int?) update,
  required void Function() apply,
}) {
  if (profile.type == ProfileType.custom) return false;
  if (profile.scriptId == scriptId) return true;
  update(profile.id, scriptId);
  if (currentProfileId() == profile.id) apply();
  return true;
}

class SkyNativeView extends ConsumerStatefulWidget {
  const SkyNativeView({
    super.key,
    this.onOpenWebView,
    this.onOpenHome,
    this.snapshotOverride,
    this.onDispatchOverride,
    this.initialDestination = SkyDestination.overview,
  });

  final VoidCallback? onOpenWebView;
  final VoidCallback? onOpenHome;
  final Map<String, Object?> Function()? snapshotOverride;
  final FutureOr<Object?> Function(String, Map<String, Object?>)?
  onDispatchOverride;
  final SkyDestination initialDestination;

  @override
  ConsumerState<SkyNativeView> createState() => _SkyNativeViewState();
}

enum _SnapshotState { waiting, ready, stale }

class _SkyNativeViewState extends ConsumerState<SkyNativeView> {
  static const _profileActions = {
    'profileDetail',
    'profileEdit',
    'profileCopyLink',
    'profileGetUrl',
    'profileExport',
    'profileExtendDetail',
    'profileSetScript',
  };
  static const _pageFeedbackActions = {
    'profilePreview',
    'profileDetail',
    'profileEdit',
    'profileExtendDetail',
    'profileSetScript',
    'profileCopyLink',
    'profileGetUrl',
    'profileDelete',
    'ruleAdd',
    'closeConn',
    'closeAll',
  };

  final _scriptChanges = ValueNotifier<int>(0);
  late final _bridge = SkyUiBridge(ref, context);
  OutboundIpProbe? _outboundProbe;
  late SkyDestination _destination;
  SkySnapshotData _snapshot = SkySnapshotData.empty;
  late final Timer _timer;
  _SnapshotState _snapshotState = _SnapshotState.waiting;
  String? _lastSnapshotWarning;
  bool get _hasBridgeSnapshot =>
      _snapshotState == _SnapshotState.ready && widget.snapshotOverride == null;

  int _pageVisit = 0;
  final _pendingWrites = <SkyDestination, int>{};
  final _slowPolls = <SkyDestination>{};
  bool _refreshScheduled = false;
  bool _settingsLogsVisible = false;
  String _activityTab = 'live';
  bool _activityLogsVisible = false;
  bool _activityPollRequested = false;

  @override
  void initState() {
    super.initState();
    _destination = widget.initialDestination;
    _syncSnapshot(enterPage: true, rebuild: false);
    scheduleMicrotask(_pollCurrentPage);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void didUpdateWidget(SkyNativeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.snapshotOverride != widget.snapshotOverride) {
      if (oldWidget.snapshotOverride != null &&
          widget.snapshotOverride == null) {
        _snapshotState = _SnapshotState.waiting;
      }
      _syncOutboundProbe();
      _syncSnapshot(enterPage: true, rebuild: false);
    }
  }

  bool get _bridgeReady {
    try {
      return globalState.packageInfo.version.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  void _warnSnapshot(String warning) {
    if (_lastSnapshotWarning == warning) return;
    _lastSnapshotWarning = warning;
    debugPrint('Sky snapshot: $warning');
  }

  SkySnapshotData? _readSnapshot() {
    try {
      final override = widget.snapshotOverride;
      if (override == null && !_bridgeReady) return null;
      final data = override == null
          ? _bridge.snapshot(
              page: _destination.name,
              includeSettingsLogs: _settingsLogsVisible,
              activityTab: _activityTab,
              includeActivityLogs: _activityLogsVisible,
            )
          : override();
      final raw = data['actions'];
      if (raw is! List) {
        if (data.containsKey('actions')) {
          _warnSnapshot('actions expected List, got ${raw.runtimeType}');
        }
        return SkySnapshotData.fromMap(data);
      }
      for (final item in raw) {
        if (item is! String) {
          _warnSnapshot('actions element expected String, got ${item.runtimeType}');
          break;
        }
      }
      if (override != null) return SkySnapshotData.fromMap(data);
      final actions = raw.whereType<String>();
      return SkySnapshotData.fromMap({
        ...data,
        'actions': [
          ...actions,
          ..._profileActions,
          if (actions.contains('takeover')) ...['toggleSysProxy', 'toggleTun'],
        ],
      });
    } catch (error) {
      _warnSnapshot('read failed: ${error.runtimeType}');
      return null;
    }
  }

  bool get _showsBridgeActivity =>
      _destination == SkyDestination.activity && _hasBridgeSnapshot;

  void _refreshSnapshot() => _syncSnapshot();

  void _syncOutboundProbe() {
    final shouldWatch =
        _hasBridgeSnapshot &&
        (_destination == SkyDestination.overview ||
            _destination == SkyDestination.proxies) &&
        ref.read(appVisibleProvider) &&
        ref.read(isStartProvider) &&
        !ref.read(suspendProvider) &&
        !ref.read(safeModeProvider);
    if (shouldWatch && _outboundProbe == null) {
      final probe = ref.read(outboundIpProbeProvider.notifier);
      _outboundProbe = probe;
      probe.watch(skyRoutedOutbound);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(_outboundProbe, probe)) _scheduleRefresh();
      });
    } else if (!shouldWatch && _outboundProbe != null) {
      _outboundProbe!.unwatch(skyRoutedOutbound);
      _outboundProbe = null;
    }
  }

  void _syncSnapshot({bool enterPage = false, bool rebuild = true}) {
    if (!mounted) return;
    final wasReady = _hasBridgeSnapshot;
    final previous = (_snapshot.activeProfileId, _snapshot.groupName);
    final next = _readSnapshot();
    if (next == null && _snapshotState != _SnapshotState.ready) return;
    void apply() {
      if (next != null) {
        _snapshot = next;
        _snapshotState = _SnapshotState.ready;
      } else {
        _snapshotState = _SnapshotState.stale;
      }
    }

    if (rebuild) {
      setState(apply);
    } else {
      apply();
    }
    _syncOutboundProbe();
    if (!_hasBridgeSnapshot) return;
    if (enterPage || !wasReady) {
      _loadProxyFavorites();
      _loadImportedRules();
      if (_destination == SkyDestination.tunnel) {
        unawaited(_loadTunnelInterfaces());
      }
    } else if (previous != (_snapshot.activeProfileId, _snapshot.groupName)) {
      _loadProxyFavorites();
    }
  }

  Future<void> _loadTunnelInterfaces() async {
    try {
      await _bridge.dispatch('tunnelInterfaces', const {});
    } catch (_) {
      // A later visit or manual refresh can retry enumeration.
    } finally {
      if (mounted) _scheduleRefresh();
    }
  }

  void _loadProxyFavorites() {
    if (_destination == SkyDestination.proxies && _hasBridgeSnapshot) {
      unawaited(_refreshProxyFavorites());
    }
  }

  Future<void> _refreshProxyFavorites() async {
    try {
      await _bridge.dispatch('refresh', const {'page': 'proxies'});
      _refreshSnapshot();
    } catch (_) {
      // Opening a strategy group can load its favorites again.
    }
  }

  void _loadImportedRules() {
    if (_destination == SkyDestination.profiles && _hasBridgeSnapshot) {
      unawaited(_refreshImportedRules());
    }
  }

  Future<void> _refreshImportedRules() async {
    try {
      await _bridge.dispatch('refresh', const {'page': 'routing'});
    } catch (_) {
      // The subscription can be unavailable while it is being updated.
    } finally {
      _refreshSnapshot();
    }
  }

  void _scheduleRefresh() {
    if (!mounted ||
        _refreshScheduled ||
        (_hasBridgeSnapshot && !ref.read(appVisibleProvider))) {
      return;
    }
    _refreshScheduled = true;
    void refresh() {
      _refreshScheduled = false;
      if (mounted && (!_hasBridgeSnapshot || ref.read(appVisibleProvider))) {
        _refreshSnapshot();
      }
    }

    if (_destination == SkyDestination.activity ||
        _destination == SkyDestination.settings) {
      WidgetsBinding.instance.scheduleFrameCallback((_) => refresh());
    } else {
      scheduleMicrotask(refresh);
    }
  }

  void _tick() {
    if (widget.snapshotOverride == null && !ref.read(appVisibleProvider)) {
      return;
    }
    if (_needsPoll) {
      unawaited(_pollCurrentPage());
    } else if (!_hasBridgeSnapshot) {
      _refreshSnapshot();
    } else if (_destination == SkyDestination.overview && _snapshot.running) {
      setState(() {}); // Update the uptime label without reading the bridge.
    }
  }

  bool get _needsPoll =>
      _snapshotState == _SnapshotState.ready &&
      (_hasBridgeSnapshot || widget.onDispatchOverride != null) &&
      _snapshot.actions.contains('refresh') &&
      switch (_destination) {
        // Bridge DNS data arrives through dnsQueriesProvider. Preview snapshots
        // have no provider subscription and still need their periodic refresh.
        SkyDestination.activity =>
          _activityTab != 'dns' || widget.snapshotOverride != null,
        SkyDestination.tunnel || SkyDestination.settings => true,
        SkyDestination.overview =>
          _snapshot.running &&
              _snapshot.tunnel.enabled &&
              _snapshot.activeProfileId != null &&
              _snapshot.tunnel.profileId == _snapshot.activeProfileId,
        _ => false,
      };

  Future<void> _pollCurrentPage() async {
    if (!mounted || !_needsPoll) return;
    final page = _destination;
    final visit = _pageVisit;
    if (_pendingWrites.containsKey(page)) return;
    _pendingWrites[page] = visit;
    try {
      final dispatch = widget.onDispatchOverride ?? _bridge.dispatch;
      final request = Future<Object?>.sync(
        () => dispatch('refresh', {'page': page.name}),
      );
      // Release the writer fence on actual completion, NOT on timeout.
      await request
          .whenComplete(() {
            _pendingWrites.remove(page);
            _slowPolls.remove(page);
            if (mounted &&
                page == SkyDestination.activity &&
                _activityPollRequested) {
              _activityPollRequested = false;
              unawaited(_pollCurrentPage());
            }
          })
          .timeout(const Duration(seconds: 8));
    } on TimeoutException {
      if (mounted && _pendingWrites[page] == visit) {
        _slowPolls.add(page);
        debugPrint('Sky refresh timed out: ${page.name} (visit $visit)');
      }
    } catch (_) {
      // A settled failure does not prevent the next poll.
    } finally {
      if (mounted &&
          _pageVisit == visit &&
          !(page == SkyDestination.activity && _hasBridgeSnapshot)) {
        _scheduleRefresh();
      }
    }
  }

  void _open(SkyDestination destination) {
    if (destination == _destination) return;
    setState(() {
      _pageVisit++;
      _settingsLogsVisible = false;
      _activityTab = 'live';
      _activityLogsVisible = false;
      _activityPollRequested = false;
      _destination = destination;
    });
    _syncSnapshot(enterPage: true, rebuild: false);
    unawaited(_pollCurrentPage());
  }

  Future<Object?> _performAction(
    String action,
    Map<String, Object?> args,
  ) async {
    if (!mounted || _snapshotState == _SnapshotState.stale) return false;
    try {
      final override = widget.onDispatchOverride;
      if (override != null) return await override(action, args);
      if (!_hasBridgeSnapshot) return false;
      return await _dispatchNative(action, args);
    } finally {
      _refreshSnapshot();
    }
  }

  Future<Object?> _dispatch(
    BuildContext toastContext,
    String action,
    Map<String, Object?> args,
  ) async {
    final showFeedback = !_pageFeedbackActions.contains(action);
    String? message;
    Object? result;
    try {
      result = await _performAction(action, args);
      message = !showFeedback
          ? null
          : switch (result) {
              false => '操作失败',
              final String text when text.isNotEmpty => text,
              {'error': final String text} ||
              {'message': final String text} => text,
              _ => null,
            };
    } on MessageException catch (error) {
      if (showFeedback) message = error.message;
      result = {'error': error.message};
    } catch (_) {
      if (showFeedback) message = '操作失败';
      result = false;
    }
    if (toastContext.mounted && message != null && message.isNotEmpty) {
      SkyToastOverlay.show(toastContext, message);
    }
    return result;
  }

  Future<Object?> _dispatchNative(
    String action,
    Map<String, Object?> args,
  ) async {
    if (action == 'toggleSysProxy' || action == 'toggleTun') {
      return dispatchSkyTakeover(action, args, _bridge.dispatch);
    }
    if (!_profileActions.contains(action)) {
      return _bridge.dispatch(action, args);
    }
    final id = int.tryParse(args['id'] as String? ?? '');
    final profile = ref.read(profilesProvider).getProfile(id);
    if (profile == null) return false;
    switch (action) {
      case 'profileExtendDetail':
        final scripts = ref.read(scriptsProvider).value ?? const [];
        return {
          'scriptId': profile.scriptId?.toString(),
          'scripts': [
            for (final script in scripts)
              {'id': script.id.toString(), 'label': script.label},
          ],
        };
      case 'profileSetScript':
        final scriptId = args['scriptId']?.toString();
        final parsedScriptId = scriptId == null || scriptId.isEmpty
            ? null
            : int.tryParse(scriptId);
        if (scriptId != null && scriptId.isNotEmpty && parsedScriptId == null) {
          return false;
        }
        return setSkyProfileScript(
          profile: profile,
          scriptId: parsedScriptId,
          currentProfileId: () => ref.read(currentProfileIdProvider),
          update: (id, script) => ref.read(profilesProvider.notifier)
              .updateProfile(id, (state) => state.copyWith(scriptId: script)),
          apply: () => ref.read(setupActionProvider.notifier)
              .autoApplyProfile(targetProfileId: profile.id),
        );
      case 'profileDetail':
        return {
          'id': profile.id.toString(),
          'name': profile.realLabel,
          'type': profile.type.name,
          'url': profile.url,
          'autoUpdate': profile.autoUpdate,
          'autoUpdateMinutes': profile.autoUpdateDuration.inMinutes,
          'ageSecretKey': profile.ageSecretKey,
        };
      case 'profileCopyLink':
      case 'profileGetUrl':
        return profile.type.name == 'url' ? {'url': profile.url} : false;
      case 'profileExport':
        if (profile.type.name == 'custom') return false;
        final file = await profile.file;
        final saved = await FilePicker.saveFile(
          fileName: profile.exportFileName,
          bytes: await file.readAsBytes(),
        );
        return saved == null ? null : '已导出配置文件';
      case 'profileEdit':
        return _editProfile(profile, args);
    }
    return false;
  }

  Future<Object> _editProfile(
    Profile profile,
    Map<String, Object?> args,
  ) async {
    var updated = profile;
    if (args.containsKey('name')) {
      final name = args['name'];
      if (name is! String || name.trim().isEmpty) {
        return const {'error': '请输入配置名称。'};
      }
      updated = updated.copyWith(label: name.trim());
    }
    final isUrl = profile.type.name == 'url';
    if (isUrl && args.containsKey('url')) {
      final url = args['url'];
      if (url is! String || skyProfileSubscriptionUri(url.trim()) == null) {
        return const {'error': '请输入有效的 HTTP 或 HTTPS 订阅链接。'};
      }
      updated = updated.copyWith(url: url.trim());
    }
    if (isUrl && args.containsKey('autoUpdate')) {
      final enabled = args['autoUpdate'];
      if (enabled is! bool) return const {'error': '自动更新开关无效。'};
      updated = updated.copyWith(autoUpdate: enabled);
    }
    if (isUrl && updated.autoUpdate) {
      if (args.containsKey('autoUpdateMinutes')) {
        final minutes = args['autoUpdateMinutes'];
        if (minutes is! int || minutes <= 0) {
          return const {'error': '自动更新间隔必须为正整数。'};
        }
        updated = updated.copyWith(autoUpdateDuration: Duration(minutes: minutes));
      } else if (updated.autoUpdateDuration <= Duration.zero) {
        return const {'error': '自动更新间隔必须为正整数。'};
      }
    }
    if (args.containsKey('ageSecretKey')) {
      final key = args['ageSecretKey'];
      if (key != null && key is! String) return const {'error': 'Age 私钥格式无效。'};
      updated = updated.copyWith(ageSecretKey: key is String ? key.trim() : '');
    }
    final profiles = ref.read(profilesActionProvider.notifier);
    final setup = ref.read(setupActionProvider.notifier);
    final wasActive = ref.read(currentProfileIdProvider) == profile.id;
    profiles.putProfile(updated);
    if (isUrl && !profile.hasSameSource(updated)) {
      try {
        await profiles.updateProfile(updated, showLoading: true);
      } catch (_) {
        return const {'error': '已保存配置，但订阅更新失败。请检查链接或 Age 私钥。'};
      }
    } else if (wasActive) {
      setup.autoApplyProfile();
    }
    return true;
  }

  @override
  void dispose() {
    _outboundProbe?.unwatch(skyRoutedOutbound);
    _timer.cancel();
    _scriptChanges.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(safeModeProvider, (_, _) => _syncOutboundProbe());
    final appearance = ref.watch(skyAppearanceProvider);
    final theme = SkyThemeData.fromAppearance(appearance);
    if (_hasBridgeSnapshot) {
      ref.listen(appVisibleProvider, (_, visible) {
        _syncOutboundProbe();
        if (visible) _scheduleRefresh();
      });
      ref.listen(isStartProvider, (_, _) {
        _syncOutboundProbe();
        _scheduleRefresh();
      });
      ref.listen(suspendProvider, (_, _) => _syncOutboundProbe());
      ref.listen(coreStatusProvider, (_, _) {
        _scheduleRefresh();
        _loadImportedRules();
      });
    }
    if (_hasBridgeSnapshot &&
        _destination != SkyDestination.settings &&
        _destination != SkyDestination.tunnel) {
      ref.listen(
        patchClashConfigProvider.select(
          (value) => (value.mode, value.tun.enable, value.mixedPort),
        ),
        (_, _) => _scheduleRefresh(),
      );
      ref.listen(
        appSettingProvider.select((value) => value.hideIp),
        (_, _) => _scheduleRefresh(),
      );
      ref.listen(
        outboundIpProbeProvider.select(
          (value) => value.entryOf(skyRoutedOutbound),
        ),
        (_, _) => _scheduleRefresh(),
      );
    }
    if (_destination == SkyDestination.overview && _hasBridgeSnapshot) {
      ref.listen(trafficsProvider, (_, _) => _scheduleRefresh());
      ref.listen(totalTrafficProvider, (_, _) => _scheduleRefresh());
      ref.listen(groupsProvider, (_, _) => _scheduleRefresh());
      ref.listen(selectedMapProvider, (_, _) => _scheduleRefresh());
      ref.listen(
        networkSettingProvider.select(
          (value) => (value.systemProxy, value.networkTunnel),
        ),
        (_, _) => _scheduleRefresh(),
      );
    }
    if (_destination == SkyDestination.proxies && _hasBridgeSnapshot) {
      ref.listen(groupsProvider, (_, _) => _scheduleRefresh());
      ref.listen(currentGroupsStateProvider, (_, _) => _scheduleRefresh());
      ref.listen(selectedMapProvider, (_, _) => _scheduleRefresh());
      ref.listen(delayDataSourceProvider, (_, _) => _scheduleRefresh());
      ref.listen(pendingDelayTestsProvider, (_, _) => _scheduleRefresh());
      ref.listen(currentProfileProvider, (_, _) => _scheduleRefresh());
    }
    if (_showsBridgeActivity) {
      if (_activityTab == 'live') {
        ref.listen(requestsProvider, (_, _) => _scheduleRefresh());
      }
      if (_activityTab == 'history') {
        ref.listen(
          requestsProvider.select((value) => value.history),
          (_, _) => _scheduleRefresh(),
        );
      }
      if (_activityTab == 'dns') {
        ref.listen(dnsQueriesProvider, (_, _) => _scheduleRefresh());
      }
      if (_activityLogsVisible) {
        ref.listen(logsProvider, (_, _) => _scheduleRefresh());
      }
    }
    if (_destination == SkyDestination.settings && _hasBridgeSnapshot) {
      ref.listen(currentProfileProvider, (_, _) => _scheduleRefresh());
      ref.listen(patchClashConfigProvider, (_, _) => _scheduleRefresh());
      ref.listen(appSettingProvider, (_, _) => _scheduleRefresh());
      ref.listen(networkSettingProvider, (_, _) => _scheduleRefresh());
      if (_settingsLogsVisible) {
        ref.listen(logsProvider, (_, _) => _scheduleRefresh());
      }
    }
    if ((_destination == SkyDestination.tunnel ||
            _destination == SkyDestination.profiles) &&
        _hasBridgeSnapshot) {
      ref.listen(profilesProvider, (_, _) => _scheduleRefresh());
      ref.listen(currentProfileIdProvider, (_, _) => _scheduleRefresh());
      ref.listen(
        networkSettingProvider.select((value) => value.networkTunnel),
        (_, _) => _scheduleRefresh(),
      );
    }
    if (_destination == SkyDestination.profiles && _hasBridgeSnapshot) {
      final profileId = ref.watch(currentProfileIdProvider);
      ref.listen(updatingKeysProvider, (_, _) => _scheduleRefresh());
      ref.listen(scriptsProvider, (_, _) {
        _scriptChanges.value++;
        _scheduleRefresh();
      });
      ref.listen(globalRulesProvider, (_, _) => _scheduleRefresh());
      ref.listen(providersProvider, (_, _) => _scheduleRefresh());
      ref.listen(
        currentProfileProvider.select(
          (profile) => (profile?.id, profile?.lastUpdateDate),
        ),
        (_, _) => _loadImportedRules(),
      );
      ref.listen(groupsProvider, (_, _) => _scheduleRefresh());
      ref.listen(selectedMapProvider, (_, _) => _scheduleRefresh());
      if (profileId != null) {
        ref.listen(
          profileRulesProvider(profileId),
          (_, _) => _scheduleRefresh(),
        );
        ref.listen(
          profileDisabledRuleIdsProvider(profileId),
          (_, _) => _scheduleRefresh(),
        );
      }
    }
    return SkyTheme(
      data: theme,
      child: SkyToastOverlay(
        child: Overlay.wrap(
          child: Builder(
            builder: (context) => Stack(
              fit: StackFit.expand,
              children: [
                SkyShell(
                  destination: _destination,
                  onDestinationChanged: _open,
                  child: switch (_destination) {
                    SkyDestination.overview => SkyOverviewPage(
                      snapshot: _snapshot,
                      onDispatch: (action, args) =>
                          _dispatch(context, action, args).ignore(),
                      onOpenTunnel: () => _open(SkyDestination.tunnel),
                    ),
                    SkyDestination.proxies => SkyProxiesPage(
                      snapshot: _snapshot,
                      onDispatch: (action, args) =>
                          _dispatch(context, action, args).ignore(),
                    ),
                    SkyDestination.profiles => SkyProfilesPage(
                      snapshot: _snapshot,
                      scriptChanges: _scriptChanges,
                      onDispatch: (action, args) =>
                          _dispatch(context, action, args),
                    ),
                    SkyDestination.activity => SkyActivityPage(
                      snapshot: _snapshot,
                      onTabChanged: (tab) {
                        _activityTab = tab;
                        _scheduleRefresh();
                        _activityPollRequested =
                            tab != 'dns' &&
                            _pendingWrites.containsKey(SkyDestination.activity);
                        if (tab != 'dns') unawaited(_pollCurrentPage());
                      },
                      onLogVisibility: (visible) {
                        _activityLogsVisible = visible;
                        _scheduleRefresh();
                      },
                      onDispatch: (action, args) =>
                          _dispatch(context, action, args),
                    ),
                    SkyDestination.tunnel => SkyTunnelPage(
                      snapshot: _snapshot,
                      onDispatch: _performAction,
                    ),
                    SkyDestination.settings => SkySettingsPage(
                      snapshot: _snapshot,
                      onDispatch: _performAction,
                      onLogVisibility: (visible) {
                        if (!mounted) return;
                        _settingsLogsVisible = visible;
                        _scheduleRefresh();
                      },
                      onOpenWebView: widget.onOpenWebView,
                      onOpenHome: widget.onOpenHome,
                    ),
                  },
                ),
                if (_snapshotState == _SnapshotState.stale ||
                    _slowPolls.contains(_destination))
                  Align(
                    alignment: Alignment.topCenter,
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: theme.bg,
                        child: Text(
                          _snapshotState == _SnapshotState.stale
                              ? '桥接暂不可用，正在显示上次的数据'
                              : '刷新超时，正在读取已有状态',
                          style: theme.textStyle(color: theme.ink),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
