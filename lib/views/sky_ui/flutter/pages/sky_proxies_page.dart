import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../models/sky_snapshot.dart';
import '../tokens/sky_theme.dart';
import '../widgets/sky_button.dart';
import '../widgets/sky_card.dart';
import '../widgets/sky_chip.dart';
import '../widgets/sky_icons.dart';

typedef SkyProxiesDispatch =
    void Function(String action, Map<String, Object?> args);

const _cardRadius = BorderRadius.all(Radius.circular(22));
const _pillRadius = BorderRadius.all(Radius.circular(999));

class SkyProxiesPage extends StatelessWidget {
  const SkyProxiesPage({
    super.key,
    required this.snapshot,
    required this.onDispatch,
  });

  final SkySnapshotData snapshot;
  final SkyProxiesDispatch onDispatch;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final group = activeProxyGroup(snapshot);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1104),
        child: _PinnedExitColumn(
          children: [
            _exitBar(context, theme),
            if (group == null)
              const Padding(
                padding: EdgeInsets.only(top: 18),
                child: SkyCard(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 32),
                  child: Center(
                    child: SkyCardHeader(
                      title: '暂无策略组',
                      subtitle: '请先导入并启用配置文件',
                    ),
                  ),
                ),
              )
            else ...[
              Padding(
                padding: const EdgeInsets.only(top: 18, bottom: 26),
                child: _grid(
                  count: snapshot.groups.length,
                  minWidth: 118,
                  gap: 8,
                  fit: true,
                  item: (index) =>
                      _groupTile(theme, snapshot.groups[index], group.name),
                ),
              ),
              _groupSection(theme, group),
            ],
          ],
        ),
      ),
    );
  }

  Widget _exitBar(BuildContext context, SkyThemeData theme) {
    final exit = currentExit(snapshot);
    final dim = theme.textStyle(size: 13, color: theme.ink3);
    final detailParts = exit.detail.split(' · ');
    final shortDetail = detailParts.length > 1
        ? detailParts.last.trim()
        : exit.detail;
    final summary = Text.rich(
      TextSpan(
        style: dim,
        children: [
          TextSpan(
            text: exit.name,
            style: theme.textStyle(size: 14, weight: 700),
          ),
          if (shortDetail.isNotEmpty) ...[
            const WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: SizedBox(width: 10),
            ),
            TextSpan(text: shortDetail),
          ],
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    final fullSummary = exit.detail.isEmpty
        ? exit.name
        : '${exit.name}\n${exit.detail}';
    final copy = Wrap(
      spacing: 10,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SkyChip(label: exit.mode, tone: SkyChipTone.accent),
        if (Overlay.maybeOf(context) != null)
          RawTooltip(
            semanticsTooltip: fullSummary,
            hoverDelay: const Duration(milliseconds: 500),
            triggerMode: TooltipTriggerMode.longPress,
            tooltipBuilder: (context, animation) => IgnorePointer(
              child: FadeTransition(
                opacity: animation,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 400),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: ShapeDecoration(
                    color: theme.panel,
                    shadows: theme.shadowCard,
                    shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(fullSummary, style: theme.textStyle(size: 13)),
                ),
              ),
            ),
            child: summary,
          )
        else
          Semantics(tooltip: fullSummary, child: summary),
      ],
    );
    final control = _exitIp(theme, exit.ip);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: ShapeDecoration(
        shadows: theme.shadowCard,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.alphaBlend(theme.glassSpecularTop, theme.glassSurface),
            theme.glassSurface,
          ],
        ),
        shape: RoundedSuperellipseBorder(
          borderRadius: _cardRadius,
          side: BorderSide(color: theme.glassBorder),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth < 320
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [copy, const SizedBox(height: 8), control],
              )
            : Row(
                children: [
                  Expanded(child: copy),
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * 0.45,
                    ),
                    child: control,
                  ),
                ],
              ),
      ),
    );
  }

  Widget _exitIp(SkyThemeData theme, String? ip) {
    final dim = theme.textStyle(size: 13, color: theme.ink3);
    if (!snapshot.running || snapshot.safeMode) return Text('—', style: dim);
    if (ip != null && ip.isNotEmpty) {
      return _ProxyAction(
        key: const ValueKey('sky-proxies-exit-ip'),
        selected: snapshot.hideIp,
        tooltip: snapshot.hideIp ? '显示出口 IP' : '隐藏出口 IP',
        onTap: () => onDispatch('settings', {
          'key': 'hideIp',
          'value': !snapshot.hideIp,
        }),
        builder: (hovered, focused) => Container(
          constraints: const BoxConstraints(minHeight: 30),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: ShapeDecoration(
            color: hovered || focused ? theme.proxySelectionBg : null,
            shape: const RoundedSuperellipseBorder(borderRadius: _pillRadius),
          ),
          child: Align(
            widthFactor: 1,
            child: Text(
              snapshot.hideIp ? '•••••' : ip,
              style: theme.textStyle(
                size: 15,
                weight: 700,
                color: hovered || focused ? theme.accentInk : theme.ink,
                tabularFigures: true,
              ),
            ),
          ),
        ),
      );
    }
    if (snapshot.exitPhase != SkyExitPhase.failed) {
      return Text('查询中…', style: dim);
    }
    return Wrap(
      spacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('查询失败', style: dim),
        _ProxyAction(
          key: const ValueKey('sky-proxies-refresh-exit'),
          onTap: () => onDispatch('refreshExit', const {}),
          builder: (hovered, focused) => Text(
            '重试',
            style: theme
                .textStyle(size: 14, weight: 600, color: theme.accentInk)
                .copyWith(
                  decoration: hovered || focused
                      ? TextDecoration.underline
                      : null,
                ),
          ),
        ),
      ],
    );
  }

  Widget _groupTile(
    SkyThemeData theme,
    SkyProxyGroup group,
    String activeName,
  ) {
    final active = group.name == activeName;
    return _ProxyAction(
      key: ValueKey('sky-proxy-group-${group.name}'),
      selected: active,
      onTap: () => onDispatch('selectGroup', {'group': group.name}),
      builder: (hovered, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: ShapeDecoration(
          color: active || hovered || focused ? theme.proxySelectionBg : theme.panel,
          shape: RoundedSuperellipseBorder(
            borderRadius: _cardRadius,
            side: BorderSide(
              color: active || hovered || focused
                  ? theme.proxySelectionLine
                  : theme.line,
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    group.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textStyle(
                      size: 14,
                      weight: 700,
                      color: active ? theme.accentInk : theme.ink,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  '${group.all.length}',
                  semanticsLabel: '${group.all.length} 个节点',
                  style: theme.textStyle(
                    size: 12,
                    weight: 600,
                    color: theme.ink3,
                    tabularFigures: true,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              group.now ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textStyle(size: 12, color: theme.ink3),
            ),
          ],
        ),
      ),
    );
  }

  Widget _groupSection(SkyThemeData theme, SkyProxyGroup group) {
    final canSelect = group.type == 'Selector';
    final measuredNodes = [
      for (final node in group.all) resolveMeasuredNode(snapshot, node),
    ];
    final measuring =
        group.all.any((node) => node.testing) ||
        measuredNodes.any((node) => node.testing);
    final best = canSelect && !measuring
        ? lowestDelayNode(snapshot, group)
        : null;
    final favorites = snapshot.favorites.toSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    group.name,
                    style: theme.textStyle(size: 20, weight: 700, height: 1.35),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    canSelect
                        ? 'Selector · 手动选择'
                        : '${group.type.isEmpty ? 'URLTest' : group.type} · 自动优选',
                    style: theme.textStyle(size: 13, color: theme.ink3),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SkyButton(
                    key: const ValueKey('sky-proxies-test-group'),
                    icon: const SkyIcon(SkyIcons.bolt, size: 15),
                    onPressed: measuring
                        ? null
                        : () => onDispatch('testGroup', {'group': group.name}),
                    child: Text(measuring ? '测速中' : '组内测速'),
                  ),
                  if (canSelect)
                    SkyButton(
                      key: const ValueKey('sky-proxies-auto-best'),
                      variant: SkyButtonVariant.primary,
                      icon: const SkyIcon(SkyIcons.check, size: 15),
                      onPressed: best == null
                          ? null
                          : () => onDispatch('selectNode', {
                              'group': group.name,
                              'node': best.name,
                            }),
                      child: const Text('选择最低延迟'),
                    ),
                ],
              ),
            ],
          ),
        ),
        _grid(
          count: group.all.length,
          minWidth: 240,
          gap: 12,
          item: (index) {
            final node = group.all[index];
            final args = {'group': group.name, 'node': node.name};
            return _NodeTile(
              key: ValueKey('sky-proxy-node-${node.name}'),
              node: node,
              selected: group.now == node.name,
              measured: measuredNodes[index],
              favorited: favorites.contains(node.name),
              onSelect: canSelect ? () => onDispatch('selectNode', args) : null,
              onFavorite: () => onDispatch('favoriteNode', args),
            );
          },
        ),
      ],
    );
  }
}

