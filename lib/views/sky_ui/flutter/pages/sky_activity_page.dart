import 'dart:async';
import 'dart:math' as math;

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
import '../widgets/sky_segmented.dart';

typedef SkyActivityDispatch =
    FutureOr<Object?> Function(String action, Map<String, Object?> args);

const _tabs = {'live': '实时连接', 'history': '连接历史', 'dns': 'DNS 查询'};
const _kinds = {
  'all': '全部',
  'proxy': '代理',
  'direct': '直连',
  'wg': '隧道',
  'reject': '拦截',
};

class SkyActivityPage extends StatefulWidget {
  const SkyActivityPage({
    super.key,
    required this.snapshot,
    required this.onDispatch,
    this.onTabChanged,
    this.onLogVisibility,
  });

  final SkySnapshotData snapshot;
  final SkyActivityDispatch onDispatch;
  final ValueChanged<String>? onTabChanged;
  final ValueChanged<bool>? onLogVisibility;

  @override
  State<SkyActivityPage> createState() => _SkyActivityPageState();
}

class _SkyActivityPageState extends State<SkyActivityPage> {
  final _search = TextEditingController();
  final _pending = <String>{};
  late final ValueNotifier<SkySnapshotData> _snapshot;
  List<SkyConnectionItem>? _pausedConnections;
  String _tab = 'live';
  String _kind = 'all';
  bool get _paused => _pausedConnections != null;
  bool _closingAll = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _snapshot = ValueNotifier(widget.snapshot);
  }

  @override
  void didUpdateWidget(covariant SkyActivityPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _snapshot.value = widget.snapshot;
    });
  }

  @override
  void dispose() {
    _search.dispose();
    _snapshot.dispose();
    super.dispose();
  }

  Future<String?> _dispatch(String action, Map<String, Object?> args) async {
    try {
      final result = await widget.onDispatch(action, args);
      if (result case {'error': final String message} when message.isNotEmpty) {
        return message;
      }
      if (result == false || (result is Map && result.containsKey('error'))) {
        return '操作失败，请重试。';
      }
      return null;
    } catch (_) {
      return '操作失败，请重试。';
    }
  }

  bool _canDisconnect(SkySnapshotData snapshot, String? id) {
    if (_closingAll) return false;
    if (id == null) {
      return _pending.isEmpty && snapshot.actions.contains('closeAll') && snapshot.conns.isNotEmpty;
    }
    return snapshot.actions.contains('closeConn') &&
        !_pending.contains(id) &&
        snapshot.conns.any((item) => item.id == id);
  }

  Future<String?> _disconnect(String? id, {bool fromRow = false}) async {
    if (!mounted || !_canDisconnect(widget.snapshot, id)) {
      return '连接状态已更新。';
    }
    setState(() {
      _error = null;
      if (id == null) {
        _closingAll = true;
      } else {
        _pending.add(id);
      }
    });
    final failure = id == null
        ? await _dispatch('closeAll', {})
        : await _dispatch('closeConn', {'id': id});
    if (mounted) {
      setState(() {
        if (id == null) {
          _closingAll = false;
        } else {
          _pending.remove(id);
        }
        if (fromRow) _error = failure;
      });
    }
    return failure;
  }

  Widget _disconnectFooter(VoidCallback close, {String? id}) =>
      ValueListenableBuilder<SkySnapshotData>(
        valueListenable: _snapshot,
        builder: (_, latest, _) => _DisconnectActions(
          closeLabel: id == null ? '取消' : '关闭',
          actionLabel: id == null ? '断开全部' : '断开连接',
          onClose: close,
          onDisconnect: _canDisconnect(latest, id)
              ? () => _disconnect(id)
              : null,
        ),
      );

  void _confirmCloseAll() {
    unawaited(
      showSkyModal<void>(
        context: context,
        title: '断开全部连接',
        bodyBuilder: (context, _) =>
            Text('确定要断开所有实时连接吗？', style: SkyTheme.of(context).textStyle()),
        footerBuilder: (_, close) => _disconnectFooter(close),
      ),
    );
  }

  void _connectionDetails(SkyConnectionItem item, bool active) {
    unawaited(
      showSkyModal<void>(
        context: context,
        title: '连接详情',
        bodyBuilder: (context, _) => _details(context, {
          '主机': item.host,
          '进程': item.app,
          '来源': item.src,
          '网络': item.net,
          '规则': item.rule,
          '链路': item.chain,
          '出口节点': item.node,
          '下载总量': fmtBytes(item.down),
          '上传总量': fmtBytes(item.up),
          '下载速率': _rate(item.downRate),
          '上传速率': _rate(item.upRate),
          active ? '持续时间' : '结束时间': item.age,
        }),
        footerBuilder: active
            ? (_, close) => _disconnectFooter(close, id: item.id)
            : null,
      ),
    );
  }

  void _dnsDetails(SkyDnsItem item) {
    unawaited(
      showSkyModal<void>(
        context: context,
        title: 'DNS 查询详情',
        bodyBuilder: (context, _) => _details(context, {
          '域名': item.domain,
          '类型': item.qtype,
          '应答': item.answer,
          '上游服务器': item.server,
          '时间': item.time,
          '延迟': '${item.ms} ms',
        }),
        footerBuilder: (_, close) =>
            SkyButton(onPressed: close, child: const Text('关闭')),
      ),
    );
  }

  Future<void> _openLogs() async {
    widget.onLogVisibility?.call(true);
    try {
      await showSkyLogsDrawer(context, _snapshot);
    } finally {
      if (mounted) widget.onLogVisibility?.call(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final query = _search.text.trim().toLowerCase();
    final connections = _tab == 'dns'
        ? <SkyConnectionItem>[]
        : (_tab == 'live' ? (_pausedConnections ?? widget.snapshot.conns) : widget.snapshot.history).where((
            item,
          ) {
            if (_kind != 'all' && item.kind != _kind) return false;
            if (query.isEmpty) return true;
            final text =
                '${item.host} ${item.app} ${item.rule} ${item.chain} ${item.node} ${item.net} ${item.src}'
                    .toLowerCase();
            return text.contains(query);
          }).toList();
    final dns = _tab != 'dns'
        ? <SkyDnsItem>[]
        : widget.snapshot.dnsList
              .where(
                (item) =>
                    query.isEmpty ||
                    '${item.domain} ${item.qtype} ${item.answer} ${item.server}'
                        .toLowerCase()
                        .contains(query),
              )
              .toList();
    final count = _tab == 'dns' ? dns.length : connections.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        SkyCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              SkySegmentedControl<String>(
                value: _tab,
                options: _tabs,
                onChanged: (value) {
                  setState(() => _tab = value);
                  widget.onTabChanged?.call(value);
                },
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (_tab == 'live')
                    SkyButton(
                      icon: SkyIcon(_paused ? SkyIcons.play : SkyIcons.pause),
                      onPressed: () => setState(() {
                        _pausedConnections = _paused ? null : List.of(widget.snapshot.conns);
                      }),
                      child: Text(_paused ? '继续刷新' : '暂停刷新'),
                    ),
                  if (_tab == 'live' && _paused)
                    const SkyChip(label: '已暂停', tone: SkyChipTone.warn),
                  SkyButton(
                    icon: const SkyIcon(SkyIcons.terminal),
                    onPressed: () => unawaited(_openLogs()),
                    child: const Text('内核日志'),
                  ),
                  if (_tab == 'live')
                    SkyButton(
                      variant: SkyButtonVariant.danger,
                      onPressed: _canDisconnect(widget.snapshot, null)
                          ? _confirmCloseAll
                          : null,
                      child: const Text('断开全部'),
                    ),
                ],
              ),
            ],
          ),
        ),
        SkyCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    Row(
                      spacing: 10,
                      children: [
                        Expanded(
                          child: SkyTextField(
                            key: const ValueKey('sky-activity-search'),
                            controller: _search,
                            placeholder: _tab == 'dns'
                                ? '搜索域名、类型或服务器'
                                : '搜索主机、进程或规则',
                            label: '搜索活动',
                            clearLabel: '清除搜索',
                            prefix: const SkyIcon(SkyIcons.search, size: 16),
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        Text(
                          '共 $count 条',
                          style: theme.textStyle(
                            size: 13,
                            color: theme.ink2,
                            tabularFigures: true,
                          ),
                        ),
                      ],
                    ),
                    if (_tab != 'dns')
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final kind in _kinds.entries)
                            SkyButton(
                              key: ValueKey('sky-activity-kind-${kind.key}'),
                              variant: _kind == kind.key
                                  ? SkyButtonVariant.primary
                                  : SkyButtonVariant.ghost,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              onPressed: () => setState(() => _kind = kind.key),
                              child: Text(kind.value),
                            ),
                        ],
                      ),
                    if (_error != null)
                      Text(
                        _error!,
                        style: theme.textStyle(size: 12, color: theme.bad),
                      ),
                  ],
                ),
              ),
              ColoredBox(color: theme.line, child: const SizedBox(height: 1)),
              if (count == 0)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    '没有匹配的记录',
                    textAlign: TextAlign.center,
                    style: theme.textStyle(size: 13, color: theme.ink3),
                  ),
                )
              else
                LayoutBuilder(
                  builder: (context, constraints) {
                    final narrow = constraints.maxWidth < 700;
                    final height = _tab == 'dns'
                        ? (narrow ? 104.0 : 72.0)
                        : (narrow ? 126.0 : 82.0);
                    final isDns = _tab == 'dns';
                    return SizedBox(
                      height: math.min(count, 8) * height,
                      child: _AnchoredActivityList(
                        key: ValueKey((_tab, query, _kind)),
                        count: count,
                        extent: height,
                        idAt: (index) {
                          if (!isDns) return connections[index].id;
                          final item = dns[index];
                          return (item.time, item.domain, item.qtype, item.answer, item.server, item.ms);
                        },
                        row: (_, index) => isDns
                            ? _dnsRow(theme, dns[index], index, narrow)
                            : _connectionRow(theme, connections[index], narrow),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _connectionRow(
    SkyThemeData theme,
    SkyConnectionItem item,
    bool narrow,
  ) {
    final active = _tab == 'live';
    final color = switch (item.kind) {
      'direct' => theme.good,
      'reject' => theme.bad,
      'wg' => theme.accentInk,
      _ => theme.ink,
    };
    final host = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _line(item.host, theme.textStyle(size: 13, weight: 600)),
        _line(item.app, theme.textStyle(size: 12, color: theme.ink3)),
      ],
    );
    final route = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _line(
          item.chain.isEmpty || item.chain == item.node
              ? item.node
              : '${item.chain} → ${item.node}',
          theme.textStyle(size: 12, color: color, weight: 600),
        ),
        _line(item.rule, theme.textStyle(size: 12, color: theme.ink3)),
      ],
    );
    final traffic = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _line(
          active
              ? '↓ ${_rate(item.downRate)}  ↑ ${_rate(item.upRate)}'
              : '↓ ${fmtBytes(item.down)}  ↑ ${fmtBytes(item.up)}',
          theme.textStyle(size: 12, color: theme.ink2, tabularFigures: true),
        ),
        _line(
          active
              ? '${fmtBytes(item.down)} / ${fmtBytes(item.up)} · ${item.age}'
              : item.age,
          theme.textStyle(size: 12, color: theme.ink3),
        ),
      ],
    );
    return GestureDetector(
      key: ValueKey('sky-connection-${item.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _connectionDetails(item, active),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: theme.line)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            spacing: 8,
            children: [
              Expanded(
                child: narrow
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          Row(
                            spacing: 8,
                            children: [
                              Expanded(child: host),
                              SkyChip(label: item.net),
                            ],
                          ),
                          Row(
                            spacing: 8,
                            children: [
                              Expanded(child: route),
                              Expanded(child: traffic),
                            ],
                          ),
                        ],
                      )
                    : Row(
                        spacing: 12,
                        children: [
                          Expanded(flex: 3, child: host),
                          SkyChip(label: item.net),
                          Expanded(flex: 2, child: route),
                          Expanded(flex: 2, child: traffic),
                        ],
                      ),
              ),
              if (active)
                SkyIconButton(
                  key: ValueKey('sky-disconnect-${item.id}'),
                  icon: const SkyIcon(SkyIcons.x, size: 16),
                  label: '断开连接 ${item.host}',
                  onPressed: _canDisconnect(widget.snapshot, item.id)
                      ? () => _disconnect(item.id, fromRow: true).ignore()
                      : null,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dnsRow(SkyThemeData theme, SkyDnsItem item, int index, bool narrow) {
    final domain = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _line(item.domain, theme.textStyle(size: 13, weight: 600)),
        _line(item.answer, theme.textStyle(size: 12, color: theme.ink3)),
      ],
    );
    final server = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _line(item.server, theme.textStyle(size: 12, color: theme.ink2)),
        _line(
          '${item.time} · ${item.ms} ms',
          theme.textStyle(size: 12, color: theme.ink3),
        ),
      ],
    );
    return GestureDetector(
      key: ValueKey('sky-dns-$index'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _dnsDetails(item),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: theme.line)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: narrow
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    Row(
                      spacing: 8,
                      children: [
                        Expanded(child: domain),
                        SkyChip(label: item.qtype),
                      ],
                    ),
                    server,
                  ],
                )
              : Row(
                  spacing: 12,
                  children: [
                    Expanded(flex: 3, child: domain),
                    SkyChip(label: item.qtype),
                    Expanded(flex: 2, child: server),
                  ],
                ),
        ),
      ),
    );
  }
}

