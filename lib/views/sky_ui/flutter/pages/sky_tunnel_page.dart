import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../models/sky_snapshot.dart';
import '../tokens/sky_theme.dart';
import '../widgets/sky_button.dart';
import '../widgets/sky_card.dart';
import '../widgets/sky_chip.dart';
import '../widgets/sky_icons.dart';
import '../widgets/sky_input.dart';
import '../widgets/sky_overlay.dart';
import '../widgets/sky_switch.dart';
import '../widgets/sky_toast.dart';

typedef SkyTunnelDispatch =
    FutureOr<Object?> Function(String action, Map<String, Object?> args);

class SkyTunnelPage extends StatefulWidget {
  const SkyTunnelPage({
    super.key,
    required this.snapshot,
    required this.onDispatch,
  });

  final SkySnapshotData snapshot;
  final SkyTunnelDispatch onDispatch;

  @override
  State<SkyTunnelPage> createState() => _SkyTunnelPageState();
}

class _SkyTunnelPageState extends State<SkyTunnelPage> {
  String? _busyAction;
  bool get _refreshing => _busyAction == 'tunnelRefresh';
  ValueNotifier<bool>? _importCapability;
  Completer<void>? _confirmation;
  bool Function()? _atTarget;

  @override
  void didUpdateWidget(covariant SkyTunnelPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final confirmation = _confirmation;
    if (confirmation != null && !confirmation.isCompleted && _atTarget!()) {
      confirmation.complete();
    }
    if (_importCapability != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _importCapability?.value = _can('tunnelImport');
      });
    }
  }

  @override
  void dispose() {
    final confirmation = _confirmation;
    if (confirmation != null && !confirmation.isCompleted) confirmation.complete();
    super.dispose();
  }

  bool _can(String action) => _busyAction == null && widget.snapshot.actions.contains(action);

  bool _bound(SkySnapshotData data) => data.tunnel.configured &&
      data.tunnel.profileId != null && data.tunnel.profileId == data.activeProfileId;

  Future<Object?> _dispatchExclusive(
    SkySnapshotData source, String action, Map<String, Object?> args,
  ) async {
    if (!mounted || !_can(action)) return const {'error': '当前无法执行隧道操作'};
    final data = widget.snapshot;
    final tunnel = data.tunnel;
    if (source.activeProfileId != data.activeProfileId ||
        source.tunnel.profileId != tunnel.profileId) {
      return const {'error': '绑定配置已变化，请按当前状态重试'};
    }
    final id = args['id'];
    final name = args['name'];
    final enabled = args['enabled'];
    final allowed = switch (action) {
      'tunnelBind' => tunnel.configured &&
          (id == null || data.profiles.any((profile) => profile.id == id)),
      'tunnelNic' => name is String && (name.isEmpty || tunnel.interfaces.contains(name)),
      'tunnelDependency' || 'tunnelToggle' => _bound(data) && enabled is bool,
      'tunnelRefresh' => data.running && _bound(data) && tunnel.enabled,
      'tunnelImport' => true,
      _ => false,
    };
    if (!allowed) return const {'error': '隧道状态已变化，请重试'};
    final bool Function()? matches = switch (action) {
      'tunnelBind' => () => widget.snapshot.tunnel.profileId == id,
      'tunnelNic' => () => (widget.snapshot.tunnel.nic ?? '') == name,
      'tunnelToggle' => () => _bound(widget.snapshot) &&
          widget.snapshot.tunnel.profileId == tunnel.profileId && widget.snapshot.tunnel.enabled == enabled,
      'tunnelDependency' => () => _bound(widget.snapshot) &&
          widget.snapshot.tunnel.profileId == tunnel.profileId && widget.snapshot.tunnel.routes == enabled,
      _ => null,
    };
    if (matches != null && matches()) return null;
    final confirmation = matches == null ? null : Completer<void>();
    _confirmation = confirmation;
    _atTarget = matches;
    setState(() => _busyAction = action);
    _importCapability?.value = false;
    try {
      final result = await widget.onDispatch(action, args);
      if (result == false || (result is Map && result['error'] != null)) return result;
      if (mounted && confirmation != null && !confirmation.isCompleted) {
        try {
          await confirmation.future.timeout(const Duration(seconds: 10));
        } on TimeoutException {
          return const {'error': '未收到目标状态，请核对隧道配置后重试'};
        }
      }
      return result;
    } finally {
      _confirmation = null;
      _atTarget = null;
      if (mounted) {
        setState(() => _busyAction = null);
        _importCapability?.value = _can('tunnelImport');
      }
    }
  }

  Future<void> _action(
    SkySnapshotData source,
    String action,
    Map<String, Object?> args, {
    String? success,
  }) async {
    try {
      final result = await _dispatchExclusive(source, action, args);
      if (!mounted) return;
      if (result == false) {
        SkyToastOverlay.show(context, '操作失败，请重试');
      } else if (result is Map && result['error'] != null) {
        SkyToastOverlay.show(context, result['error'].toString());
      } else if (success != null) {
        SkyToastOverlay.show(
          context,
          result is String && result.isNotEmpty ? result : success,
        );
      }
    } catch (error) {
      if (mounted) SkyToastOverlay.show(context, _errorMessage(error));
    }
  }

  Future<void> _import() async {
    if (_importCapability != null || !_can('tunnelImport')) return;
    final source = widget.snapshot;
    final capability = ValueNotifier<bool>(_can('tunnelImport'));
    _importCapability = capability;
    try {
      final saved = await showSkyModal<bool>(
        context: context,
        title: '导入 JSON 配置',
        subtitle: '粘贴 WireGuard 私有 JSON 配置',
        bodyBuilder: (_, close) => _TunnelImportForm(
          onDispatch: (action, args) => _dispatchExclusive(source, action, args),
          close: close,
          capability: capability,
        ),
      );
      if (mounted && saved == true) SkyToastOverlay.show(context, '已导入隧道配置');
    } finally {
      _importCapability = null;
      capability.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final tunnel = snapshot.tunnel;
    final theme = SkyTheme.of(context);
    final ready = _bound(snapshot);
    final activeDirectoryIndex =
        snapshot.running &&
            ready &&
            tunnel.enabled &&
            tunnel.directoryIndex != null &&
            tunnel.directoryIndex! >= 0 &&
            tunnel.directoryIndex! < tunnel.directories.length
        ? tunnel.directoryIndex
        : null;
    final error = tunnel.errorCode?.trim() ?? '';
    final canDiscover = snapshot.running && ready && tunnel.enabled;
    final hasPeer = canDiscover && tunnel.running && error.isEmpty &&
        (tunnel.peer?.trim().isNotEmpty ?? false);
    final hasReply = hasPeer && (tunnel.lastReply ?? 0) > 0;
    final connected = hasReply && isRecentTunnelReply(tunnel.lastReply);
    final nicReady = hasReply;
    final blocked = ready && !tunnel.enabled && tunnel.routes;
    final (status, tone) = error.isNotEmpty
        ? ('网卡错误 · $error', SkyChipTone.bad)
        : !tunnel.configured
        ? ('未配置隧道', SkyChipTone.neutral)
        : !ready
        ? ('未绑定配置', SkyChipTone.neutral)
        : blocked
        ? ('已阻断', SkyChipTone.bad)
        : !canDiscover
        ? ('待启用', SkyChipTone.neutral)
        : !tunnel.running
        ? ('网卡未运行', SkyChipTone.warn)
        : connected
        ? ('已连接', SkyChipTone.good)
        : hasPeer
        ? ('等待回包', SkyChipTone.neutral)
        : ('发现中', SkyChipTone.neutral);
    final stages = [ready, activeDirectoryIndex != null, hasPeer, hasReply];
    final nextStage = stages.indexOf(false);
    final profiles = {
      '': '未绑定',
      for (final profile in snapshot.profiles) profile.id: profile.name,
    };
    final selectedProfile = profiles.containsKey(tunnel.profileId)
        ? tunnel.profileId!
        : '';
    final nic = tunnel.nic ?? '';
    final interfaces = {
      '': '自动选择',
      for (final name in tunnel.interfaces)
        if (name.isNotEmpty) name: name,
      if (nic.isNotEmpty) nic: nic,
    };
    final active = activeProfile(snapshot);
    final directories = tunnel.directories.indexed
        .where((entry) => entry.$2?.isNotEmpty ?? false)
        .toList();
    final nicTraffic =
        '↓\u00a0${_nbsp(fmtBytes(tunnel.received))} · ↑\u00a0${_nbsp(fmtBytes(tunnel.sent))}';
    final facts = [
      _Fact(label: '本机 WG 地址', value: tunnel.localIp ?? '未配置'),
      _Fact(label: '已发现对端', value: tunnel.peer ?? '未发现'),
      _Fact(
        label: '最近回包',
        value: tunnel.lastReply != null && tunnel.lastReply! > 0
            ? _replyTime(tunnel.lastReply!)
            : '暂无',
      ),
      _Fact(
        label: '网卡状态',
        value: nicReady ? nicTraffic : status,
        tabularFigures: nicReady,
        detail: !nicReady && (tunnel.received > 0 || tunnel.sent > 0)
            ? nicTraffic
            : null,
      ),
    ];
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1104),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final sideBySide = width > 860;
            final padding = EdgeInsets.symmetric(
              horizontal: theme.compact ? 14 : 18,
              vertical: theme.compact ? 10 : 12,
            );
            final identity = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  alignment: Alignment.center,
                  decoration: ShapeDecoration(
                    color: theme.tint,
                    shape: RoundedSuperellipseBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(color: theme.line),
                    ),
                  ),
                  child: SkyIcon(
                    tunnel.peer != null
                        ? SkyIcons.tunnelFilled
                        : SkyIcons.tunnel,
                    size: 20,
                    color: theme.accentInk,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, inner) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'WireGuard 隧道',
                              style: theme.textStyle(size: 16, weight: 700),
                            ),
                            SkyChip(
                              label: status,
                              tone: tone,
                              showDot: true,
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '绑定配置',
                              style: theme.textStyle(
                                size: 12,
                                color: theme.ink3,
                              ),
                            ),
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: math.min(208, inner.maxWidth),
                              ),
                              child: SkySelect<String>(
                                key: const ValueKey('sky-tunnel-profile'),
                                label: '绑定配置',
                                value: selectedProfile,
                                options: profiles,
                                onChanged:
                                    tunnel.configured && _can('tunnelBind')
                                    ? (value) => unawaited(
                                        _action(snapshot, 'tunnelBind', {
                                          'id': value.isEmpty ? null : value,
                                        }),
                                      )
                                    : null,
                              ),
                            ),
                            if (!ready && active != null)
                              Text(
                                '活动配置 ${active.name}',
                                style: theme.textStyle(
                                  size: 12,
                                  color: theme.ink3,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
            final stagesWidget = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, label) in [
                  '绑定配置',
                  '发现目录',
                  '发现对端',
                  '收到回包',
                ].indexed)
                  Expanded(
                    child: _Stage(
                      number: index + 1,
                      label: label,
                      done: stages[index],
                      current: index == nextStage,
                    ),
                  ),
              ],
            );
            final actions = Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                SkyButton(
                  key: const ValueKey('sky-tunnel-refresh'),
                  icon: const SkyIcon(SkyIcons.refresh, size: 15),
                  onPressed:
                      _can('tunnelRefresh') &&
                          snapshot.running &&
                          ready &&
                          tunnel.enabled &&
                          !_refreshing
                      ? () => unawaited(_action(snapshot, 'tunnelRefresh', const {}, success: '已请求刷新对端'))
                      : null,
                  child: Text(_refreshing ? '刷新中…' : '刷新对端'),
                ),
                SkyButton(
                  key: const ValueKey('sky-tunnel-import'),
                  variant: SkyButtonVariant.primary,
                  icon: const SkyIcon(SkyIcons.plus, size: 15),
                  onPressed: _can('tunnelImport')
                      ? () => unawaited(_import())
                      : null,
                  child: const Text('导入 JSON 配置'),
                ),
              ],
            );
            final summaryContent = width > 980
                ? Row(
                    children: [
                      Expanded(flex: 10, child: identity),
                      const SizedBox(width: 16),
                      Expanded(flex: 12, child: stagesWidget),
                      const SizedBox(width: 16),
                      actions,
                    ],
                  )
                : width > 600
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: identity),
                          const SizedBox(width: 16),
                          actions,
                        ],
                      ),
                      stagesWidget,
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 12,
                    children: [identity, stagesWidget, actions],
                  );
            final summary = Container(
              padding: EdgeInsets.symmetric(
                horizontal: theme.compact ? 14 : 18,
                vertical: theme.compact ? 12 : 15,
              ),
              decoration: ShapeDecoration(
                gradient: LinearGradient(
                  begin: const Alignment(-0.95, -0.35),
                  end: const Alignment(0.25, 0.35),
                  colors: [theme.tint, theme.panel],
                ),
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(SkyThemeData.radius),
                  side: BorderSide(color: theme.glassBorder),
                ),
                shadows: theme.shadowCard,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  summaryContent,
                  if (blocked)
                    _TunnelWarning(
                      wide: width > 600,
                      onPressed: _can('tunnelDependency')
                          ? () => unawaited(
                              _action(snapshot, 'tunnelDependency', {'enabled': false}),
                            )
                          : null,
                    ),
                ],
              ),
            );
            final link = _linkPanel(
              theme: theme,
              padding: padding,
              width: width,
              facts: facts,
              nic: nic,
              interfaces: interfaces,
              onNicChanged: _can('tunnelNic')
                  ? (value) => unawaited(_action(snapshot, 'tunnelNic', {'name': value}))
                  : null,
            );
            final endpoints = _endpointPanel(
              theme: theme,
              padding: padding,
              width: sideBySide ? (width - 14) / 2 : width,
              sideBySide: sideBySide,
              directories: directories,
              activeDirectoryIndex: activeDirectoryIndex,
              canDiscover: canDiscover,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                summary,
                SkyCard(
                  padding: padding,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const _TunnelHeader(
                        icon: SkyIcons.sliders,
                        title: '隧道开关',
                      ),
                      _SwitchRow(
                        title: 'WireGuard 隧道',
                        subtitle: '连接家庭路由器，建立加密链路。',
                        value: ready && tunnel.enabled,
                        onChanged: ready && _can('tunnelToggle')
                            ? (value) => unawaited(
                                _action(snapshot, 'tunnelToggle', {'enabled': value}),
                              )
                            : null,
                      ),
                      SizedBox(height: 1, child: ColoredBox(color: theme.line)),
                      _SwitchRow(
                        title: '隧道路由扩展',
                        subtitle: '将绑定配置的代理流量送入隧道，隧道关闭时阻断。',
                        value: ready && tunnel.routes,
                        onChanged: ready && _can('tunnelDependency')
                            ? (value) => unawaited(
                                _action(snapshot, 'tunnelDependency', {'enabled': value}),
                              )
                            : null,
                      ),
                    ],
                  ),
                ),
                if (sideBySide)
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: link),
                        const SizedBox(width: 14),
                        Expanded(child: endpoints),
                      ],
                    ),
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 14,
                    children: [link, endpoints],
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

