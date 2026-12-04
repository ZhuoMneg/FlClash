import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/ui/qr_matrix.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_list.dart';

import '../models/sky_snapshot.dart';
import '../tokens/sky_theme.dart';
import '../widgets/sky_button.dart';
import '../widgets/sky_card.dart';
import '../widgets/sky_chip.dart';
import '../widgets/sky_icons.dart';
import '../widgets/sky_input.dart';
import '../widgets/sky_overlay.dart';
import '../widgets/sky_progress.dart';
import '../widgets/sky_switch.dart';
import '../widgets/sky_toast.dart';
import 'sky_routing_page.dart';

typedef SkyProfilesDispatch =
    Future<Object?> Function(String action, Map<String, Object?> args);

const _smallButtonPadding = EdgeInsets.symmetric(horizontal: 14, vertical: 6);

Uri? skyProfileSubscriptionUri(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      RegExp(r'\s').hasMatch(url)) {
    return null;
  }
  return uri;
}

class SkyProfilesPage extends StatefulWidget {
  const SkyProfilesPage({
    super.key,
    required this.snapshot,
    required this.onDispatch,
    this.scriptChanges,
  });

  final SkySnapshotData snapshot;
  final SkyProfilesDispatch onDispatch;
  final Listenable? scriptChanges;

  @override
  State<SkyProfilesPage> createState() => _SkyProfilesPageState();
}

class _SkyProfilesPageState extends State<SkyProfilesPage> {
  String? _previewing;
  late final ValueNotifier<SkySnapshotData> _snapshot;

  @override
  void initState() {
    super.initState();
    _snapshot = ValueNotifier(widget.snapshot);
  }

