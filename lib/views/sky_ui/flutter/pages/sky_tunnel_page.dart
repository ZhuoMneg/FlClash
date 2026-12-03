import 'dart:async';
import 'dart:convert';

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
  bool _refreshing = false;
  ValueNotifier<bool>? _importCapability;

  @override
  void didUpdateWidget(covariant SkyTunnelPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_importCapability != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _importCapability?.value = _can('tunnelImport');
      });
    }
  }

  bool _can(String action) => widget.snapshot.actions.contains(action);

  Future<void> _action(
    String action,
    Map<String, Object?> args, {
    String? success,
  }) async {
    try {
      final result = await widget.onDispatch(action, args);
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

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await _action('tunnelRefresh', const {}, success: '已刷新对端');
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _import() async {
    if (_importCapability != null) return;
    final capability = ValueNotifier<bool>(_can('tunnelImport'));
    _importCapability = capability;
    try {
      final saved = await showSkyModal<bool>(
        context: context,
        title: '导入 JSON 配置',
        subtitle: '粘贴 WireGuard 私有 JSON 配置',
        bodyBuilder: (_, close) => _TunnelImportForm(
          onDispatch: (action, args) => mounted && _can(action)
              ? widget.onDispatch(action, args)
              : const {'error': '当前无法导入隧道配置'},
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
    final ready =
        tunnel.configured &&
        tunnel.profileId != null &&
        tunnel.profileId == snapshot.activeProfileId;
    final activeDirectoryIndex =
        snapshot.running &&
            ready &&
            tunnel.enabled &&
            tunnel.directoryIndex != null &&
            tunnel.directoryIndex! >= 0 &&
            tunnel.directoryIndex! < tunnel.directories.length
        ? tunnel.directoryIndex
        : null;
    final hasPeer =
        snapshot.running &&
        ready &&
        tunnel.enabled &&
        (tunnel.peer?.isNotEmpty ?? false);
    final hasReply =
        hasPeer && tunnel.lastReply != null && tunnel.lastReply! > 0;
    final blocked = ready && !tunnel.enabled && tunnel.routes;
    final status = !tunnel.configured
        ? '未配置隧道'
        : !ready
        ? '未绑定配置'
        : blocked
        ? '已阻断'
        : hasReply
        ? '已连接'
        : snapshot.running && tunnel.enabled
        ? '发现中'
        : '待启用';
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
    final link = SkyCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          const SkyCardHeader(title: '链路状态'),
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
            value: [
              if (tunnel.running && hasPeer)
                '已就绪'
              else if (activeDirectoryIndex != null)
                '等待回包'
              else if (snapshot.running && ready && tunnel.enabled)
                '等待目录'
              else
                '待启用',
              if (tunnel.errorCode?.isNotEmpty ?? false) tunnel.errorCode!,
              if (tunnel.received > 0 || tunnel.sent > 0)
                '已接收 ${fmtBytes(tunnel.received)} / 已发送 ${fmtBytes(tunnel.sent)}',
            ].join(' · '),
          ),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('物理网卡', style: theme.textStyle(size: 13, color: theme.ink2)),
              SkySelect<String>(
                key: const ValueKey('sky-tunnel-nic'),
                label: '物理网卡',
                value: nic,
                options: interfaces,
                onChanged: _can('tunnelNic')
                    ? (value) =>
                          unawaited(_action('tunnelNic', {'name': value}))
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
    final directories = tunnel.directories.indexed.where(
      (entry) => entry.$2?.isNotEmpty ?? false,
    );
    final endpoints = SkyCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          const SkyCardHeader(title: '目录端点'),
          if (directories.isEmpty)
            Text(
              '导入私有 JSON 后显示目录端点。',
              style: theme.textStyle(size: 13, color: theme.ink3),
            ),
          for (final (index, address) in directories)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      index == 0 ? '主目录' : '备用目录 $index',
                      style: theme.textStyle(size: 13, weight: 600),
                    ),
                    SkyChip(
                      label: index == activeDirectoryIndex
                          ? '当前命中'
                          : index == 0
                          ? '待命'
                          : '备用待命',
                      tone: index == activeDirectoryIndex
                          ? SkyChipTone.good
                          : SkyChipTone.neutral,
                    ),
                  ],
                ),
                SelectableRegion(
                  selectionControls: emptyTextSelectionControls,
                  child: Text(
                    address!,
                    style: theme.textStyle(size: 12, color: theme.ink2),
                  ),
                ),
              ],
            ),
          Text(
            directories.any((entry) => entry.$1 > 0)
                ? '主目录超时自动切换备用'
                : '未配置备用目录',
            style: theme.textStyle(size: 12, color: theme.ink3),
          ),
        ],
      ),
    );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1104),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            Text(
              '隧道',
              key: const ValueKey('sky-current-destination'),
              style: theme.textStyle(size: 26, weight: 750),
            ),
            if (blocked)
              SkyCard(
                child: Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '隧道关闭，代理流量已阻断。',
                      style: theme.textStyle(color: theme.bad, weight: 600),
                    ),
                    SkyButton(
                      variant: SkyButtonVariant.danger,
                      onPressed: _can('tunnelDependency')
                          ? () => unawaited(
                              _action('tunnelDependency', {'enabled': false}),
                            )
                          : null,
                      child: const Text('关闭扩展并恢复原入口'),
                    ),
                  ],
                ),
              ),
            SkyCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 14,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SkyIcon(
                        hasPeer ? SkyIcons.tunnelFilled : SkyIcons.tunnel,
                        size: 26,
                        color: theme.accentInk,
                      ),
                      Text(
                        'WireGuard 隧道',
                        style: theme.textStyle(size: 20, weight: 700),
                      ),
                      SkyChip(
                        label: status,
                        tone: blocked
                            ? SkyChipTone.bad
                            : hasReply
                            ? SkyChipTone.good
                            : SkyChipTone.neutral,
                        showDot: true,
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '绑定配置',
                        style: theme.textStyle(size: 13, color: theme.ink2),
                      ),
                      SkySelect<String>(
                        key: const ValueKey('sky-tunnel-profile'),
                        label: '绑定配置',
                        value: selectedProfile,
                        options: profiles,
                        onChanged: tunnel.configured && _can('tunnelBind')
                            ? (value) => unawaited(
                                _action('tunnelBind', {
                                  'id': value.isEmpty ? null : value,
                                }),
                              )
                            : null,
                      ),
                      if (!ready && active != null)
                        Text(
                          '活动配置：${active.name}',
                          style: theme.textStyle(size: 12, color: theme.ink3),
                        ),
                    ],
                  ),
                  Row(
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
                  ),
                  Wrap(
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
                            ? () => unawaited(_refresh())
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
                  ),
                ],
              ),
            ),
            if (MediaQuery.sizeOf(context).width >= 860)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 16,
                  children: [
                    Expanded(child: link),
                    Expanded(child: endpoints),
                  ],
                ),
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [link, endpoints],
              ),
            SkyCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  const SkyCardHeader(title: '隧道开关'),
                  _SwitchRow(
                    title: 'WireGuard 隧道',
                    subtitle: '通过 WireGuard 建立隧道',
                    value: ready && tunnel.enabled,
                    onChanged: ready && _can('tunnelToggle')
                        ? (value) => unawaited(
                            _action('tunnelToggle', {'enabled': value}),
                          )
                        : null,
                  ),
                  _SwitchRow(
                    title: '隧道路由扩展',
                    subtitle: '将代理流量接入隧道',
                    value: ready && tunnel.routes,
                    onChanged: ready && _can('tunnelDependency')
                        ? (value) => unawaited(
                            _action('tunnelDependency', {'enabled': value}),
                          )
                        : null,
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

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 3,
      children: [
        Text(label, style: theme.textStyle(size: 12, color: theme.ink3)),
        SelectableRegion(
          selectionControls: emptyTextSelectionControls,
          child: Text(value, style: theme.textStyle(size: 13, weight: 600)),
        ),
      ],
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
    return Row(
      spacing: 12,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 3,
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