class _AnchoredActivityList extends StatefulWidget {
  const _AnchoredActivityList({super.key, required this.count, required this.extent,
    required this.idAt, required this.row});
  final int count;
  final double extent;
  final Object Function(int) idAt;
  final IndexedWidgetBuilder row;

  @override
  State<_AnchoredActivityList> createState() => _AnchoredActivityListState();
}

class _AnchoredActivityListState extends State<_AnchoredActivityList> {
  final _scroll = ScrollController(keepScrollOffset: false);

  @override
  void didUpdateWidget(covariant _AnchoredActivityList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_scroll.hasClients || _scroll.offset <= 0) return;
    final pixels = _scroll.offset;
    final first = (pixels / oldWidget.extent).floor().clamp(0, oldWidget.count - 1).toInt();
    final anchor = oldWidget.idAt(first);
    if (first < widget.count && widget.idAt(first) == anchor && oldWidget.extent == widget.extent) return;
    final indices = {for (var i = 0; i < widget.count; i++) widget.idAt(i): i};
    double? targetFor(int oldIndex) {
      final index = indices[oldWidget.idAt(oldIndex)];
      if (index == null) return null;
      return index * widget.extent + pixels - oldIndex * oldWidget.extent;
    }
    double? target = targetFor(first);
    for (var n = 1; target == null && (first + n < oldWidget.count || first >= n); n++) {
      if (first + n < oldWidget.count) target = targetFor(first + n);
      if (target == null && first >= n) target = targetFor(first - n);
    }
    final desired = target;
    if (desired == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final pos = _scroll.position;
      final offset = desired.clamp(pos.minScrollExtent, pos.maxScrollExtent).toDouble();
      if (pos.pixels != offset) _scroll.jumpTo(offset);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomScrollView(
    controller: _scroll,
    semanticChildCount: widget.count,
    slivers: [
      SliverFixedExtentList.builder(itemCount: widget.count, itemExtent: widget.extent, itemBuilder: widget.row),
    ],
  );
}

String _rate(int bytes) => '${fmtBytes(bytes)}/s';

Widget _line(String value, TextStyle style) => Text(
  value.isEmpty ? '—' : value,
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
  style: style,
);

Widget _details(BuildContext context, Map<String, String> fields) {
  final theme = SkyTheme.of(context);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      for (final field in fields.entries)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 3,
          children: [
            Text(
              field.key,
              style: theme.textStyle(size: 12, color: theme.ink3),
            ),
            SelectableRegion(
              selectionControls: emptyTextSelectionControls,
              child: Text(
                field.value.isEmpty ? '—' : field.value,
                style: theme.textStyle(size: 13),
              ),
            ),
          ],
        ),
    ],
  );
}