  @override
  void didUpdateWidget(covariant SkyProfilesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _snapshot.value = widget.snapshot;
    });
  }

  @override
  void dispose() {
    _snapshot.dispose();
    super.dispose();
  }

  void _extend(SkyProfileItem profile) {
    unawaited(
      showSkyDrawer<void>(
        context: context,
        maxWidth: 780,
        builder: (_, close) => _ProfileExtendDrawer(
          profile: profile,
          snapshot: _snapshot,
          scriptChanges: widget.scriptChanges,
          onDispatch: widget.onDispatch,
          onClose: close,
        ),
      ),
    );
  }

  Future<void> _preview(SkyProfileItem profile) async {
    if (_previewing != null) return;
    setState(() => _previewing = profile.id);
    try {
      final result = await widget.onDispatch('profilePreview', {
        'id': profile.id,
      });
      if (!mounted) return;
      final outcome = skyPageActionResult(result, '无法读取配置内容');
      if (outcome.cancelled) return;
      if (outcome.error != null || result is! Map || result['yaml'] is! String) {
        SkyToastOverlay.show(context, outcome.error ?? '无法读取配置内容');
        return;
      }
      final name = result['name'];
      await showSkyDrawer<void>(
        context: context,
        maxWidth: 760,
        builder: (_, close) => _YamlDrawer(
          title: name is String && name.isNotEmpty ? name : profile.name,
          yaml: result['yaml'] as String,
          hostContext: context,
          onClose: close,
        ),
      );
    } catch (_) {
      if (mounted) SkyToastOverlay.show(context, '操作失败');
    } finally {
      if (mounted) setState(() => _previewing = null);
    }
  }

  void _notify(String message) {
    if (mounted) SkyToastOverlay.show(context, message);
  }

  Future<void> _dispatch(String action, [Map<String, Object?> args = const {}]) async {
    if (!mounted) return;
    if (!widget.snapshot.actions.contains(action) ||
        (action == 'profileUpdateAll' && widget.snapshot.profiles.any((p) => p.updating))) {
      _notify('操作条件已改变，请重试。');
      return;
    }
    final outcome = await skyRunPageAction(widget.onDispatch, action, args,
        action == 'profileImportFile' ? '本地配置导入失败，请检查文件。' : '操作失败，请重试。');
    if (outcome.cancelled) return;
    if (outcome.error case final message?) {
      _notify(message);
    } else if (action == 'profileImportFile') {
      _notify('已导入配置');
    }
  }

  String? _profileProblem(SkyProfileItem opened, String? action) {
    if (!mounted) return '配置页面已关闭。';
    final snapshot = widget.snapshot;
    final current = snapshot.profiles.where((p) => p.id == opened.id).firstOrNull;
    if (current == null) return '配置已不存在。';
    if (current.updating) return '配置正在更新，请稍后重试。';
    if (action != null && !snapshot.actions.contains(action)) return '该操作已不可用。';
    if (!mapEquals(_profileStamp(current), _profileStamp(opened))) {
      return '配置已改变，请重新打开。';
    }
    return null;
  }

  bool _allow(SkyProfileItem profile, String? action) {
    final problem = _profileProblem(profile, action);
    if (problem == null) return true;
    _notify(problem);
    return false;
  }

  void _openMenu(SkyProfileItem profile, Offset position) {
    final actions = widget.snapshot.actions;
    final args = {'id': profile.id};
    final isUrl = profile.type == 'url';
    unawaited(
      showSkyContextMenu(
        context: context,
        globalPosition: position,
        items: [
          if (actions.contains('profileEdit'))
            SkyContextMenuItem(
              label: '编辑配置',
              icon: SkyIcons.edit,
              onSelected: () {
                if (_allow(profile, 'profileEdit')) unawaited(_edit(profile));
              },
            ),
          SkyContextMenuItem(
            label: '扩展',
            icon: SkyIcons.split,
            onSelected: () {
              if (_allow(profile, null)) _extend(profile);
            },
          ),
          if (isUrl && actions.contains('profileCopyLink'))
            SkyContextMenuItem(
              label: '复制订阅链接',
              icon: SkyIcons.copy,
              onSelected: () {
                if (_allow(profile, 'profileCopyLink')) unawaited(_copyLink(args));
              },
            ),
          if (isUrl && actions.contains('profileGetUrl'))
            SkyContextMenuItem(
              label: '二维码',
              icon: SkyIcons.qrCode,
              onSelected: () {
                if (_allow(profile, 'profileGetUrl')) unawaited(_showQrCode(profile));
              },
            ),
          if (profile.type != 'custom' && actions.contains('profileExport'))
            SkyContextMenuItem(
              label: '导出文件',
              icon: SkyIcons.arrowDown,
              onSelected: () {
                if (_allow(profile, 'profileExport')) unawaited(_dispatch('profileExport', args));
              },
            ),
          if (actions.contains('profileDelete'))
            SkyContextMenuItem(
              label: '删除配置',
              icon: SkyIcons.trash,
              danger: true,
              dividerBefore: true,
              onSelected: () {
                if (_allow(profile, 'profileDelete')) unawaited(_delete(profile));
              },
            ),
        ],
      ),
    );
  }

  Future<void> _edit(SkyProfileItem profile) async {
    Object? detail;
    try {
      detail = await widget.onDispatch('profileDetail', {'id': profile.id});
    } catch (_) {
      detail = null;
    }
    if (!mounted) return;
    if (!_allow(profile, 'profileEdit')) return;
    final outcome = skyPageActionResult(detail, '无法读取配置详情');
    if (outcome.cancelled) return;
    final data = _decodeDetail(detail, profile);
    if (outcome.error != null || data == null) {
      SkyToastOverlay.show(context, outcome.error ?? '无法读取配置详情');
      return;
    }
    final saved = await showSkyModal<bool>(
      context: context,
      title: '编辑配置',
      bodyBuilder: (_, close) => _ProfileEditForm(
        detail: data,
        onSave: (changes) async {
          final problem = _profileProblem(profile, 'profileEdit');
          if (problem != null || changes.isEmpty) return problem;
          return _profileActionError(widget.onDispatch, 'profileEdit', {
            'id': profile.id,
            'expectedProfile': _profileStamp(profile),
            if (data.version != null) 'expectedVersion': data.version,
            ...changes,
          }, '保存配置失败，请重试。');
        },
        close: close,
      ),
    );
    if (mounted && saved == true) {
      SkyToastOverlay.show(context, '已保存配置');
    }
  }

  Future<String?> _readLink(String action, Map<String, Object?> args) async {
    final result = await widget.onDispatch(action, args);
    final outcome = skyPageActionResult(result, '无法读取订阅链接');
    if (outcome.error != null || outcome.cancelled) return null;
    return switch (result) {
      {'url': final String url} || final String url when url.isNotEmpty => url,
      _ => null,
    };
  }

  Future<void> _copyLink(Map<String, Object?> args) async {
    try {
      final url = await _readLink('profileCopyLink', args);
      if (!mounted) return;
      if (url == null) {
        SkyToastOverlay.show(context, '无法复制订阅链接');
        return;
      }
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) SkyToastOverlay.show(context, '已复制订阅链接');
    } catch (_) {
      if (mounted) SkyToastOverlay.show(context, '无法复制订阅链接');
    }
  }

  Future<void> _showQrCode(SkyProfileItem profile) async {
    String? url;
    try {
      url = await _readLink('profileGetUrl', {'id': profile.id});
    } catch (_) {
      url = null;
    }
    if (!mounted) return;
    if (url == null) {
      SkyToastOverlay.show(context, '无法读取订阅链接');
      return;
    }
    final matrix = QrMatrix.encode(url);
    await showSkyModal<void>(
      context: context,
      title: '二维码',
      subtitle: profile.name,
      maxWidth: 340,
      bodyBuilder: (_, _) => matrix == null
          ? const Text('订阅链接过长，无法生成二维码。')
          : Center(
              child: Semantics(
                image: true,
                label: '订阅链接二维码',
                child: ClipRSuperellipse(
                  borderRadius: const BorderRadius.all(
                    Radius.circular(SkyThemeData.radiusSm),
                  ),
                  child: SizedBox(
                    width: 260,
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: ColoredBox(
                        color: const Color(0xffffffff),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: CustomPaint(
                            key: const ValueKey('sky-profile-qr'),
                            painter: _ProfileQrPainter(matrix),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Future<void> _delete(SkyProfileItem profile) async {
    final deleted = await showSkyModal<bool>(
      context: context,
      title: '删除配置',
      maxWidth: 420,
      bodyBuilder: (_, close) => _ProfileModalAction(
        close: close,
        label: '删除',
        variant: SkyButtonVariant.danger,
        onSubmit: () async {
          final problem = _profileProblem(profile, 'profileDelete');
          if (problem != null) return problem;
          return _profileActionError(widget.onDispatch, 'profileDelete', {
            'id': profile.id,
            'expectedProfile': _profileStamp(profile),
          }, '删除配置失败，请重试。');
        },
        child: Text('确定删除「${profile.name}」吗？'),
      ),
    );
    if (mounted && deleted == true) {
      SkyToastOverlay.show(context, '已删除配置');
    }
  }

  void _import() {
    final actions = widget.snapshot.actions;
    if (!actions.contains('profileImportUrl')) {
      _dispatch('profileImportFile');
      return;
    }
    unawaited(
      _ProfileImport(
        onDispatch: widget.onDispatch,
        canImportFile: actions.contains('profileImportFile'),
        notify: _notify,
      ).show(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final theme = SkyTheme.of(context);
    final active = activeProfile(snapshot);
    final canUpdateAll =
        snapshot.actions.contains('profileUpdateAll') &&
        !snapshot.profiles.any((profile) => profile.updating);
    final canImport =
        snapshot.actions.contains('profileImportUrl') ||
        snapshot.actions.contains('profileImportFile');
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1104),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SkyCard(
              padding: theme.cardPadding,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 14,
                runSpacing: 10,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: SkyChip(
                      tone: SkyChipTone.good,
                      showDot: true,
                      label: '当前生效 ${active?.name ?? '未选择配置'}',
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      SkyButton(
                        key: const ValueKey('sky-profiles-update-all'),
                        icon: const SkyIcon(SkyIcons.refresh),
                        onPressed: canUpdateAll
                            ? () => _dispatch('profileUpdateAll')
                            : null,
                        child: const Text('全部更新'),
                      ),
                      SkyButton(
                        key: const ValueKey('sky-profiles-import'),
                        icon: const SkyIcon(SkyIcons.plus),
                        variant: SkyButtonVariant.primary,
                        onPressed: canImport ? _import : null,
                        child: const Text('导入配置'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (snapshot.profiles.isEmpty)
              SkyCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 32,
                ),
                child: Column(
                  children: [
                    Text('暂无配置', style: theme.textStyle(size: 15, weight: 650)),
                    const SizedBox(height: 4),
                    Text(
                      '请导入订阅链接或本地 YAML 配置文件',
                      textAlign: TextAlign.center,
                      style: theme.textStyle(size: 13, color: theme.ink3),
                    ),
                  ],
                ),
              )
            else
              _grid(snapshot),
          ],
        ),
      ),
    );
  }

  Widget _grid(SkySnapshotData snapshot) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 16.0;
      final width = constraints.maxWidth;
      final columns = math.max(
        1,
        ((width + gap) / (math.min(320, width) + gap)).floor(),
      );
      return Column(
        spacing: gap,
        children: [
          for (
            var start = 0;
            start < snapshot.profiles.length;
            start += columns
          )
            IntrinsicHeight(
              child: Row(
                spacing: gap,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var column = 0; column < columns; column++)
                    Expanded(
                      child: start + column < snapshot.profiles.length
                          ? _profileCard(snapshot.profiles[start + column])
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );

  Widget _profileCard(SkyProfileItem profile) {
    final snapshot = widget.snapshot;
    final tunnel = snapshot.tunnel;
    final args = {'id': profile.id};
    return _ProfileCard(
      key: ValueKey(profile.id),
      profile: profile,
      active: profile.id == snapshot.activeProfileId,
      wgBound: tunnel.configured && tunnel.profileId == profile.id,
      onSelect: snapshot.actions.contains('profileSelect')
          ? () => _dispatch('profileSelect', args)
          : null,
      onUpdate:
          profile.type == 'url' &&
              !profile.updating &&
              snapshot.actions.contains('profileUpdate')
          ? () {
              if (_allow(profile, 'profileUpdate')) unawaited(_dispatch('profileUpdate', args));
            }
          : null,
      onPreview:
          _previewing == null && snapshot.actions.contains('profilePreview')
          ? () => unawaited(_preview(profile))
          : null,
      onContextMenu: (position) => _openMenu(profile, position),
    );
  }
}

class _ProfileExtendDrawer extends StatefulWidget {
  const _ProfileExtendDrawer({
    required this.profile,
    required this.snapshot,
    required this.scriptChanges,
    required this.onDispatch,
    required this.onClose,
  });

  final SkyProfileItem profile;
  final ValueNotifier<SkySnapshotData> snapshot;
  final Listenable? scriptChanges;
  final SkyProfilesDispatch onDispatch;
  final VoidCallback onClose;

  @override
  State<_ProfileExtendDrawer> createState() => _ProfileExtendDrawerState();
}

class _ProfileExtendDrawerState extends State<_ProfileExtendDrawer> {
  Map<String, String>? _scripts;
  String _scriptId = '';
  String? _scriptError;
  String? _activationError;
  bool _saving = false;
  bool _activating = false;
  bool _reloadPending = false;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    widget.scriptChanges?.addListener(_scriptChanged);
    if (widget.profile.type != 'custom' &&
        widget.snapshot.value.actions.contains('profileExtendDetail')) {
      unawaited(_load());
    }
  }

  @override
  void didUpdateWidget(covariant _ProfileExtendDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scriptChanges != widget.scriptChanges) {
      oldWidget.scriptChanges?.removeListener(_scriptChanged);
      widget.scriptChanges?.addListener(_scriptChanged);
    }
  }

  @override
  void dispose() {
    widget.scriptChanges?.removeListener(_scriptChanged);
    super.dispose();
  }

  void _scriptChanged() {
    final generation = ++_loadGeneration;
    scheduleMicrotask(() {
      if (!mounted ||
          generation != _loadGeneration ||
          widget.profile.type == 'custom' ||
          !widget.snapshot.value.actions.contains('profileExtendDetail')) {
        return;
      }
      if (_saving) {
        _reloadPending = true;
      } else {
        unawaited(_load());
      }
    });
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    setState(() {
      _scripts = null;
      _scriptError = null;
    });
    Map<String, String>? options;
    var scriptId = '';
    String? error;
    try {
      final result = await widget.onDispatch('profileExtendDetail', {
        'id': widget.profile.id,
      });
      if (result case {'scripts': final List scripts}) {
        options = {
          for (final script in scripts)
            if (script case {
              'id': final Object id,
              'label': final String label,
            })
              if (id.toString().isNotEmpty) id.toString(): label,
        };
        scriptId = result['scriptId']?.toString() ?? '';
      } else {
        error = switch (result) {
          {'error': final String message} when message.isNotEmpty => message,
          _ => '无法读取覆写脚本。',
        };
      }
    } catch (_) {
      error = '无法读取覆写脚本。';
    }
    if (!mounted || generation != _loadGeneration) return;
    setState(() {
      _scripts = options;
      _scriptId = options?.containsKey(scriptId) == true ? scriptId : '';
      _scriptError = error;
    });
  }

  Future<void> _setScript(String value) async {
    setState(() {
      _saving = true;
      _scriptError = null;
    });
    final error = await _profileActionError(
      widget.onDispatch,
      'profileSetScript',
      {'id': widget.profile.id, 'scriptId': value.isEmpty ? null : value},
      '保存覆写脚本失败，请重试。',
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _scriptError = error;
      if (error == null) _scriptId = value;
    });
    if (error == null) SkyToastOverlay.show(context, '已保存覆写脚本');
    if (_reloadPending) {
      _reloadPending = false;
      unawaited(_load());
    }
  }

  Future<void> _activate() async {
    setState(() {
      _activating = true;
      _activationError = null;
    });
    final error = await _profileActionError(
      widget.onDispatch,
      'profileSelect',
      {'id': widget.profile.id},
      '切换活动配置失败，请重试。',
    );
    if (!mounted) return;
    setState(() {
      _activating = false;
      _activationError = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final edge = (MediaQuery.sizeOf(context).width * .03).clamp(12.0, 22.0);
    return Padding(
      padding: EdgeInsets.all(edge),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('扩展', style: theme.textStyle(size: 17, weight: 700)),
                    Text(
                      widget.profile.name,
                      style: theme.textStyle(size: 12, color: theme.ink3),
                    ),
                  ],
                ),
              ),
              SkyIconButton(
                key: const ValueKey('sky-profile-extend-close'),
                icon: const SkyIcon(SkyIcons.x),
                label: '关闭扩展抽屉',
                onPressed: widget.onClose,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: ValueListenableBuilder<SkySnapshotData>(
              valueListenable: widget.snapshot,
              builder: (context, snapshot, _) => SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    if (widget.profile.type != 'custom') SkyCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 10,
                        children: [
                          const SkyCardHeader(title: '覆写脚本'),
                          SkySelect<String>(
                            key: const ValueKey('sky-profile-script'),
                            label: '覆写脚本',
                            value: _scripts == null ? '' : _scriptId,
                            options: {'': '无', ...?_scripts},
                            onChanged:
                                _scripts != null &&
                                    !_saving &&
                                    snapshot.actions.contains(
                                      'profileSetScript',
                                    )
                                ? (value) => unawaited(_setScript(value))
                                : null,
                          ),
                          if (_scripts?.isEmpty == true)
                            Text(
                              '暂无可用覆写脚本',
                              style: theme.textStyle(
                                size: 12,
                                color: theme.ink3,
                              ),
                            ),
                          if (_scriptError case final error?)
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                error,
                                style: theme.textStyle(
                                  size: 12,
                                  color: theme.bad,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (widget.profile.id == snapshot.activeProfileId)
                      SkyRoutingPage(
                        snapshot: snapshot,
                        onDispatch: widget.onDispatch,
                        embedded: true,
                      )
                    else
                      SkyCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 12,
                          children: [
                            const SkyCardHeader(title: '分流规则'),
                            Text(
                              '该配置当前未设为活动配置，设为活动配置后即可查看并编辑其分流规则。',
                              style: theme.textStyle(
                                size: 13,
                                color: theme.ink2,
                              ),
                            ),
                            SkyButton(
                              key: const ValueKey(
                                'sky-profile-extend-activate',
                              ),
                              variant: SkyButtonVariant.primary,
                              onPressed:
                                  !_activating &&
                                      snapshot.actions.contains('profileSelect')
                                  ? _activate
                                  : null,
                              child: const Text('设为活动配置'),
                            ),
                            if (_activationError case final error?)
                              Semantics(
                                liveRegion: true,
                                child: Text(
                                  error,
                                  style: theme.textStyle(
                                    size: 12,
                                    color: theme.bad,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileCard extends StatefulWidget {
  const _ProfileCard({
    super.key,
    required this.profile,
    required this.active,
    required this.wgBound,
    required this.onSelect,
    required this.onUpdate,
    required this.onPreview,
    required this.onContextMenu,
  });

  final SkyProfileItem profile;
  final bool active;
  final bool wgBound;
  final VoidCallback? onSelect;
  final VoidCallback? onUpdate;
  final VoidCallback? onPreview;
  final ValueChanged<Offset> onContextMenu;

  @override
  State<_ProfileCard> createState() => _ProfileCardState();
}

class _ProfileCardState extends State<_ProfileCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final profile = widget.profile;
    final isFile = profile.type == 'file';
    final hasQuota = profile.total > 0;
    final muted = theme.textStyle(size: 12, color: theme.ink3);
    final card = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: theme.cardPadding,
        decoration: ShapeDecoration(
          color: theme.panel,
          shadows: theme.shadowCard,
          shape: RoundedSuperellipseBorder(
            borderRadius: const BorderRadius.all(
              Radius.circular(SkyThemeData.radius),
            ),
            side: BorderSide(
              color: widget.active
                  ? theme.activeProfileLine
                  : _hovered
                  ? theme.lineStrong
                  : theme.line,
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: ShapeDecoration(
                    color: theme.tint,
                    shape: RoundedSuperellipseBorder(
                      borderRadius: const BorderRadius.all(Radius.circular(15)),
                      side: BorderSide(color: theme.line),
                    ),
                  ),
                  child: SkyIcon(
                    isFile ? SkyIcons.file : SkyIcons.link,
                    color: theme.accentInk,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        profile.name,
                        style: theme.textStyle(size: 15, weight: 650),
                      ),
                      Text(
                        isFile ? '本地文件' :
                            skyProfileSubscriptionUri(profile.url)?.host ?? '—',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: muted,
                      ),
                    ],
                  ),
                ),
                if (widget.active)
                  const SkyChip(
                    tone: SkyChipTone.good,
                    showDot: true,
                    label: '使用中',
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                SkyChip(
                  tone: widget.wgBound
                      ? SkyChipTone.accent
                      : SkyChipTone.neutral,
                  label: widget.wgBound ? '已绑定 WG' : '未绑定 WG',
                ),
                if (profile.ageEncrypted) const SkyChip(label: 'Age 加密'),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: Text(
                    hasQuota ? '已用流量' : (isFile ? '本地配置文件' : '未提供流量信息'),
                    style: theme.textStyle(size: 13, color: theme.ink3),
                  ),
                ),
                Flexible(
                  child: Text(
                    hasQuota
                        ? '${fmtBytes(profile.used)} / ${fmtBytes(profile.total)}'
                        : profile.nodes == null
                        ? '—'
                        : '${profile.nodes} 节点',
                    textAlign: TextAlign.end,
                    style: theme.textStyle(
                      size: 13,
                      weight: 700,
                      tabularFigures: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 7,
              child: SkyProgressBar(
                value: hasQuota
                    ? (profile.used / profile.total).clamp(0.0, 1.0)
                    : 0,
              ),
            ),
            const Spacer(),
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Text(
                  '${profile.nodes ?? '—'} 节点 · ${profile.updated ?? '—'} · ${profile.expire ?? '—'}',
                  style: muted,
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (widget.active)
                      const SkyChip(tone: SkyChipTone.good, label: '当前配置')
                    else
                      SkyButton(
                        key: ValueKey('sky-profile-use-${profile.id}'),
                        padding: _smallButtonPadding,
                        minWidth: 64,
                        onPressed: widget.onSelect,
                        child: const Text('设为活动'),
                      ),
                    SkyButton(
                      key: ValueKey('sky-profile-update-${profile.id}'),
                      padding: _smallButtonPadding,
                      minWidth: 64,
                      onPressed: widget.onUpdate,
                      child: Text(profile.updating ? '更新中' : '更新'),
                    ),
                    SkyButton(
                      key: ValueKey('sky-profile-yaml-${profile.id}'),
                      padding: _smallButtonPadding,
                      minWidth: 64,
                      onPressed: widget.onPreview,
                      child: const Text('查看 YAML'),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapUp: profile.updating
          ? null
          : (details) => widget.onContextMenu(details.globalPosition),
      child: card,
    );
  }
}

Map<String, Object?> _profileStamp(SkyProfileItem p) => {
  'type': p.type, 'name': p.name, 'url': p.url,
  'updated': p.updated, 'ageEncrypted': p.ageEncrypted,
};

typedef _ProfileDetail = ({String name, String type, String url,
  bool autoUpdate, int? minutes, String? secret, Object? version});

_ProfileDetail? _decodeDetail(Object? raw, SkyProfileItem profile) {
  if (raw is! Map || raw.containsKey('error') ||
      (raw.containsKey('id') && raw['id'] != profile.id)) {
    return null;
  }
  final name = raw['name'];
  final type = raw['type'];
  final url = raw['url'];
  final auto = raw['autoUpdate'];
  final minutes = raw['autoUpdateMinutes'];
  final secret = raw['ageSecretKey'];
  final version = raw['version'];
  if (name is! String || type is! String || type != profile.type ||
      (url != null && url is! String) || (auto != null && auto is! bool) ||
      (minutes != null && minutes is! int) || (secret != null && secret is! String) ||
      (version != null && version is! String && version is! int)) {
    return null;
  }
  if (type == 'url' && (url is! String || auto is! bool ||
      (auto && minutes is! int))) {
    return null;
  }
  return (name: name, type: type, url: url is String ? url : '',
    autoUpdate: auto == true, minutes: minutes is int ? minutes : null,
    secret: secret is String ? secret : null, version: version);
}

class _ProfileEditForm extends StatefulWidget {
  const _ProfileEditForm({
    required this.detail,
    required this.onSave,
    required this.close,
  });

  final _ProfileDetail detail;
  final Future<String?> Function(Map<String, Object?> changes) onSave;
  final ValueChanged<bool> close;

  @override
  State<_ProfileEditForm> createState() => _ProfileEditFormState();
}

class _ProfileEditFormState extends State<_ProfileEditForm> {
  late final _name = TextEditingController(text: widget.detail.name);
  late final _url = TextEditingController(text: widget.detail.url);
  late final _minutes = TextEditingController(text: widget.detail.minutes?.toString());
  final _ageSecretKey = TextEditingController();
  bool _clearKey = false;
  late bool _autoUpdate = widget.detail.autoUpdate;
  bool get _isUrl => widget.detail.type == 'url';

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _minutes.dispose();
    _ageSecretKey.dispose();
    super.dispose();
  }

  Future<String?> _submit() async {
    final name = _name.text.trim();
    final url = _url.text.trim();
    final minutes = int.tryParse(_minutes.text.trim());
    if (name.isEmpty) return '请输入配置名称。';
    if (_isUrl && skyProfileSubscriptionUri(url) == null) {
      return '请输入有效的 HTTP 或 HTTPS 订阅链接。';
    }
    if (_isUrl && _autoUpdate && (minutes == null || minutes <= 0)) {
      return '自动更新间隔必须为正整数。';
    }
    final original = widget.detail;
    final key = _ageSecretKey.text.trim();
    return widget.onSave({
      if (name != original.name.trim()) 'name': name,
      if (_isUrl && url != original.url.trim()) 'url': url,
      if (_isUrl && _autoUpdate != original.autoUpdate) 'autoUpdate': _autoUpdate,
      if (_isUrl && _autoUpdate && minutes != original.minutes) 'autoUpdateMinutes': minutes,
      if (_clearKey) 'ageSecretKey': ''
      else if (key.isNotEmpty && key != original.secret) 'ageSecretKey': key,
    });
  }

  Widget _field(String label, String key, TextEditingController controller) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Text(label),
          SkyTextField(
            key: ValueKey(key),
            controller: controller,
            label: label,
          ),
        ],
      );

  @override
  Widget build(BuildContext context) => _ProfileModalAction(
    close: widget.close,
    label: '保存',
    onSubmit: _submit,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        _field('配置名称', 'sky-edit-name', _name),
        if (_isUrl) ...[
          _field('订阅链接', 'sky-edit-url', _url),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('自动更新'),
              SkySwitch(
                label: '自动更新',
                value: _autoUpdate,
                onChanged: (value) => setState(() => _autoUpdate = value),
              ),
            ],
          ),
          if (_autoUpdate) _field('自动更新间隔（分钟）', 'sky-edit-minutes', _minutes),
        ],
        if (!_clearKey)
          _field('替换 Age 私钥（留空保持原值）', 'sky-edit-age-key', _ageSecretKey),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const Text('清除现有 Age 私钥'),
          SkySwitch(label: '清除现有 Age 私钥', value: _clearKey,
            onChanged: (value) => setState(() => _clearKey = value)),
        ]),
      ],
    ),
  );
}

Future<String?> _profileActionError(
  SkyProfilesDispatch dispatch,
  String action,
  Map<String, Object?> args,
  String fallback,
) async {
  final result = await skyRunPageAction(dispatch, action, args, fallback);
  return result.cancelled ? '操作已取消。' : result.error;
}

class _ProfileModalAction extends StatefulWidget {
  const _ProfileModalAction({
    required this.child,
    required this.close,
    required this.label,
    required this.onSubmit,
    this.variant = SkyButtonVariant.primary,
  });

  final Widget child;
  final ValueChanged<bool> close;
  final String label;
  final Future<String?> Function() onSubmit;
  final SkyButtonVariant variant;

  @override
  State<_ProfileModalAction> createState() => _ProfileModalActionState();
}

class _ProfileModalActionState extends State<_ProfileModalAction> {
  String? _error;
  bool _busy = false;

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.onSubmit();
    if (!mounted) return;
    if (error == null) {
      widget.close(true);
    } else {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        ExcludeFocus(
          excluding: _busy,
          child: IgnorePointer(ignoring: _busy, child: widget.child),
        ),
        if (_error case final error?)
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: theme.textStyle(size: 12, color: theme.bad),
            ),
          ),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            SkyButton(
              onPressed: _busy ? null : () => widget.close(false),
              child: const Text('取消'),
            ),
            SkyButton(
              variant: widget.variant,
              onPressed: _busy ? null : () => unawaited(_submit()),
              child: Text(widget.label),
            ),
          ],
        ),
      ],
    );
  }
}

class _ProfileQrPainter extends CustomPainter {
  const _ProfileQrPainter(this.matrix);

  final QrMatrix matrix;

  @override
  void paint(Canvas canvas, Size size) {
    const quietZone = 4;
    final width = size.shortestSide;
    final cell = width / (matrix.size + 2 * quietZone);
    final paint = Paint()
      ..color = const Color(0xff000000)
      ..isAntiAlias = false;
    for (var row = 0; row < matrix.size; row++) {
      for (var col = 0; col < matrix.size; col++) {
        if (!matrix.isDark(row, col)) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            (col + quietZone) * cell,
            (row + quietZone) * cell,
            cell,
            cell,
          ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_ProfileQrPainter oldDelegate) =>
      matrix != oldDelegate.matrix;
}

class _ProfileImport {
  _ProfileImport({required this.onDispatch, required this.canImportFile, required this.notify});

  final ValueChanged<String> notify;

  final SkyProfilesDispatch onDispatch;
  final bool canImportFile;
  final _name = TextEditingController();
  final _url = TextEditingController();
  final _status = ValueNotifier<(bool, String)>((false, ''));
  bool _closed = false;

  Future<void> show(BuildContext context) async {
    try {
      await showSkyModal<void>(
        context: context,
        title: '导入订阅配置',
        subtitle: '输入订阅链接或选择本地 YAML。',
        bodyBuilder: (context, close) => _body(SkyTheme.of(context), close),
        footerBuilder: (_, close) => _footer(close),
      );
    } finally {
      _closed = true;
      _name.dispose();
      _url.dispose();
      _status.dispose();
    }
  }

  void _submit(VoidCallback close) {
    if (_status.value.$1) return;
    final url = _url.text.trim();
    if (skyProfileSubscriptionUri(url) == null) {
      _status.value = (false, '请输入有效的 HTTP 或 HTTPS 订阅链接。');
      return;
    }
    unawaited(
      _run('profileImportUrl', {'name': _name.text.trim(), 'url': url}, close),
    );
  }

  Future<void> _run(
    String action,
    Map<String, Object?> args,
    VoidCallback close,
  ) async {
    if (_status.value.$1) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _status.value = (true, '导入中，关闭窗口后将在后台继续。');
    final result = await skyRunPageAction(onDispatch, action, args,
        action == 'profileImportUrl' ? '订阅导入失败，请检查链接或网络。' : '本地配置导入失败，请检查文件。');
    final message = result.cancelled ? '导入已取消。' : result.error;
    if (_closed) {
      notify(message ?? '已导入配置');
    } else if (message != null) {
      _status.value = (false, message);
    } else {
      notify('已导入配置');
      close();
    }
  }

  Widget _body(SkyThemeData theme, VoidCallback close) =>
      ValueListenableBuilder(
        valueListenable: _status,
        builder: (context, status, _) => ExcludeFocus(
          excluding: status.$1,
          child: IgnorePointer(ignoring: status.$1, child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            _field(
              theme,
              '配置名称',
              SkyTextField(
                key: const ValueKey('sky-import-name'),
                controller: _name,
                label: '配置名称',
                placeholder: '例如：DMIT 备用',
              ),
            ),
            _field(
              theme,
              '订阅链接',
              SkyTextField(
                key: const ValueKey('sky-import-url'),
                controller: _url,
                label: '订阅链接',
                placeholder: 'https://...',
              ),
            ),
            _field(
              theme,
              '本地 YAML',
              SkyButton(
                key: const ValueKey('sky-import-file-btn'),
                onPressed: canImportFile && !status.$1
                    ? () =>
                          unawaited(_run('profileImportFile', const {}, close))
                    : null,
                child: const Text('选择本地文件'),
              ),
            ),
            if (status.$2.isNotEmpty)
              Semantics(
                liveRegion: true,
                child: Text(
                  status.$2,
                  key: const ValueKey('sky-import-error'),
                  style: theme.textStyle(size: 12, color: theme.bad),
                ),
              ),
          ],
        )),
        ),
      );

  Widget _field(SkyThemeData theme, String label, Widget child) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 6,
    children: [
      Text(
        label,
        style: theme.textStyle(size: 13, weight: 500, color: theme.ink2),
      ),
      child,
    ],
  );

  Widget _footer(VoidCallback close) => ValueListenableBuilder(
    valueListenable: _status,
    builder: (context, status, _) => Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 8,
      children: [
        SkyButton(onPressed: close, child: Text(status.$1 ? '后台继续' : '取消')),
        SkyButton(
          key: const ValueKey('sky-import-submit'),
          variant: SkyButtonVariant.primary,
          onPressed: status.$1 ? null : () => _submit(close),
          child: const Text('导入'),
        ),
      ],
    ),
  );
}