Widget _linkPanel({
  required SkyThemeData theme,
  required EdgeInsets padding,
  required double width,
  required List<_Fact> facts,
  required String nic,
  required Map<String, String> interfaces,
  required ValueChanged<String>? onNicChanged,
}) => SkyCard(
  padding: padding,
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 10,
    children: [
      const _TunnelHeader(icon: SkyIcons.pulse, title: '链路状态'),
      if (width <= 380)
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: facts,
        )
      else
        Column(
          spacing: 8,
          children: [
            for (var i = 0; i < facts.length; i += 2)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: facts[i]),
                    const SizedBox(width: 8),
                    Expanded(child: facts[i + 1]),
                  ],
                ),
              ),
          ],
        ),
      Row(
        children: [
          Text(
            '物理网卡',
            style: theme.textStyle(size: 12, weight: 600, color: theme.ink2),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 208),
                child: SkySelect<String>(
                  key: const ValueKey('sky-tunnel-nic'),
                  label: '物理网卡',
                  value: nic,
                  options: interfaces,
                  onChanged: onNicChanged,
                ),
              ),
            ),
          ),
        ],
      ),
      Text(
        '切换网卡会自动重绑并重新发现对端。',
        style: theme.textStyle(size: 12, color: theme.ink3),
      ),
    ],
  ),
);