class _PinnedExitColumn extends Column {
  const _PinnedExitColumn({required super.children})
    : super(crossAxisAlignment: CrossAxisAlignment.stretch);

  @override
  RenderFlex createRenderObject(BuildContext context) => _RenderPinnedExit(
    getEffectiveTextDirection(context),
    Scrollable.maybeOf(context, axis: Axis.vertical)?.position,
  );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPinnedExit renderObject,
  ) {
    super.updateRenderObject(context, renderObject);
    renderObject.position = Scrollable.maybeOf(
      context,
      axis: Axis.vertical,
    )?.position;
  }
}

class _RenderPinnedExit extends RenderFlex {
  _RenderPinnedExit(TextDirection? textDirection, this._position)
    : super(
        direction: Axis.vertical,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        textDirection: textDirection,
      );

  ScrollPosition? _position;

  set position(ScrollPosition? value) {
    if (_position == value) return;
    if (attached) _position?.removeListener(_scrollChanged);
    _position = value;
    if (attached) _position?.addListener(_scrollChanged);
    _scrollChanged();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _position?.addListener(_scrollChanged);
  }

  @override
  void detach() {
    _position?.removeListener(_scrollChanged);
    super.detach();
  }

  void _scrollChanged() {
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  double get _pinOffset {
    final position = _position;
    if (position == null ||
        !position.hasContentDimensions ||
        position.axisDirection != AxisDirection.down) {
      return 0;
    }
    final viewport = RenderAbstractViewport.maybeOf(this);
    if (viewport == null) return 0;
    final start = viewport.getOffsetToReveal(this, 0).offset;
    return (position.pixels - start).clamp(
      0.0,
      math.max(0.0, size.height - firstChild!.size.height),
    );
  }

  Offset _offsetOf(RenderBox child) =>
      (child.parentData! as FlexParentData).offset;

  @override
  void paint(PaintingContext context, Offset offset) {
    final pin = _pinOffset;
    if (pin == 0) {
      super.paint(context, offset);
      return;
    }
    final header = firstChild!;
    for (
      var child = childAfter(header);
      child != null;
      child = childAfter(child)
    ) {
      context.paintChild(child, offset + _offsetOf(child));
    }
    context.paintChild(header, offset + _offsetOf(header) + Offset(0, pin));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final pin = _pinOffset;
    if (pin == 0) return super.hitTestChildren(result, position: position);
    final header = firstChild!;
    bool hit(RenderBox child, Offset offset) => result.addWithPaintOffset(
      offset: offset,
      position: position,
      hitTest: (result, position) => child.hitTest(result, position: position),
    );
    if (hit(header, _offsetOf(header) + Offset(0, pin))) return true;
    for (
      var child = lastChild;
      child != null && child != header;
      child = childBefore(child)
    ) {
      if (hit(child, _offsetOf(child))) return true;
    }
    return false;
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    super.applyPaintTransform(child, transform);
    if (child == firstChild) transform.translateByDouble(0, _pinOffset, 0, 1);
  }
}

Widget _grid({
  required int count,
  required double minWidth,
  required double gap,
  required Widget Function(int index) item,
  bool fit = false,
}) => LayoutBuilder(
  builder: (context, constraints) {
    if (count == 0) return const SizedBox.shrink();
    final maxCols = math.max(
      1,
      ((constraints.maxWidth + gap) / (minWidth + gap)).floor(),
    );
    final cols = fit ? math.min(count, maxCols) : maxCols;
    return Column(
      children: [
        for (var start = 0; start < count; start += cols) ...[
          if (start != 0) SizedBox(height: gap),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var col = 0; col < cols; col++) ...[
                if (col != 0) SizedBox(width: gap),
                Expanded(
                  child: start + col < count
                      ? item(start + col)
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  },
);

class _NodeTile extends StatelessWidget {
  const _NodeTile({
    super.key,
    required this.node,
    required this.selected,
    required this.measured,
    required this.favorited,
    required this.onSelect,
    required this.onFavorite,
  });

  final SkyProxyNode node;
  final bool selected;
  final SkyProxyNode measured;
  final bool favorited;
  final VoidCallback? onSelect;
  final VoidCallback onFavorite;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final testing = node.testing || measured.testing;
    final latencyColor = switch (latencyTone(measured.delay)) {
      SkyLatencyTone.good => theme.good,
      SkyLatencyTone.warn => theme.warn,
      SkyLatencyTone.bad || SkyLatencyTone.none => theme.bad,
    };
    final body = Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                onSelect == null && selected ? '${node.name}（已选中）' : node.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textStyle(
                  size: 14,
                  weight: 600,
                  color: selected ? theme.accentInk : theme.ink,
                ),
              ),
            ),
            const SizedBox(width: 9),
            if (selected) ...[const _CheckBadge(), const SizedBox(width: 4)],
            _StarButton(
              key: ValueKey('sky-proxy-fav-${node.name}'),
              name: node.name,
              favorited: favorited,
              onTap: onFavorite,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    node.proto,
                    style: theme.textStyle(size: 12, color: theme.ink3),
                  ),
                  if (node.mult case final mult? when mult.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: ShapeDecoration(
                        color: theme.neutralBg,
                        shape: const RoundedSuperellipseBorder(borderRadius: _pillRadius),
                      ),
                      child: Text(
                        mult,
                        style: theme.textStyle(
                          size: 12,
                          weight: 500,
                          color: theme.ink2,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 9),
            Text(
              testing ? '测速中' : fmtLatency(measured.delay),
              style: theme.textStyle(
                size: 13,
                weight: 700,
                tabularFigures: true,
                color: testing ? theme.accentInk : latencyColor,
              ),
            ),
          ],
        ),
      ],
    );

    Widget card(bool hovered, bool focused) {
      final highlighted = selected || hovered;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: ShapeDecoration(
          color: highlighted ? theme.proxySelectionBg : theme.panel,
          shadows: [
            ...theme.shadowCard,
            if (focused) BoxShadow(color: theme.accentInk, spreadRadius: 2),
          ],
          shape: RoundedSuperellipseBorder(
            borderRadius: _cardRadius,
            side: BorderSide(
              color: highlighted ? theme.proxySelectionLine : theme.line,
            ),
          ),
        ),
        child: body,
      );
    }