const _yamlQuoted = r""""(?:\\.|[^"\\])*"|'(?:''|[^'])*'""";
final _yamlSyntax = RegExp(
  [
    r'(?<comment>(?<!\S)#.*)',
    r'(?<dash>(?<=^\s*)-(?=\s|$))',
    r'(?<key>(?<=^\s*(?:-\s+)?|[{,]\s*)(?:' +
        _yamlQuoted +
        r'''|[^\s"'#{}\[\],:][^#{}\[\],:]*?)(?=:(?:\s|[\[\]{},]|$)))''',
    r'(?<literal>(?<![^\s\[\]{},:])(?:true|false|null|~)(?=\s*(?:[\[\]{},#]|$)))',
    r'(?<number>(?<![^\s\[\]{},:])[+-]?(?:0x[\da-f]+|0o[0-7]+|(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?)(?=\s*(?:[\[\]{},#]|$)))',
    r'(?<string>' +
        _yamlQuoted +
        r'''|(?<=[:\-]\s+|[\[{,]\s*)[^\s"'#{}\[\],][^#{}\[\],]*)''',
  ].join('|'),
  caseSensitive: false,
);

typedef _YamlHit = ({int line, int start, int end, int index});
typedef _YamlToken = ({int start, int end, String kind});

class _YamlDrawer extends StatefulWidget {
  const _YamlDrawer({
    required this.title,
    required this.yaml,
    required this.hostContext,
    required this.onClose,
  });