class _DisconnectActions extends StatefulWidget {
  const _DisconnectActions({
    required this.closeLabel,
    required this.actionLabel,
    required this.onClose,
    required this.onDisconnect,
  });

  final String closeLabel;
  final String actionLabel;
  final VoidCallback onClose;
  final Future<String?> Function()? onDisconnect;

  @override
  State<_DisconnectActions> createState() => _DisconnectActionsState();
}

class _DisconnectActionsState extends State<_DisconnectActions> {
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    final disconnect = widget.onDisconnect;
    if (_busy || disconnect == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await disconnect();
    if (!mounted) return;
    if (error == null) {
      widget.onClose();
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
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: 8,
      children: [
        if (_error case final error?)
          Text(error, style: theme.textStyle(color: theme.bad)),
        Wrap(
          spacing: 8,
          children: [
            SkyButton(
              onPressed: _busy ? null : widget.onClose,
              child: Text(widget.closeLabel),
            ),
            SkyButton(
              variant: SkyButtonVariant.danger,
              onPressed: _busy || widget.onDisconnect == null ? null : _submit,
              child: Text(widget.actionLabel),
            ),
          ],
        ),
      ],
    );
  }
}

Future<void> showSkyLogsDrawer(
  BuildContext context,
  ValueNotifier<SkySnapshotData> snapshot,
) async {
  await showSkyDrawer<void>(
    context: context,
    maxWidth: 640,
    builder: (_, close) => _LogsDrawer(snapshot: snapshot, onClose: close),
  );
}

