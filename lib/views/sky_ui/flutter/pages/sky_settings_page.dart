import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/sky_snapshot.dart';
import '../tokens/sky_theme.dart';
import '../widgets/sky_button.dart';
import '../widgets/sky_card.dart';
import '../widgets/sky_chip.dart';
import '../widgets/sky_input.dart';
import '../widgets/sky_segmented.dart';
import '../widgets/sky_switch.dart';
import '../widgets/sky_toast.dart';
import 'sky_activity_page.dart';
import 'sky_tunnel_page.dart' show SkyFormTextField;

class SkySettingsPage extends ConsumerStatefulWidget {
  const SkySettingsPage({
    super.key,
    required this.snapshot,
    required this.onDispatch,
    this.onLogVisibility,
    this.onOpenWebView,
    this.onOpenHome,
  });

  final SkySnapshotData snapshot;
  final FutureOr<Object?> Function(String, Map<String, Object?>) onDispatch;
  final ValueChanged<bool>? onLogVisibility;
  final VoidCallback? onOpenWebView;
  final VoidCallback? onOpenHome;

  @override
  ConsumerState<SkySettingsPage> createState() => _SkySettingsPageState();
}

class _SkySettingsPageState extends ConsumerState<SkySettingsPage> {
  late final TextEditingController _port;
  final _portFocus = FocusNode();
  late final ValueNotifier<SkySnapshotData> _snapshotNotifier;
  final _pending = <String>{};
  String? _portError;
  final _confirmations = <String, ({bool Function(SkySnapshotData) matches, Completer<void> done})>{};
  bool get _portEnabled => _can('settings') && !_pending.contains('settings');

  @override
  void initState() {
    super.initState();
    _port = TextEditingController(text: '${widget.snapshot.mixedPort}');
    _snapshotNotifier = ValueNotifier(widget.snapshot);
  }