Widget _endpointPanel({
  required SkyThemeData theme,
  required EdgeInsets padding,
  required double width,
  required bool sideBySide,
  required List<(int, String?)> directories,
  required int? activeDirectoryIndex,
  required bool canDiscover,
}) => SkyCard(
  padding: padding,
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const _TunnelHeader(icon: SkyIcons.link, title: '目录端点'),
      const SizedBox(height: 10),
      DecoratedBox(
        decoration: ShapeDecoration(
          color: theme.panel,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: theme.line),
          ),
        ),
        child: ClipRSuperellipse(
          borderRadius: BorderRadius.circular(16),
          child: directories.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 32,
                  ),
                  child: Text(
                    '导入私有 JSON 后显示目录端点。',
                    textAlign: TextAlign.center,
                    style: theme.textStyle(size: 13, color: theme.ink3),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (position, entry) in directories.indexed) ...[
                      if (position > 0)
                        SizedBox(
                          height: 1,
                          child: ColoredBox(color: theme.line),
                        ),
                      _EndpointRow(
                        index: entry.$1,
                        address: entry.$2!,
                        active: entry.$1 == activeDirectoryIndex,
                        narrow: width <= 420,
                      ),
                    ],
                  ],
                ),
        ),
      ),
      if (sideBySide) const Spacer() else const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: ShapeDecoration(
          color: theme.tint,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: theme.line),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('容灾策略', style: theme.textStyle(size: 13, weight: 650)),
                  const SizedBox(height: 2),
                  Text(
                    '${directories.length > 1 ? '主目录超时自动切换备用' : '未配置备用目录'} · 网卡切换时重绑活动目录',
                    style: theme.textStyle(size: 12, color: theme.ink3),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            SkyChip(
              label: activeDirectoryIndex != null
                  ? '已生效'
                  : canDiscover
                  ? '无活动目录'
                  : '待启用',
              tone: activeDirectoryIndex != null
                  ? SkyChipTone.accent
                  : canDiscover
                  ? SkyChipTone.warn
                  : SkyChipTone.neutral,
            ),
          ],
        ),
      ),
    ],
  ),
);