    final select = onSelect;
    if (select == null) return card(false, false);
    return _ProxyAction(selected: selected, onTap: select, builder: card);
  }
}

class _CheckBadge extends StatelessWidget {
  const _CheckBadge();

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return Container(
      width: 16,
      height: 16,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: theme.accent, shape: BoxShape.circle),
      child: SkyIcon(
        SkyIcons.check,
        size: 11,
        color: theme.accentFg,
        strokeWidth: 3,
      ),
    );
  }
}

class _StarButton extends StatelessWidget {
  const _StarButton({
    super.key,
    required this.name,
    required this.favorited,
    required this.onTap,
  });

  final String name;
  final bool favorited;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return _ProxyAction(
      label: '收藏 $name',
      selected: favorited,
      tooltip: '收藏节点',
      onTap: onTap,
      builder: (hovered, focused) {
        final highlighted = hovered || focused;
        return Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: highlighted ? theme.proxySelectionBg : null,
            shape: BoxShape.circle,
          ),
          child: SkyIcon(
            SkyIcons.star,
            size: 15,
            filled: favorited,
            color: favorited
                ? theme.warn
                : highlighted
                ? theme.accentInk
                : theme.ink3,
          ),
        );
      },
    );
  }
}

class _ProxyAction extends StatefulWidget {
  const _ProxyAction({
    super.key,
    this.label,
    this.selected,
    this.tooltip,
    required this.onTap,
    required this.builder,
  });

  final String? label;
  final bool? selected;
  final String? tooltip;
  final VoidCallback onTap;
  final Widget Function(bool hovered, bool focused) builder;

  @override
  State<_ProxyAction> createState() => _ProxyActionState();
}

class _ProxyActionState extends State<_ProxyAction> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    Widget action = FocusableActionDetector(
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
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: widget.onTap,
        child: widget.builder(_hovered, _focused),
      ),
    );
    if (widget.tooltip case final tooltip?
        when Overlay.maybeOf(context) != null) {
      action = RawTooltip(
        semanticsTooltip: tooltip,
        hoverDelay: const Duration(milliseconds: 500),
        triggerMode: TooltipTriggerMode.manual,
        tooltipBuilder: (context, animation) => FadeTransition(
          opacity: animation,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: ShapeDecoration(
              color: theme.panel,
              shadows: theme.shadowCard,
              shape: const RoundedSuperellipseBorder(borderRadius: _pillRadius),
            ),
            child: Text(tooltip, style: theme.textStyle(size: 12)),
          ),
        ),
        child: action,
      );
    }
    return Semantics(
      container: true,
      label: widget.label,
      button: true,
      selected: widget.selected,
      onTap: widget.onTap,
      child: action,
    );
  }
}
