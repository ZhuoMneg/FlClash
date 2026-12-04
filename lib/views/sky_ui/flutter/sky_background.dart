import 'package:flutter/widgets.dart';

import 'tokens/sky_theme.dart';

class SkyBackground extends StatelessWidget {
  const SkyBackground({super.key, required this.child});

  final Widget child;

  static bool isPresent(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SkyBackgroundScope>() != null;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return _SkyBackgroundScope(
      child: ColoredBox(
        color: theme.bg,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (theme.mode != SkyThemeMode.black) ...[
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment.topLeft,
                      radius: 1.05,
                      colors: [
                        theme.accent.withValues(
                          alpha: theme.isLight ? .09 : .11,
                        ),
                        theme.accent.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment.bottomRight,
                      radius: 1.05,
                      colors: [
                        theme.accent2.withValues(alpha: .07),
                        theme.accent2.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
              if (theme.isLight)
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment.topCenter,
                        radius: .75,
                        colors: [Color(0x66F5FAFF), Color(0x00FFFFFF)],
                      ),
                    ),
                  ),
                ),
            ],
            child,
          ],
        ),
      ),
    );
  }
}

class _SkyBackgroundScope extends InheritedWidget {
  const _SkyBackgroundScope({required super.child});

  @override
  bool updateShouldNotify(_SkyBackgroundScope oldWidget) => false;
}