String _errorMessage(Object error) => switch (error) {
  FormatException(:final message) => message,
  StateError(:final message) => message,
  _ => error.toString(),
};

String _replyTime(int timestamp) {
  final time = DateTime.fromMillisecondsSinceEpoch(timestamp).toLocal();
  final elapsed = DateTime.now().difference(time);
  if (!elapsed.isNegative && elapsed.inSeconds < 60) {
    return '${elapsed.inSeconds} 秒前';
  }
  if (!elapsed.isNegative && elapsed.inMinutes < 60) {
    return '${elapsed.inMinutes} 分钟前';
  }
  return '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')} ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
}

class _TunnelWarning extends StatelessWidget {
  const _TunnelWarning({required this.wide, required this.onPressed});
  final bool wide;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final message = Row(
      children: [
        SkyIcon(SkyIcons.alert, size: 16, color: theme.bad),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            '隧道关闭，代理流量已阻断。',
            style: theme.textStyle(size: 13, color: theme.bad),
          ),
        ),
      ],
    );
    final button = SkyButton(
      variant: SkyButtonVariant.danger,
      icon: const SkyIcon(SkyIcons.x, size: 15),
      onPressed: onPressed,
      child: const Text('关闭扩展并恢复原入口'),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: ShapeDecoration(
        color: theme.badBg,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      child: wide
          ? Row(
              children: [
                Expanded(child: message),
                const SizedBox(width: 9),
                button,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                message,
                const SizedBox(height: 6),
                Align(alignment: Alignment.centerRight, child: button),
              ],
            ),
    );
  }
}

