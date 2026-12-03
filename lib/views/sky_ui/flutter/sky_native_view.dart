import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/models/profile.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge.dart';
import 'models/sky_snapshot.dart';
import 'pages/sky_activity_page.dart';
import 'pages/sky_overview_page.dart';
import 'pages/sky_profiles_page.dart';
import 'pages/sky_proxies_page.dart';
import 'sky_shell.dart';
import 'tokens/sky_theme.dart';
import 'widgets/sky_button.dart';
import 'widgets/sky_card.dart';
import 'widgets/sky_chip.dart';
import 'widgets/sky_icons.dart';
import 'widgets/sky_input.dart';
import 'widgets/sky_progress.dart';
import 'widgets/sky_segmented.dart';
import 'widgets/sky_switch.dart';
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

  final _textController = TextEditingController();
  final _scriptChanges = ValueNotifier<int>(0);
  final _workbenchHeader = GlobalKey();
  late final _bridge = SkyUiBridge(ref, context);
  late SkyDestination _destination;
  late SkySnapshotData _snapshot;
  late final Timer _timer;
  bool _hasBridgeSnapshot = false;
  bool _pollingActivity = false;
  bool _pollingTunnel = false;
  bool _refreshScheduled = false;
  String _segment = 'rule';
  String _selection = 'auto';
  bool _switchValue = true;

  @override
  void initState() {
    super.initState();
    _destination = widget.initialDestination;
    _snapshot = _readSnapshot();
    _loadProxyFavorites();
    _loadImportedRules();
    if (_showsBridgeActivity) scheduleMicrotask(_pollActivity);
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
        final snapshot = SkySnapshotData.fromMap({
          ...data,
          'actions': [...data['actions'] as List<String>, ..._profileActions],
        });
        _hasBridgeSnapshot = true;
        return snapshot;
      }
    } catch (_) {
      return SkySnapshotData.empty;
    }
    return SkySnapshotData.empty;
  }

  bool get _usesSnapshot =>
      _destination == SkyDestination.overview ||
      _destination == SkyDestination.proxies ||
      _destination == SkyDestination.profiles ||
      _destination == SkyDestination.activity;

  bool get _showsBridgeActivity =>
      _destination == SkyDestination.activity && _hasBridgeSnapshot;

  void _refreshSnapshot() {
    if (mounted && _usesSnapshot) {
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

    if (_showsBridgeActivity) {
      WidgetsBinding.instance.scheduleFrameCallback((_) => refresh());
    } else {
      scheduleMicrotask(refresh);
    }
  }

  void _tick() {
    if (!_usesSnapshot) return;
    if (_showsBridgeActivity) {
      unawaited(_pollActivity());
      return;
    }
    _refreshSnapshot();
    if (_destination == SkyDestination.overview &&
        widget.snapshotOverride == null &&
        _snapshot.running &&
        _snapshot.tunnel.enabled &&
        _snapshot.activeProfileId != null &&
        _snapshot.activeProfileId == _snapshot.tunnel.profileId &&
        !_pollingTunnel) {
      unawaited(_pollTunnel());
    }
  }

  Future<void> _pollActivity() async {
    if (!mounted || !_showsBridgeActivity || _pollingActivity) return;
    _pollingActivity = true;
    try {
      await _bridge.dispatch('refresh', const {'page': 'activity'});
    } catch (_) {
      // Keep the last snapshot until the next poll when the core reconnects.
    } finally {
      _pollingActivity = false;
      if (mounted && _showsBridgeActivity) _scheduleRefresh();
    }
  }

  Future<void> _pollTunnel() async {
    _pollingTunnel = true;
    try {
      await _bridge.dispatch('tunnelStatus', const {});
      _refreshSnapshot();
    } catch (_) {
      // The next poll can recover when the core reconnects.
    } finally {
      _pollingTunnel = false;
    }
  }

  void _open(SkyDestination destination) {
    if (destination == _destination) {
      final header = _workbenchHeader.currentContext;
      final position = header == null
          ? null
          : Scrollable.maybeOf(header)?.position;
      if (position != null) {
        unawaited(
          position.animateTo(
            position.minScrollExtent,
            duration: const Duration(milliseconds: 200),
            curve: SkyThemeData.easeOut,
          ),
        );
      }
      return;
    }
    setState(() {
      _destination = destination;
      if (_usesSnapshot) _snapshot = _readSnapshot();
    });
    _loadProxyFavorites();
    _loadImportedRules();
    if (_showsBridgeActivity) unawaited(_pollActivity());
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
      final override = widget.onDispatchOverride;
      result = override != null
          ? await override(action, args)
          : _hasBridgeSnapshot
          ? await _dispatchNative(action, args)
          : false;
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
    } finally {
      _refreshSnapshot();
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
    _textController.dispose();
    _scriptChanges.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appearance = ref.watch(skyAppearanceProvider);
    final theme = SkyThemeData.fromAppearance(appearance);
    if (_usesSnapshot && _hasBridgeSnapshot) {
      ref.listen(coreStatusProvider, (_, _) {
        _scheduleRefresh();
        _loadImportedRules();
      });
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
    if (_destination == SkyDestination.profiles && _hasBridgeSnapshot) {
      final profileId = ref.watch(currentProfileIdProvider);
      ref.listen(profilesProvider, (_, _) => _scheduleRefresh());
      ref.listen(updatingKeysProvider, (_, _) => _scheduleRefresh());
      ref.listen(scriptsProvider, (_, _) {
        _scriptChanges.value++;
        _scheduleRefresh();
      });
      ref.listen(
        networkSettingProvider.select((value) => value.networkTunnel),
        (_, _) => _scheduleRefresh(),
      );
      ref.listen(globalRulesProvider, (_, _) => _scheduleRefresh());
      ref.listen(providersProvider, (_, _) => _scheduleRefresh());
      ref.listen(currentProfileIdProvider, (_, _) => _scheduleRefresh());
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
                _ => _workbench(context, theme),
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _workbench(BuildContext context, SkyThemeData theme) {
    final notifier = ref.read(skyAppearanceProvider.notifier);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1104),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              key: _workbenchHeader,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 12,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _destination.label,
                      key: const ValueKey('sky-current-destination'),
                      style: theme.textStyle(
                        size: 26,
                        weight: 750,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Sky UI 阶段 1 视觉验收工作台',
                      style: theme.textStyle(size: 13, color: theme.ink2),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SkyButton(
                      onPressed: widget.onOpenWebView,
                      child: const Text('对比 WebView2 原版'),
                    ),
                    SkyButton(
                      onPressed: widget.onOpenHome,
                      child: const Text('经典界面'),
                    ),
                    SkyButton(
                      variant: SkyButtonVariant.primary,
                      onPressed: () => SkyToastOverlay.show(context, '这是一条提示'),
                      child: const Text('触发 Toast'),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 20),
            SkyCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SkyCardHeader(title: '外观', subtitle: '实时调整主题和布局'),
                  const SizedBox(height: 14),
                  _SettingRow(
                    title: '主题模式',
                    child: SkySegmentedControl<SkyThemeMode>(
                      value: theme.mode,
                      options: const {
                        SkyThemeMode.light: '浅色',
                        SkyThemeMode.dark: '深色',
                        SkyThemeMode.black: '纯黑',
                      },
                      onChanged: notifier.setTheme,
                    ),
                  ),
                  _SettingRow(
                    title: '强调色',
                    child: Wrap(
                      spacing: 1,
                      runSpacing: 8,
                      children: [
                        for (final accent in SkyAccent.values)
                          _AccentSwatch(
                            key: ValueKey('sky-accent-${accent.name}'),
                            accent: accent,
                            selected: theme.accentChoice == accent,
                            onTap: () => notifier.setAccent(accent),
                          ),
                      ],
                    ),
                  ),
                  _SettingRow(
                    title: 'Dock 模糊',
                    child: SkySwitch(
                      label: 'Dock 模糊',
                      value: theme.dockBlur,
                      onChanged: notifier.setDockBlur,
                    ),
                  ),
                  _SettingRow(
                    title: '紧凑模式',
                    child: SkySwitch(
                      label: '紧凑模式',
                      value: theme.compact,
                      onChanged: notifier.setCompact,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SkyCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SkyCardHeader(title: '原子组件', subtitle: '交互与视觉状态'),
                  const SizedBox(height: 14),
                  _ExampleLabel('按钮', theme: theme),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SkyButton(
                        variant: SkyButtonVariant.primary,
                        onPressed: () {},
                        child: const Text('主要按钮'),
                      ),
                      SkyButton(
                        variant: SkyButtonVariant.ghost,
                        onPressed: () {},
                        child: const Text('幽灵按钮'),
                      ),
                      SkyButton(
                        variant: SkyButtonVariant.subtle,
                        onPressed: () {},
                        child: const Text('次要按钮'),
                      ),
                      SkyButton(
                        variant: SkyButtonVariant.danger,
                        onPressed: () {},
                        child: const Text('危险操作'),
                      ),
                      SkyIconButton(
                        icon: const SkyIcon(SkyIcons.x),
                        label: '关闭',
                        onPressed: () {},
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _ExampleLabel('状态标签', theme: theme),
                  const Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      SkyChip(label: '默认', tone: SkyChipTone.neutral),
                      SkyChip(
                        label: '正常',
                        tone: SkyChipTone.good,
                        showDot: true,
                      ),
                      SkyChip(
                        label: '警告',
                        tone: SkyChipTone.warn,
                        showDot: true,
                      ),
                      SkyChip(
                        label: '错误',
                        tone: SkyChipTone.bad,
                        showDot: true,
                      ),
                      SkyChip(label: '强调', tone: SkyChipTone.accent),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _ExampleLabel('选择与输入', theme: theme),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SkySegmentedControl<String>(
                        value: _segment,
                        options: const {
                          'rule': '规则',
                          'global': '全局',
                          'direct': '直连',
                        },
                        onChanged: (value) => setState(() => _segment = value),
                      ),
                      SkySwitch(
                        value: _switchValue,
                        onChanged: (value) =>
                            setState(() => _switchValue = value),
                        label: '示例开关',
                      ),
                      SizedBox(
                        width: 220,
                        child: SkyTextField(
                          controller: _textController,
                          placeholder: '输入内容',
                          label: '示例输入',
                          clearLabel: '清除',
                        ),
                      ),
                      SkySelect<String>(
                        value: _selection,
                        options: const {
                          'auto': '自动选择',
                          'manual': '手动选择',
                          'direct': '直连',
                        },
                        onChanged: (value) =>
                            setState(() => _selection = value),
                        label: '示例选择',
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _ExampleLabel('进度', theme: theme),
                  const SkyProgressBar(value: .64),
                  const SizedBox(height: 20),
                  _ExampleLabel('列表', theme: theme),
                  SkyDividerList(
                    children: [
                      _ListRow('上传', '36.8 KB/s', theme: theme),
                      _ListRow('下载', '845.2 KB/s', theme: theme),
                      _ListRow('运行时间', '02:18:42', theme: theme),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _ExampleLabel('图标', theme: theme),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final icon in SkyIcons.values)
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: theme.tint,
                            borderRadius: BorderRadius.circular(13),
                          ),
                          alignment: Alignment.center,
                          child: SkyIcon(icon, color: theme.accentInk),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SkyCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SkyCardHeader(title: '后续阶段', subtitle: '页面与业务接入预览'),
                  const SizedBox(height: 14),
                  Text(
                    '阶段 2–7 将逐步接入概览、代理、配置、分流、连接、隧道与设置。',
                    style: theme.textStyle(size: 13, color: theme.ink2),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return Padding(
      padding: theme.settingsRowPadding,
      child: Wrap(
        spacing: 24,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 112,
            child: Text(title, style: theme.textStyle(weight: 600)),
          ),
          child,
        ],
      ),
    );
  }
}

class _ExampleLabel extends StatelessWidget {
  const _ExampleLabel(this.label, {required this.theme});

  final String label;
  final SkyThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(label, style: theme.textStyle(size: 13, color: theme.ink2)),
    );
  }
}

class _ListRow extends StatelessWidget {
  const _ListRow(this.label, this.value, {required this.theme});

  final String label;
  final String value;
  final SkyThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(label, style: theme.textStyle(color: theme.ink3)),
        ),
        Text(value, style: theme.textStyle(weight: 600, tabularFigures: true)),
      ],
    );
  }
}

class _AccentSwatch extends StatefulWidget {
  const _AccentSwatch({
    super.key,
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  final SkyAccent accent;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_AccentSwatch> createState() => _AccentSwatchState();
}

class _AccentSwatchState extends State<_AccentSwatch> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final color = SkyThemeData(accent: widget.accent).accent;
    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.accent.name,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (value) => setState(() => _hovered = value),
        onShowFocusHighlight: (value) => setState(() => _focused = value),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          onTap: widget.onTap,
          child: SizedBox(
            width: 32,
            height: 32,
            child: Center(
              child: AnimatedScale(
                duration: const Duration(milliseconds: 120),
                scale: _hovered ? 1.1 : 1,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(color: theme.panel, width: 2),
                    boxShadow: widget.selected || _focused
                        ? [
                            BoxShadow(color: theme.panel, spreadRadius: 2),
                            BoxShadow(color: theme.accentInk, spreadRadius: 4),
                          ]
                        : [BoxShadow(color: theme.lineStrong, spreadRadius: 1)],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
