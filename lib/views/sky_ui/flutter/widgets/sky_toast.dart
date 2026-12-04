import 'dart:async';

import 'package:flutter/widgets.dart';

import '../tokens/sky_theme.dart';
import 'sky_icons.dart';

class SkyToast extends StatelessWidget {
  const SkyToast({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: theme.panel,
        shadows: theme.shadowCard,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(999),
          side: BorderSide(color: theme.lineStrong),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SkyIcon(SkyIcons.check, size: 16, color: theme.good),
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                message,
                style: theme.textStyle(size: 13, weight: 500, color: theme.ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SkyToastOverlay extends StatefulWidget {
  const SkyToastOverlay({super.key, required this.child});

  final Widget child;

  static void show(
    BuildContext context,
    String message, {
    Duration duration = const Duration(milliseconds: 2300),
  }) {
    if (!context.mounted) return;
    final state = context.findAncestorStateOfType<_SkyToastOverlayState>();
    state?._show(message, duration);
  }

  @override
  State<SkyToastOverlay> createState() => _SkyToastOverlayState();
}

class _SkyToastOverlayState extends State<SkyToastOverlay> {
  Timer? _timer;
  String? _message;

  void _show(String message, Duration duration) {
    _timer?.cancel();
    setState(() => _message = message);
    _timer = Timer(duration, () {
      if (mounted) setState(() => _message = null);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: widget.child),
        if (_message case final message?)
          Positioned(
            left: 16,
            right: 16,
            bottom: MediaQuery.sizeOf(context).width <= 820 ? 74 : 22,
            child: IgnorePointer(
              child: Center(
                child: Semantics(
                  liveRegion: true,
                  child: SkyToast(message: message),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