class _TunnelHeader extends StatelessWidget {
  const _TunnelHeader({required this.icon, required this.title});
  final SkyIcons icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return Row(
      children: [
        SkyIcon(icon, size: 16, color: theme.accentInk),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: theme.textStyle(size: 14, weight: 600, color: theme.ink2),
          ),
        ),
      ],
    );
  }
}

String _nbsp(String value) => value.replaceAll(' ', '\u00a0');

class _Fact extends StatefulWidget {
  const _Fact({
    required this.label,
    required this.value,
    this.detail,
    this.tabularFigures = false,
  });
  final String label;
  final String value;
  final String? detail;
  final bool tabularFigures;

  @override
  State<_Fact> createState() => _FactState();
}

class _FactState extends State<_Fact> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Container(
        key: ValueKey('sky-tunnel-fact-${widget.label}'),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: ShapeDecoration(
          color: _hovered ? theme.panelHover : theme.panel,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: theme.line),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.label,
              style: theme.textStyle(size: 12, color: theme.ink3),
            ),
            const SizedBox(height: 1),
            SelectableRegion(
              selectionControls: emptyTextSelectionControls,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  widget.value,
                  maxLines: 1,
                  softWrap: false,
                  style: theme.textStyle(
                    size: 14,
                    weight: 650,
                    color: theme.ink,
                    tabularFigures: widget.tabularFigures,
                  ),
                ),
              ),
            ),
            if (widget.detail != null) ...[
              const SizedBox(height: 2),
              Text(
                widget.detail!,
                style: theme.textStyle(
                  size: 12,
                  color: theme.ink3,
                  tabularFigures: true,
                  height: 1.35,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EndpointRow extends StatelessWidget {
  const _EndpointRow({
    required this.index,
    required this.address,
    required this.active,
    required this.narrow,
  });
  final int index;
  final String address;
  final bool active;
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final label = Text(
      index == 0 ? '主目录' : '备用目录 $index',
      style: theme.textStyle(size: 13, weight: 600),
    );
    final addressWidget = SelectableRegion(
      selectionControls: emptyTextSelectionControls,
      child: Text(address, style: theme.textStyle(size: 13, color: theme.ink2)),
    );
    final chip = SkyChip(
      label: active
          ? '当前命中'
          : index == 0
          ? '待命'
          : '备用待命',
      tone: active ? SkyChipTone.accent : SkyChipTone.neutral,
    );
    return Container(
      constraints: const BoxConstraints(minHeight: 42),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      child: narrow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: label),
                    const SizedBox(width: 8),
                    chip,
                  ],
                ),
                const SizedBox(height: 4),
                addressWidget,
              ],
            )
          : Row(
              children: [
                label,
                const SizedBox(width: 8),
                Expanded(child: addressWidget),
                const SizedBox(width: 8),
                chip,
              ],
            ),
    );
  }
}

