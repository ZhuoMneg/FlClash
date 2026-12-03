import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../tokens/sky_theme.dart';
import 'sky_button.dart';
import 'sky_icons.dart';

typedef _OverlaySurface<T> =
    Widget Function(
      BuildContext context,
      void Function([T? result]) close,
      BoxConstraints bounds,
      Animation<double> animation,
    );

class SkyFloatingSurface extends StatelessWidget {
  const SkyFloatingSurface({
    super.key,
    required this.theme,
    required this.borderRadius,
    required this.child,
  });

  final SkyThemeData theme;
  final BorderRadius borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: ShapeDecoration(
        shape: RoundedSuperellipseBorder(borderRadius: borderRadius),
        shadows: theme.glassFloatingShadow,
      ),
      foregroundDecoration: ShapeDecoration(
        shape: RoundedSuperellipseBorder(
          borderRadius: borderRadius,
          side: BorderSide(color: theme.glassBorder, width: 1),
        ),
      ),
      child: ClipRSuperellipse(
        borderRadius: borderRadius,
        clipBehavior: Clip.antiAlias,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  SkyThemeData.mixSrgb(
                    theme.glassFloating,
                    theme.glassSpecularTop,
                    .4,
                  ),
                  theme.glassFloating,
                  SkyThemeData.mixSrgb(
                    theme.glassFloating,
                    theme.glassSpecularBottom,
                    .2,
                  ),
                ],
                stops: const [0, .15, 1],
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class SkyContextMenuItem {
  const SkyContextMenuItem({
    required this.label,
    required this.onSelected,
    this.icon,
    this.danger = false,
    this.enabled = true,
    this.dividerBefore = false,
    this.key,
  });

  final String label;
  final SkyIcons? icon;
  final VoidCallback onSelected;
  final bool danger;
  final bool enabled;
  final bool dividerBefore;
  final Key? key;
}

Future<void> showSkyContextMenu({
  required BuildContext context,
  required Offset globalPosition,
  required List<SkyContextMenuItem> items,
}) async {
  if (items.isEmpty) return;
  final box = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final anchor = box.globalToLocal(globalPosition);
  final selected = await _showSkyOverlay<SkyContextMenuItem>(
    context,
    (context, close, _, animation) {
      final theme = SkyTheme.of(context);
      const radius = BorderRadius.all(Radius.circular(16));
      return CustomSingleChildLayout(
        delegate: _ContextMenuLayout(anchor),
        child: FadeTransition(
          opacity: animation,
          child: SkyFloatingSurface(
            theme: theme,
            borderRadius: radius,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (index, item) in items.indexed) ...[
                    if (index > 0 && item.dividerBefore)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: ColoredBox(
                          color: theme.line,
                          child: const SizedBox(height: 1),
                        ),
                      ),
                    _ContextMenuRow(
                      key: item.key,
                      item: item,
                      onTap: item.enabled ? () => close(item) : null,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
    dimBackground: false,
    duration: const Duration(milliseconds: 120),
  );
  if (context.mounted) selected?.onSelected();
}

class _ContextMenuLayout extends SingleChildLayoutDelegate {
  const _ContextMenuLayout(this.anchor);

  static const _margin = 8.0;
  final Offset anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final width = (constraints.maxWidth - 2 * _margin).clamp(0.0, 220.0);
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: math.max(0.0, constraints.maxHeight - 2 * _margin),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    _position(anchor.dx, size.width, childSize.width),
    _position(anchor.dy, size.height, childSize.height),
  );

  double _position(double point, double extent, double childExtent) {
    final end = extent - _margin - childExtent;
    final start = math.min(_margin, math.max(0.0, end));
    final preferred = point <= end ? point : point - childExtent;
    return preferred.clamp(start, math.max(start, end));
  }

  @override
  bool shouldRelayout(_ContextMenuLayout oldDelegate) =>
      anchor != oldDelegate.anchor;
}

class _ContextMenuRow extends StatefulWidget {
  const _ContextMenuRow({super.key, required this.item, required this.onTap});

  final SkyContextMenuItem item;
  final VoidCallback? onTap;

  @override
  State<_ContextMenuRow> createState() => _ContextMenuRowState();
}

class _ContextMenuRowState extends State<_ContextMenuRow> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final item = widget.item;
    final ink = !item.enabled
        ? theme.ink3
        : item.danger
        ? theme.bad
        : theme.ink;
    return FocusableActionDetector(
      enabled: item.enabled,
      mouseCursor: item.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onShowHoverHighlight: (value) => setState(() => _hovered = value),
      onShowFocusHighlight: (value) => setState(() => _focused = value),
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap?.call();
            return null;
          },
        ),
      },
      child: Semantics(
        button: true,
        enabled: item.enabled,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: item.enabled && (_hovered || _focused)
                  ? (item.danger ? theme.badBg : theme.panelHover)
                  : null,
              shape: const RoundedSuperellipseBorder(
                borderRadius: BorderRadius.all(Radius.circular(10)),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                spacing: 8,
                children: [
                  if (item.icon case final icon?)
                    SkyIcon(icon, size: 16, color: ink),
                  Expanded(
                    child: Text(
                      item.label,
                      style: theme.textStyle(size: 13, color: ink),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<T?> showSkyDrawer<T>({
  required BuildContext context,
  required Widget Function(
    BuildContext context,
    void Function([T? result]) close,
  )
  builder,
  double maxWidth = 440,
}) => _showSkyOverlay<T>(context, (context, close, bounds, animation) {
  final theme = SkyTheme.of(context);
  return Align(
    alignment: Alignment.centerRight,
    child: SlideTransition(
      position: Tween(
        begin: const Offset(1, 0),
        end: Offset.zero,
      ).animate(animation),
      child: SizedBox(
        width: math.min(maxWidth, bounds.maxWidth * .94),
        height: bounds.maxHeight,
        child: SkyFloatingSurface(
          theme: theme,
          borderRadius: BorderRadius.zero,
          child: Padding(
            padding: const EdgeInsets.only(left: 1),
            child: Builder(builder: (context) => builder(context, close)),
          ),
        ),
      ),
    ),
  );
});

Future<T?> showSkyModal<T>({
  required BuildContext context,
  required String title,
  String subtitle = '',
  required Widget Function(
    BuildContext context,
    void Function([T? result]) close,
  )
  bodyBuilder,
  Widget Function(BuildContext context, void Function([T? result]) close)?
  footerBuilder,
  double maxWidth = 540,
}) => _showSkyOverlay<T>(context, (context, close, bounds, animation) {
  final theme = SkyTheme.of(context);
  const radius = BorderRadius.all(Radius.circular(SkyThemeData.radius));
  final keyboard = MediaQuery.viewInsetsOf(context).bottom;
  return Padding(
    padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + keyboard),
    child: Center(
      child: FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween(begin: .97, end: 1.0).animate(animation),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: bounds.maxHeight * .86,
              maxWidth: maxWidth,
            ),
            child: SkyFloatingSurface(
              theme: theme,
              borderRadius: radius,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title,
                                style: theme.textStyle(size: 16, weight: 700),
                              ),
                              if (subtitle.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  subtitle,
                                  style: theme.textStyle(
                                    size: 12,
                                    color: theme.ink3,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        SkyIconButton(
                          icon: const SkyIcon(SkyIcons.x),
                          label: '关闭',
                          onPressed: close,
                        ),
                      ],
                    ),
                  ),
                  ColoredBox(
                    color: theme.line,
                    child: const SizedBox(height: 1),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 18,
                      ),
                      child: Builder(
                        builder: (context) => bodyBuilder(context, close),
                      ),
                    ),
                  ),
                  if (footerBuilder != null) ...[
                    ColoredBox(
                      color: theme.line,
                      child: const SizedBox(height: 1),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 14,
                      ),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Builder(
                          builder: (context) => footerBuilder(context, close),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
});

Future<T?> _showSkyOverlay<T>(
  BuildContext context,
  _OverlaySurface<T> surface, {
  bool dimBackground = true,
  Duration duration = const Duration(milliseconds: 260),
}) {
  final overlay = Overlay.of(context);
  final inheritedTheme = SkyTheme.of(context);
  final completer = Completer<T?>();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => SkyTheme(
      data: inheritedTheme,
      child: _SkyOverlayLayer<T>(
        surface: surface,
        dimBackground: dimBackground,
        duration: duration,
        onClosed: (result) {
          entry.remove();
          entry.dispose();
          completer.complete(result);
        },
        onDisposed: () {
          if (!completer.isCompleted) completer.complete();
        },
      ),
    ),
  );
  overlay.insert(entry);
  return completer.future;
}

class _SkyOverlayLayer<T> extends StatefulWidget {
  const _SkyOverlayLayer({
    required this.surface,
    required this.dimBackground,
    required this.duration,
    required this.onClosed,
    required this.onDisposed,
  });

  final _OverlaySurface<T> surface;
  final bool dimBackground;
  final Duration duration;
  final ValueChanged<T?> onClosed;
  final VoidCallback onDisposed;

  @override
  State<_SkyOverlayLayer<T>> createState() => _SkyOverlayLayerState<T>();
}

class _SkyOverlayLayerState<T> extends State<_SkyOverlayLayer<T>>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  late final Animation<double> _animation = _controller.drive(
    CurveTween(curve: const Cubic(.2, .8, .2, 1)),
  );
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_controller.forward());
  }

  Future<void> _close([T? result]) async {
    if (_closing) return;
    setState(() => _closing = true);
    await _controller.reverse();
    if (mounted) widget.onClosed(result);
  }

  @override
  void dispose() {
    _controller.dispose();
    widget.onDisposed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return BlockSemantics(
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
        child: FocusScope(
          autofocus: true,
          child: DefaultTextStyle(
            style: theme.textStyle(),
            child: LayoutBuilder(
              builder: (context, bounds) => Stack(
                fit: StackFit.expand,
                children: [
                  FadeTransition(
                    opacity: _animation,
                    child: ModalBarrier(
                      color: widget.dimBackground ? theme.scrim : null,
                      onDismiss: _close,
                      semanticsLabel: '关闭浮层',
                    ),
                  ),
                  IgnorePointer(
                    ignoring: _closing,
                    child: widget.surface(context, _close, bounds, _animation),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
