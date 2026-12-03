import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:fl_clash/common/service_probe.dart';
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
  late SkyDestination _destination;
  late SkySnapshotData _snapshot;
  late final Timer _timer;
  bool _hasBridgeSnapshot = false;
  final _pollsInFlight = <SkyDestination>{};
  bool _refreshScheduled = false;

  @override
  void initState() {
    super.initState();
    _destination = widget.initialDestination;
    _snapshot = _readSnapshot();
    _loadProxyFavorites();
    _loadImportedRules();
    scheduleMicrotask(_pollCurrentPage);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void didUpdateWidget(SkyNativeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.snapshotOverride != widget.snapshotOverride) {
      _snapshot = _readSnapshot();
    }
  }

  bool get _bridgeReady {
    try {
      return globalState.packageInfo.version.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  SkySnapshotData _readSnapshot() {
    _hasBridgeSnapshot = false;
    try {
      if (widget.snapshotOverride case final snapshot?) {
        return SkySnapshotData.fromMap(snapshot());
      }
      if (_bridgeReady) {
        final data = _bridge.snapshot();
        final actions = data['actions'] as List<String>;
        final snapshot = SkySnapshotData.fromMap({
          ...data,
          'actions': [
            ...actions,
            ..._profileActions,
            if (actions.contains('takeover')) ...[
              'toggleSysProxy',
              'toggleTun',
            ],
          ],
        });
        _hasBridgeSnapshot = true;
        return snapshot;
      }
    } catch (_) {
      return SkySnapshotData.empty;
    }
    return SkySnapshotData.empty;
  }

  bool get _showsBridgeActivity =>
      _destination == SkyDestination.activity && _hasBridgeSnapshot;

  void _refreshSnapshot() {
    if (mounted) {
      final previous = (_snapshot.activeProfileId, _snapshot.groupName);
      setState(() => _snapshot = _readSnapshot());
      if (previous != (_snapshot.activeProfileId, _snapshot.groupName)) {
        _loadProxyFavorites();
      }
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
    if (_refreshScheduled) return;
    _refreshScheduled = true;
    void refresh() {
      _refreshScheduled = false;
      _refreshSnapshot();
    }

    if (_destination == SkyDestination.activity ||
        _destination == SkyDestination.settings) {
      WidgetsBinding.instance.scheduleFrameCallback((_) => refresh());
    } else {
      scheduleMicrotask(refresh);
    }
  }

  void _tick() {
    if (_needsPoll) {
      unawaited(_pollCurrentPage());
    } else {
      _refreshSnapshot();
    }
  }

  bool get _needsPoll =>
      (_hasBridgeSnapshot || widget.onDispatchOverride != null) &&
      _snapshot.actions.contains('refresh') &&
      switch (_destination) {
        SkyDestination.activity ||
        SkyDestination.tunnel ||
        SkyDestination.settings => true,
        SkyDestination.overview =>
          _snapshot.running &&
              _snapshot.tunnel.enabled &&
              _snapshot.activeProfileId != null &&
              _snapshot.tunnel.profileId == _snapshot.activeProfileId,
        _ => false,
      };

  Future<void> _pollCurrentPage() async {
    final page = _destination;
    if (!mounted || !_needsPoll || !_pollsInFlight.add(page)) {
      return;
    }
    try {
      final dispatch = widget.onDispatchOverride ?? _bridge.dispatch;
      await dispatch('refresh', {'page': page.name});
    } catch (_) {
      // Keep the last snapshot until the next poll when the core reconnects.
    } finally {
      _pollsInFlight.remove(page);
      if (mounted && _destination == page) _scheduleRefresh();
    }
  }

  void _open(SkyDestination destination) {
    if (destination == _destination) return;
    setState(() {
      _destination = destination;
      _snapshot = _readSnapshot();
    });
    _loadProxyFavorites();
    _loadImportedRules();
    unawaited(_pollCurrentPage());
  }

  Future<Object?> _performAction(
    String action,
    Map<String, Object?> args,
  ) async {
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
      final sysProxy = action == 'toggleSysProxy';
      return _bridge.dispatch('takeover', {
        'key': sysProxy ? 'sysProxy' : 'tun',
        'enabled': sysProxy
            ? !ref.read(networkSettingProvider).systemProxy
            : !ref.read(patchClashConfigProvider).tun.enable,
      });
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
        ref.read(profilesProvider.notifier).updateProfile(profile.id, (state) {
          return state.copyWith(scriptId: parsedScriptId);
        });
        return true;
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
    final name = (args['name'] as String?)?.trim() ?? '';
    if (name.isEmpty) return const {'error': '请输入配置名称。'};
    final isUrl = profile.type.name == 'url';
    final url = isUrl ? (args['url'] as String?)?.trim() ?? '' : profile.url;
    if (isUrl && skyProfileSubscriptionUri(url) == null) {
      return const {'error': '请输入有效的 HTTP 或 HTTPS 订阅链接。'};
    }
    final autoUpdate = isUrl ? args['autoUpdate'] == true : profile.autoUpdate;
    final minutes = args['autoUpdateMinutes'];
    if (isUrl && autoUpdate && (minutes is! int || minutes <= 0)) {
      return const {'error': '自动更新间隔必须为正整数。'};
    }
    final updated = profile.copyWith(
      label: name,
      url: url,
      autoUpdate: autoUpdate,
      autoUpdateDuration: isUrl && autoUpdate && minutes is int
          ? Duration(minutes: minutes)
          : profile.autoUpdateDuration,
      ageSecretKey: (args['ageSecretKey'] as String?)?.trim() ?? '',
    );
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
    _timer.cancel();
    _scriptChanges.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appearance = ref.watch(skyAppearanceProvider);
    final theme = SkyThemeData.fromAppearance(appearance);
    if (_hasBridgeSnapshot) {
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
          (value) => value.entryOf(routedOutbound),
        ),
        (_, _) => _scheduleRefresh(),
      );
    }
    if (_destination == SkyDestination.overview && _hasBridgeSnapshot) {
      ref.listen(
        runTimeProvider.select((value) => value != null),
        (_, _) => _scheduleRefresh(),
      );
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
      ref.listen(requestsProvider, (_, _) => _scheduleRefresh());
      ref.listen(dnsQueriesProvider, (_, _) => _scheduleRefresh());
      ref.listen(logsProvider, (_, _) => _scheduleRefresh());
    }
    if (_destination == SkyDestination.settings && _hasBridgeSnapshot) {
      ref.listen(patchClashConfigProvider, (_, _) => _scheduleRefresh());
      ref.listen(appSettingProvider, (_, _) => _scheduleRefresh());
      ref.listen(networkSettingProvider, (_, _) => _scheduleRefresh());
      ref.listen(logsProvider, (_, _) => _scheduleRefresh());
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
            builder: (context) => SkyShell(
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
                  onOpenWebView: widget.onOpenWebView,
                  onOpenHome: widget.onOpenHome,
                ),
              },
            ),
          ),
        ),
      ),
    );
  }
}
