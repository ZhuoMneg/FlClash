import 'dart:async';
import 'dart:math' as math;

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
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: theme.panel,
            border: Border(left: BorderSide(color: theme.lineStrong)),
            boxShadow: theme.isLight
                ? theme.shadowCard
                : const [
                    BoxShadow(
                      color: Color(0xB3000000),
                      offset: Offset(-24, 0),
                      blurRadius: 60,
                      spreadRadius: -12,
                    ),
                  ],
          ),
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
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: theme.panel,
                shape: RoundedSuperellipseBorder(
                  borderRadius: radius,
                  side: BorderSide(color: theme.lineStrong),
                ),
                shadows: theme.selectShadow,
              ),
              child: ClipRSuperellipse(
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
    ),
  );
});

Future<T?> _showSkyOverlay<T>(
  BuildContext context,
  _OverlaySurface<T> surface,
) {
  final overlay = Overlay.of(context);
  final inheritedTheme = SkyTheme.of(context);
  final completer = Completer<T?>();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => SkyTheme(
      data: inheritedTheme,
      child: _SkyOverlayLayer<T>(
        surface: surface,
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
    required this.onClosed,
    required this.onDisposed,
  });

  final _OverlaySurface<T> surface;
  final ValueChanged<T?> onClosed;
  final VoidCallback onDisposed;

  @override
  State<_SkyOverlayLayer<T>> createState() => _SkyOverlayLayerState<T>();
}

class _SkyOverlayLayerState<T> extends State<_SkyOverlayLayer<T>>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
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
                      color: theme.scrim,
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