class _Stage extends StatelessWidget {
  const _Stage({
    required this.number,
    required this.label,
    required this.done,
    required this.current,
  });
  final int number;
  final String label;
  final bool done;
  final bool current;
  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final color = done || current ? theme.accentInk : theme.ink3;
    final state = done
        ? '已完成'
        : current
        ? '进行中'
        : '等待中';
    return Semantics(
      label: '$label，$state',
      excludeSemantics: true,
      child: Column(
        spacing: 6,
        children: [
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 2,
                  child: number == 1
                      ? null
                      : ColoredBox(
                          color: done || current
                              ? theme.tunnelStageLine
                              : theme.line,
                        ),
                ),
              ),
              const SizedBox(width: 3),
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: current
                      ? theme.accent
                      : done
                      ? theme.tintStrong
                      : theme.panel,
                  border: Border.all(
                    color: current
                        ? theme.accent
                        : done
                        ? theme.tunnelStageBorder
                        : theme.lineStrong,
                  ),
                ),
                child: done
                    ? SkyIcon(SkyIcons.check, size: 15, color: color)
                    : Text(
                        '$number',
                        style: theme.textStyle(
                          size: 12,
                          weight: 600,
                          color: current ? theme.accentFg : color,
                        ),
                      ),
              ),
              const SizedBox(width: 3),
              Expanded(
                child: SizedBox(
                  height: 2,
                  child: number == 4
                      ? null
                      : ColoredBox(
                          color: done ? theme.tunnelStageLine : theme.line,
                        ),
                ),
              ),
            ],
          ),
          Text(
            label,
            textAlign: TextAlign.center,
            style: theme.textStyle(
              size: 12,
              color: color,
              weight: done || current ? 600 : 400,
            ),
          ),
        ],
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(title, style: theme.textStyle(weight: 600)),
                Text(
                  subtitle,
                  style: theme.textStyle(size: 12, color: theme.ink3),
                ),
              ],
            ),
          ),
          SkySwitch(label: title, value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _TunnelImportForm extends StatefulWidget {
  const _TunnelImportForm({
    required this.onDispatch,
    required this.close,
    required this.capability,
  });
  final SkyTunnelDispatch onDispatch;
  final void Function([bool?]) close;
  final ValueListenable<bool> capability;
  @override
  State<_TunnelImportForm> createState() => _TunnelImportFormState();
}

class _TunnelImportFormState extends State<_TunnelImportForm> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  bool _pending = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_pending || !widget.capability.value) return;
    final json = _controller.text.trim();
    try {
      if (json.isEmpty) throw const FormatException('请输入 JSON 配置');
      jsonDecode(json);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
      return;
    }
    setState(() {
      _pending = true;
      _error = null;
    });
    try {
      final result = await widget.onDispatch('tunnelImport', {'json': json});
      if (!mounted) return;
      if (result == false) {
        setState(() => _error = '导入失败，请重试');
      } else if (result is Map && result['error'] != null) {
        setState(() => _error = result['error'].toString());
      } else {
        widget.close(true);
      }
    } catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        SkyFormTextField(
          key: const ValueKey('sky-tunnel-json'),
          controller: _controller,
          focusNode: _focus,
          multiline: true,
          enabled: !_pending,
          label: 'WireGuard 私有 JSON',
        ),
        if (_error != null)
          Text(_error!, style: theme.textStyle(size: 12, color: theme.bad)),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          children: [
            SkyButton(
              onPressed: _pending ? null : () => widget.close(),
              child: const Text('取消'),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: widget.capability,
              builder: (context, canImport, _) => SkyButton(
                variant: SkyButtonVariant.primary,
                onPressed: _pending || !canImport
                    ? null
                    : () => unawaited(_submit()),
                child: Text(_pending ? '导入中…' : '导入'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class SkyFormTextField extends SkyTextField {
  const SkyFormTextField({
    super.key,
    required super.controller,
    required super.label,
    required this.focusNode,
    this.multiline = false,
    this.enabled = true,
    this.onSubmit,
  });

  final FocusNode focusNode;
  final bool multiline;
  final bool enabled;
  final VoidCallback? onSubmit;

  @override
  State<SkyFormTextField> createState() => _SkyFormTextFieldState();
}

class _SkyFormTextFieldState extends State<SkyFormTextField> {
  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return Semantics(
      label: widget.label,
      enabled: widget.enabled,
      child: ListenableBuilder(
        listenable: widget.focusNode,
        builder: (context, child) => DecoratedBox(
          decoration: ShapeDecoration(
            color: theme.panel,
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(SkyThemeData.radiusSm),
              side: BorderSide(
                color: widget.focusNode.hasFocus
                    ? theme.accentInk
                    : theme.lineStrong,
              ),
            ),
          ),
          child: child!,
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 12,
            vertical: widget.multiline ? 12 : 7,
          ),
          child: EditableText(
            controller: widget.controller,
            focusNode: widget.focusNode,
            readOnly: !widget.enabled,
            style: theme.textStyle(
              size: 13,
              color: widget.enabled ? theme.ink : theme.ink3,
            ),
            cursorColor: theme.accent,
            backgroundCursorColor: theme.ink3,
            selectionColor: theme.tintStrong,
            minLines: widget.multiline ? 5 : 1,
            maxLines: widget.multiline ? null : 1,
            keyboardType: widget.multiline
                ? TextInputType.multiline
                : TextInputType.number,
            textInputAction: widget.multiline
                ? TextInputAction.newline
                : TextInputAction.done,
            autocorrect: false,
            enableSuggestions: false,
            onEditingComplete: widget.onSubmit,
          ),
        ),
      ),
    );
  }
}