class _LogsDrawer extends StatefulWidget {
  const _LogsDrawer({required this.snapshot, required this.onClose});
  final ValueNotifier<SkySnapshotData> snapshot;
  final VoidCallback onClose;

  @override
  State<_LogsDrawer> createState() => _LogsDrawerState();
}

class _LogsDrawerState extends State<_LogsDrawer> {
  final _search = TextEditingController();
  String _level = 'all';
  SkySnapshotData? _paused;
  SkySnapshotData? _shown;
  final _scroll = ScrollController(keepScrollOffset: false);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_followAtTop);
  }

  void _followAtTop() {
    if (_scroll.hasClients && _scroll.offset <= 0 && !identical(_shown, _paused ?? widget.snapshot.value)) {
      setState(() {});
    }
  }

  int _newCount(SkySnapshotData shown, SkySnapshotData latest) {
    final before = shown.logs;
    final after = latest.logs;
    if (identical(before, after) || after.isEmpty) return 0;
    if (before.isEmpty) return after.length;
    final tail = before.last;
    for (var i = math.min(before.length, after.length) - 1; i >= 0; i--) {
      final item = after[i];
      if (item.time == tail.time && item.level == tail.level && item.msg == tail.msg) {
        return after.length - i - 1;
      }
    }
    return after.length;
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return ValueListenableBuilder<SkySnapshotData>(
      valueListenable: widget.snapshot,
      builder: (context, current, _) {
        final latest = _paused ?? current;
        if (_shown == null || !_scroll.hasClients || _scroll.offset <= 0) _shown = latest;
        final data = _shown!;
        final added = _newCount(data, latest);
        final query = _search.text.trim().toLowerCase();
        final logs = data.logs
            .where(
              (log) =>
                  (_level == 'all' || log.level == _level) &&
                  (query.isEmpty ||
                      '${log.time} ${log.level} ${log.msg}'
                          .toLowerCase()
                          .contains(query)),
            )
            .toList();
        return SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        Text(
                          '内核日志',
                          style: theme.textStyle(size: 16, weight: 700),
                        ),
                        if (added == 0)
                          SkyChip(label: '${logs.length}')
                        else
                          SkyButton(
                            onPressed: () {
                              if (_scroll.hasClients) _scroll.jumpTo(0);
                              setState(() => _shown = latest);
                            },
                            child: Text('有 $added 条新日志'),
                          ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        SkyButton(
                          icon: SkyIcon(
                            _paused == null ? SkyIcons.pause : SkyIcons.play,
                          ),
                          onPressed: () => setState(
                            () => _paused = _paused == null ? data : null,
                          ),
                          child: Text(_paused == null ? '暂停刷新' : '继续刷新'),
                        ),
                        SkyIconButton(
                          icon: const SkyIcon(SkyIcons.x),
                          label: '关闭日志',
                          onPressed: widget.onClose,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    SkyTextField(
                      key: const ValueKey('sky-logs-search'),
                      controller: _search,
                      placeholder: '搜索日志',
                      label: '搜索日志',
                      clearLabel: '清除搜索',
                      prefix: const SkyIcon(SkyIcons.search, size: 16),
                      onChanged: (_) => setState(() {}),
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final level in const {
                          'all': '全部',
                          'error': 'error',
                          'warn': 'warn',
                          'info': 'info',
                          'debug': 'debug',
                        }.entries)
                          SkyButton(
                            key: ValueKey('sky-logs-level-${level.key}'),
                            variant: _level == level.key
                                ? SkyButtonVariant.primary
                                : SkyButtonVariant.ghost,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            onPressed: () => setState(() => _level = level.key),
                            child: Text(level.value),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                  ],
                ),
              ),
              ColoredBox(color: theme.line, child: const SizedBox(height: 1)),
              if (!current.openLogs)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Text(
                    '日志记录未开启，请在设置中开启内核日志。',
                    style: theme.textStyle(size: 12, color: theme.ink3),
                  ),
                ),
              Expanded(
                child: logs.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            '没有匹配的日志',
                            textAlign: TextAlign.center,
                            style: theme.textStyle(color: theme.ink3),
                          ),
                        ),
                      )
                    : PrismListView(
                        controller: _scroll,
                        itemCount: logs.length,
                        itemBuilder: (context, index) {
                          final log = logs[logs.length - 1 - index];
                          final color = switch (log.level) {
                            'error' => theme.bad,
                            'warn' => theme.warn,
                            'info' => theme.accentInk,
                            _ => theme.ink3,
                          };
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 6,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 8,
                              children: [
                                DecoratedBox(
                                  decoration: ShapeDecoration(
                                    color: color.withValues(alpha: .12),
                                    shape: const RoundedSuperellipseBorder(
                                      borderRadius: BorderRadius.all(
                                        Radius.circular(SkyThemeData.radiusSm),
                                      ),
                                    ),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    child: Text(
                                      log.level,
                                      style: theme.monoTextStyle(color: color),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: SelectableRegion(
                                    selectionControls:
                                        emptyTextSelectionControls,
                                    child: Text(
                                      '${log.time}  ${log.msg}',
                                      style: theme.monoTextStyle(
                                        color: theme.ink2,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