  @override
  void didUpdateWidget(covariant SkySettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _snapshotNotifier.value = widget.snapshot;
    });
    final previous = oldWidget.snapshot.mixedPort;
    final effective = widget.snapshot.mixedPort;
    if (previous != effective) {
      if (_port.text == '$previous' || int.tryParse(_port.text.trim(), radix: 10) == effective) {
        if (_port.text != '$effective') _port.text = '$effective';
        _portError = null;
      } else {
        _portError = '生效端口已变为 $effective，已保留输入。点击“应用”可提交当前输入。';
      }
    }
    if (!identical(oldWidget.snapshot, widget.snapshot)) {
      for (final confirmation in _confirmations.values) {
        if (!confirmation.done.isCompleted && confirmation.matches(widget.snapshot)) {
          confirmation.done.complete();
        }
      }
    }
  }

  @override
  void dispose() {
    for (final confirmation in _confirmations.values) {
      if (!confirmation.done.isCompleted) confirmation.done.complete();
    }
    _confirmations.clear();
    _portFocus.dispose();
    _port.dispose();
    _snapshotNotifier.dispose();
    super.dispose();
  }

  bool _can(String action) => widget.snapshot.actions.contains(action);

  Future<void> _action(
    String action, [
    Map<String, Object?> args = const {},
    bool Function(SkySnapshotData)? matches,
  ]) async {
    if (!_can(action) || _pending.contains(action)) return;
    if (matches != null && matches(widget.snapshot)) return;
    final done = matches == null ? null : Completer<void>();
    if (matches != null && done != null) {
      _confirmations[action] = (matches: matches, done: done);
    }
    setState(() => _pending.add(action));
    try {
      final result = await widget.onDispatch(action, args);
      if (!mounted) return;
      final message = switch (result) {
        {'error': final Object error} => error.toString(),
        final String text when text.isNotEmpty => text,
        false => '操作失败',
        _ => switch (action) {
          'flushDns' => 'DNS 缓存已清空',
          'runGc' => '已触发内存回收',
          'updateGeo' => '已开始更新 Geo 数据库',
          _ => '',
        },
      };
      if (message.isNotEmpty) SkyToastOverlay.show(context, message);
      final failed = result == false || (result is Map && result['error'] != null);
      if (!failed && done != null && !done.isCompleted) {
        try {
          await done.future.timeout(const Duration(seconds: 10));
        } on TimeoutException {
          if (!mounted) return;
          SkyToastOverlay.show(context, '未确认目标状态，正在等待最新快照重新同步');
          _confirmations[action] = (matches: (_) => true, done: done);
          await done.future;
        }
      }
    } catch (error) {
      if (mounted) {
        final message = switch (error) {
          FormatException(:final message) => message,
          StateError(:final message) => message,
          _ => error.toString(),
        };
        SkyToastOverlay.show(context, message.isEmpty ? '操作失败' : message);
      }
    } finally {
      _confirmations.remove(action);
      if (mounted) setState(() => _pending.remove(action));
    }
  }

  void _submitPort() {
    if (!_can('settings') || _pending.contains('settings')) return;
    final port = int.tryParse(_port.text.trim(), radix: 10);
    if (port == null || port < 1 || port > 65535) {
      setState(() => _portError = '请输入 1–65535 之间的整数');
      return;
    }
    setState(() => _portError = null);
    unawaited(_action('settings', {'key': 'mixedPort', 'value': port}, (s) => s.mixedPort == port));
  }

  void _setting(String key, Object value) {
    unawaited(_action('settings', {'key': key, 'value': value}));
  }

  Widget _switch(
    String label,
    bool value,
    String action,
    ValueChanged<bool> change, {
    bool disabled = false,
  }) => SkySwitch(
    label: label,
    value: value,
    onChanged: !_can(action) || _pending.contains(action) || disabled
        ? null
        : change,
  );

  Widget _button(String label, String action) => SkyButton(
    key: ValueKey('sky-settings-$action'),
    onPressed: _can(action) && !_pending.contains(action)
        ? () => unawaited(_action(action))
        : null,
    child: Text(label),
  );

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final appearance = SkyThemeData.fromAppearance(
      ref.watch(skyAppearanceProvider),
    );
    final notifier = ref.read(skyAppearanceProvider.notifier);
    final snapshot = widget.snapshot;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 940),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            _section('外观与主题', [
              _row(
                '主题模式',
                SkySegmentedControl<SkyThemeMode>(
                  value: appearance.mode,
                  options: const {
                    SkyThemeMode.light: '浅色',
                    SkyThemeMode.dark: '深色',
                    SkyThemeMode.black: '纯黑',
                  },
                  onChanged: notifier.setTheme,
                ),
              ),
              _row(
                '强调色',
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final accent in SkyAccent.values)
                      _AccentSwatch(
                        key: ValueKey('sky-accent-${accent.name}'),
                        accent: accent,
                        selected: appearance.accentChoice == accent,
                        onTap: () => unawaited(notifier.setAccent(accent)),
                      ),
                  ],
                ),
              ),
              _row(
                'Dock 模糊',
                SkySwitch(
                  label: 'Dock 模糊',
                  value: appearance.dockBlur,
                  onChanged: notifier.setDockBlur,
                ),
              ),
              _row(
                '紧凑模式',
                SkySwitch(
                  label: '紧凑模式',
                  value: appearance.compact,
                  onChanged: notifier.setCompact,
                ),
              ),
            ]),
            _section('网络与 DNS 覆写', [
              _row(
                '系统代理',
                _switch(
                  '系统代理',
                  snapshot.sysProxy,
                  'toggleSysProxy',
                  (enabled) => unawaited(_action('toggleSysProxy', {'enabled': enabled}, (s) => s.sysProxy == enabled)),
                ),
                subtitle: '与首页联动控制 127.0.0.1:${snapshot.mixedPort}',
              ),
              _row(
                '虚拟网卡',
                _switch(
                  '虚拟网卡',
                  snapshot.tun,
                  'toggleTun',
                  (enabled) => unawaited(_action('toggleTun', {'enabled': enabled}, (s) => s.tun == enabled)),
                ),
                subtitle: 'FlClashWintun 全栈三层接管',
              ),
              _row(
                '混合端口',
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 104,
                          child: Focus(
                            canRequestFocus: false,
                            onKeyEvent: (_, event) {
                              if (event is KeyDownEvent &&
                                  event.logicalKey ==
                                      LogicalKeyboardKey.enter) {
                                _submitPort();
                                return KeyEventResult.handled;
                              }
                              return KeyEventResult.ignored;
                            },
                            child: ExcludeFocus(
                              excluding: !_portEnabled,
                              child: IgnorePointer(
                                ignoring: !_portEnabled,
                                child: SkyFormTextField(
                                  key: const ValueKey('sky-settings-port'),
                                  controller: _port,
                                  focusNode: _portFocus,
                                  enabled: _portEnabled,
                                  onSubmit: _portEnabled
                                      ? _submitPort
                                      : null,
                                  label: '混合端口',
                                ),
                              ),
                            ),
                          ),
                        ),
                        SkyButton(
                          onPressed:
                              _can('settings') && !_pending.contains('settings')
                              ? _submitPort
                              : null,
                          child: const Text('应用'),
                        ),
                      ],
                    ),
                    if (_portError case final error?)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          error,
                          style: theme.textStyle(size: 12, color: theme.bad),
                        ),
                      ),
                  ],
                ),
              ),
              _row(
                'IPv6',
                _switch(
                  'IPv6',
                  snapshot.ipv6,
                  'settings',
                  (value) => _setting('ipv6', value),
                  disabled: snapshot.ipv6ForcedByTunnel,
                ),
                subtitle: snapshot.ipv6ForcedByTunnel
                    ? '当前 WireGuard 隧道配置启用了 IPv6'
                    : '启用 IPv6 解析与出站支持',
              ),
              _row(
                'DNS 模式',
                SkySelect<String>(
                  label: 'DNS 模式',
                  value: snapshot.dnsMode,
                  options: {
                    'inherit': '继承配置',
                    'normal': 'normal',
                    'fake-ip': 'fake-ip',
                    'redir-host': 'redir-host',
                    if (snapshot.dnsMode == 'hosts') 'hosts': 'hosts',
                  },
                  onChanged: _can('settings') && !_pending.contains('settings')
                      ? (value) => _setting('dnsMode', value)
                      : null,
                ),
              ),
              _row(
                '隐藏出口 IP',
                _switch(
                  '隐藏出口 IP',
                  snapshot.hideIp,
                  'settings',
                  (value) => _setting('hideIp', value),
                ),
              ),
              _row(
                '内核日志记录',
                _switch(
                  '内核日志记录',
                  snapshot.openLogs,
                  'settings',
                  (value) => _setting('openLogs', value),
                ),
              ),
            ]),
            _section('工具与诊断', [
              _row('清空 DNS 缓存', _button('立即清空', 'flushDns')),
              _row(
                '核心内存 GC',
                _button('释放内存', 'runGc'),
                subtitle: snapshot.memMb == null
                    ? '触发核心垃圾回收以释放闲置内存'
                    : '当前内存占用 ${snapshot.memMb!.toStringAsFixed(1)} MB',
              ),
              _row('Geo 数据库更新', _button('检查更新', 'updateGeo')),
              _row(
                '实时内核日志',
                SkyButton(
                  onPressed: () async {
                    widget.onLogVisibility?.call(true);
                    try {
                      await showSkyLogsDrawer(context, _snapshotNotifier);
                    } finally {
                      if (mounted) widget.onLogVisibility?.call(false);
                    }
                  },
                  child: const Text('查看日志'),
                ),
              ),
            ]),
            _section('备份与关于', [
              _row('本地备份与恢复', _button('打开备份管理', 'openBackup')),
              _row(
                '关于 FlClash',
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _button('关于', 'openAbout'),
                    _button('检查更新', 'checkUpdate'),
                  ],
                ),
                subtitle: snapshot.version.isEmpty
                    ? 'FlClash'
                    : snapshot.version,
                extra: Wrap(
                  spacing: 6,
                  children: [
                    if (snapshot.coreStatus.isNotEmpty)
                      SkyChip(label: snapshot.coreStatus),
                    if (snapshot.safeMode) const SkyChip(label: '安全模式'),
                  ],
                ),
              ),
            ]),
            if (widget.onOpenWebView != null || widget.onOpenHome != null)
              _section('界面切换', [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (widget.onOpenWebView != null)
                      SkyButton(
                        onPressed: widget.onOpenWebView,
                        child: const Text('对比 WebView2 原版'),
                      ),
                    if (widget.onOpenHome != null)
                      SkyButton(
                        onPressed: widget.onOpenHome,
                        child: const Text('经典界面'),
                      ),
                  ],
                ),
              ]),
          ],
        ),
      ),
    );
  }

  Widget _section(String title, List<Widget> children) {
    final theme = SkyTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(title, style: theme.textStyle(size: 15, weight: 650)),
        SkyCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, row) in children.indexed) ...[
                if (index > 0)
                  SizedBox(height: 1, child: ColoredBox(color: theme.lineSoft)),
                Padding(padding: theme.settingsRowPadding, child: row),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(String title, Widget control, {String? subtitle, Widget? extra}) {
    final theme = SkyTheme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final description = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 3,
          children: [
            Text(title, style: theme.textStyle(size: 13, weight: 600)),
            if (subtitle != null)
              Text(
                subtitle,
                style: theme.textStyle(size: 12, color: theme.ink3),
              ),
            ?extra,
          ],
        );
        if (constraints.maxWidth < 400) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [description, control],
          );
        }
        return Row(
          children: [
            Expanded(child: description),
            const SizedBox(width: 16),
            Flexible(
              child: Align(alignment: Alignment.centerRight, child: control),
            ),
          ],
        );
      },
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