  final String title;
  final String yaml;
  final BuildContext hostContext;
  final VoidCallback onClose;

  @override
  State<_YamlDrawer> createState() => _YamlDrawerState();
}

class _YamlDrawerState extends State<_YamlDrawer> {
  final _query = TextEditingController();
  final _vertical = ScrollController();
  final _horizontal = ScrollController();
  final _tokens = <int, List<_YamlToken>>{};
  final _lines = <String>[];
  late final _breaks = RegExp(r'\r\n?|\n').allMatches(widget.yaml).iterator;
  int _lineStart = 0;
  bool _indexed = false;
  Timer? _indexTimer;
  Timer? _debounce;
  int _generation = 0;
  bool _truncated = false;
  bool _widthScheduled = false;
  double _requestedWidth = 0;
  static const _hitLimit = 1000;

  @override
  void initState() {
    super.initState();
    _indexBatch();
  }

  void _indexBatch() {
    for (var i = 0; i < 512; i++) {
      if (!_breaks.moveNext()) {
        if (widget.yaml.isNotEmpty) _lines.add(widget.yaml.substring(_lineStart));
        _indexed = true;
        if (_query.text.isNotEmpty) _search(_query.text);
        return;
      }
      final boundary = _breaks.current;
      _lines.add(widget.yaml.substring(_lineStart, boundary.start));
      _lineStart = boundary.end;
    }
    _indexTimer = Timer(const Duration(milliseconds: 1), () {
      if (!mounted) return;
      _indexBatch();
      setState(() {});
    });
  }
  List<_YamlHit> _hits = [];
  Map<int, List<_YamlHit>> _hitsByLine = {};
  int _current = -1;
  late TextStyle _yamlStyle;
  TextScaler? _textScaler;
  double _rowHeight = 21;
  double _gutterWidth = 0;
  double _codeWidth = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _yamlStyle = SkyTheme.of(context).monoTextStyle(height: 1.75);
    final scaler = MediaQuery.textScalerOf(context);
    if (scaler == _textScaler || _lines.isEmpty) return;
    _textScaler = scaler;
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    );
    painter.text = TextSpan(text: '000000', style: _yamlStyle);
    painter.layout();
    _rowHeight = painter.height;
    _gutterWidth = painter.width + 12;
    _requestedWidth = _codeWidth = 0;
    _tokens.clear();
    painter.dispose();
  }

  void _measureVisible(String line) {
    final painter = TextPainter(text: TextSpan(text: line, style: _yamlStyle),
      textDirection: TextDirection.ltr, textScaler: _textScaler!)..layout();
    _requestedWidth = math.max(_requestedWidth, painter.width);
    painter.dispose();
    if (_widthScheduled || _requestedWidth <= _codeWidth) return;
    _widthScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _widthScheduled = false;
      if (mounted && _requestedWidth > _codeWidth) {
        setState(() => _codeWidth = _requestedWidth);
      }
    });
  }

  @override
  void dispose() {
    _indexTimer?.cancel();
    _debounce?.cancel();
    _generation++;
    _query.dispose();
    _horizontal.dispose();
    _vertical.dispose();
    super.dispose();
  }

  void _search(String value) {
    final generation = ++_generation;
    _debounce?.cancel();
    setState(() {
      _hits = []; _hitsByLine = {}; _current = -1; _truncated = false;
    });
    if (value.isEmpty || !_indexed) return;
    if (widget.yaml.length < 32768) {
      unawaited(_scan(value, generation));
    } else {
      _debounce = Timer(const Duration(milliseconds: 160), () => unawaited(_scan(value, generation)));
    }
  }

  Future<void> _scan(String value, int generation) async {
    final hits = <_YamlHit>[];
    final grouped = <int, List<_YamlHit>>{};
    var truncated = false;
    {
      final query = RegExp(
        RegExp.escape(value),
        caseSensitive: false,
        unicode: true,
      );
      final budget = Stopwatch()..start();
      scan: for (var line = 0; line < _lines.length; line++) {
        if (budget.elapsedMilliseconds >= 4) {
          await Future<void>.delayed(Duration.zero);
          if (!mounted || generation != _generation) return;
          budget.reset();
        }
        for (final match in query.allMatches(_lines[line])) {
          if (hits.length == _hitLimit) { truncated = true; break scan; }
          final hit = (
            line: line,
            start: match.start,
            end: match.end,
            index: hits.length,
          );
          hits.add(hit);
          (grouped[line] ??= []).add(hit);
        }
      }
    }
    setState(() {
      _truncated = truncated;
      _hits = hits;
      _hitsByLine = grouped;
      _current = hits.isEmpty ? -1 : 0;
    });
    _scrollToCurrent();
  }

  void _move(int step) {
    if (_hits.isEmpty) return;
    setState(() => _current = (_current + step) % _hits.length);
    _scrollToCurrent();
  }

  void _scrollToCurrent() {
    if (_current < 0 || !_vertical.hasClients || !_horizontal.hasClients) {
      return;
    }
    final hit = _hits[_current];
    final vertical = _vertical.position;
    final target =
        12 +
        hit.line * _rowHeight -
        (vertical.viewportDimension - _rowHeight) / 2;
    _vertical.jumpTo(target.clamp(0.0, vertical.maxScrollExtent));

    final horizontal = _horizontal.position;
    final painter = TextPainter(
      text: TextSpan(text: _lines[hit.line], style: _yamlStyle),
      textDirection: TextDirection.ltr,
      textScaler: _textScaler!,
    )..layout();
    if (painter.width > _codeWidth) {
      _requestedWidth = math.max(_requestedWidth, painter.width);
      painter.dispose();
      setState(() => _codeWidth = _requestedWidth);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToCurrent();
      });
      return;
    }
    final start =
        12 +
        _gutterWidth +
        painter
            .getOffsetForCaret(TextPosition(offset: hit.start), Rect.zero)
            .dx;
    final end =
        12 +
        _gutterWidth +
        painter.getOffsetForCaret(TextPosition(offset: hit.end), Rect.zero).dx;
    painter.dispose();
    if (start < horizontal.pixels) {
      _horizontal.jumpTo(start);
    } else if (end > horizontal.pixels + horizontal.viewportDimension) {
      final left = math.min(start, end - horizontal.viewportDimension);
      _horizontal.jumpTo(left.clamp(0.0, horizontal.maxScrollExtent));
    }
  }

  Future<void> _copy() async {
    var message = '已复制 YAML';
    try {
      await Clipboard.setData(ClipboardData(text: widget.yaml));
    } catch (_) {
      message = '复制失败，可选中文本后手动复制';
    }
    if (mounted && widget.hostContext.mounted) {
      SkyToastOverlay.show(widget.hostContext, message);
    }
  }

  List<TextSpan> _highlight(int index, SkyThemeData theme) {
    final line = _lines[index];
    if (!_tokens.containsKey(index)) {
      _measureVisible(line);
      if (_tokens.length >= 256) _tokens.remove(_tokens.keys.first);
    }
    final tokens = _tokens.putIfAbsent(
      index,
      () => [
        for (final match in _yamlSyntax.allMatches(line))
          (
            start: match.start,
            end: match.end,
            kind: match.groupNames.firstWhere(
              (name) => match.namedGroup(name) != null,
            ),
          ),
      ],
    );
    final hits = _hitsByLine[index] ?? const <_YamlHit>[];
    final spans = <TextSpan>[];
    var offset = 0;
    var tokenIndex = 0;
    var hitIndex = 0;
    while (offset < line.length) {
      final token = tokenIndex < tokens.length ? tokens[tokenIndex] : null;
      final hit = hitIndex < hits.length ? hits[hitIndex] : null;
      final inToken = token != null && offset >= token.start;
      final inHit = hit != null && offset >= hit.start;
      final end = math.min(
        inToken ? token.end : token?.start ?? line.length,
        inHit ? hit.end : hit?.start ?? line.length,
      );
      final current = inHit && hit.index == _current;
      final ink = current
          ? theme.accentFg
          : switch (inToken ? token.kind : null) {
              'comment' => theme.ink3,
              'dash' => theme.ink2,
              'key' => theme.accentInk,
              'literal' || 'number' => theme.warn,
              'string' => theme.yamlStringInk,
              _ => theme.ink,
            };
      spans.add(
        TextSpan(
          text: line.substring(offset, end),
          style: TextStyle(
            color: ink,
            backgroundColor: current
                ? theme.accent
                : inHit
                ? theme.warnBg
                : null,
          ),
        ),
      );
      offset = end;
      if (offset == token?.end) tokenIndex++;
      if (offset == hit?.end) hitIndex++;
    }
    return spans;
  }

  Widget _code(SkyThemeData theme) => DecoratedBox(
    key: const ValueKey('sky-yaml-code'),
    decoration: ShapeDecoration(
      color: theme.panelHover,
      shape: RoundedSuperellipseBorder(
        borderRadius: const BorderRadius.all(
          Radius.circular(SkyThemeData.radiusSm),
        ),
        side: BorderSide(color: theme.line),
      ),
    ),
    child: ClipRSuperellipse(
      borderRadius: const BorderRadius.all(
        Radius.circular(SkyThemeData.radiusSm),
      ),
      child: _lines.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                '配置内容为空',
                style: theme.textStyle(size: 12, color: theme.ink3),
              ),
            )
          : SelectableRegion(
              selectionControls: emptyTextSelectionControls,
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  controller: _horizontal,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: math.max(
                      constraints.maxWidth,
                      _codeWidth + _gutterWidth + 25,
                    ),
                    child: PrismListView(
                      controller: _vertical,
                      padding: const EdgeInsets.all(12),
                      itemCount: _lines.length,
                      itemExtent: _rowHeight,
                      itemBuilder: (context, index) => Row(
                        textDirection: TextDirection.ltr,
                        children: [
                          SizedBox(
                            width: _gutterWidth,
                            child: Padding(
                              padding: const EdgeInsets.only(right: 12),
                              child: SelectionContainer.disabled(
                                child: Text(
                                  '${index + 1}',
                                  textAlign: TextAlign.right,
                                  style: _yamlStyle.copyWith(color: theme.ink3),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text.rich(
                              TextSpan(children: _highlight(index, theme)),
                              textDirection: TextDirection.ltr,
                              style: _yamlStyle,
                              softWrap: false,
                              maxLines: 1,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final muted = theme.textStyle(size: 12, color: theme.ink3);
    final count = _hits.length;
    final edge = (MediaQuery.sizeOf(context).width * .03).clamp(12.0, 22.0);
    return Padding(
      padding: EdgeInsets.all(edge),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 10,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      widget.title,
                      style: theme.textStyle(size: 17, weight: 700),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SkyChip(tone: SkyChipTone.accent, label: 'YAML'),
                    SkyChip(label: '${_lines.length} 行'),
                  ],
                ),
              ),
              SkyButton(
                key: const ValueKey('sky-yaml-copy'),
                icon: const SkyIcon(SkyIcons.copy, size: 14),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                onPressed: widget.yaml.isEmpty
                    ? null
                    : () => unawaited(_copy()),
                child: const Text('复制'),
              ),
              SkyIconButton(
                key: const ValueKey('sky-yaml-close'),
                icon: const SkyIcon(SkyIcons.x),
                label: '关闭 YAML 抽屉',
                onPressed: widget.onClose,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text('当前配置文件内容', style: muted),
          const SizedBox(height: 14),
          Row(
            spacing: 6,
            children: [
              Expanded(
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.enter): () =>
                        _move(1),
                    const SingleActivator(
                      LogicalKeyboardKey.enter,
                      shift: true,
                    ): () =>
                        _move(-1),
                  },
                  child: SkyTextField(
                    key: const ValueKey('sky-yaml-search'),
                    controller: _query,
                    placeholder: '搜索 YAML',
                    label: '搜索 YAML',
                    prefix: SkyIcon(
                      SkyIcons.search,
                      size: 15,
                      color: theme.ink3,
                    ),
                    onChanged: _search,
                  ),
                ),
              ),
              Semantics(
                liveRegion: true,
                child: Text(
                  _truncated ? '${_current + 1} / 前 $count 处' : '${_current + 1} / $count',
                  key: const ValueKey('sky-yaml-matches'),
                  textAlign: TextAlign.center,
                  style: theme.textStyle(
                    size: 12,
                    color: theme.ink3,
                    tabularFigures: true,
                  ),
                ),
              ),
              SkyIconButton(
                key: const ValueKey('sky-yaml-prev'),
                icon: const SkyIcon(SkyIcons.arrowUp, size: 14),
                label: '上一处',
                onPressed: count == 0 ? null : () => _move(-1),
              ),
              SkyIconButton(
                key: const ValueKey('sky-yaml-next'),
                icon: const SkyIcon(SkyIcons.arrowDown, size: 14),
                label: '下一处',
                onPressed: count == 0 ? null : () => _move(1),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(child: _code(theme)),
        ],
      ),
    );
  }
}
