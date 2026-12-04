import 'package:flutter/widgets.dart';

import '../tokens/sky_theme.dart';

class SkyProgressBar extends StatelessWidget {
  const SkyProgressBar({super.key, required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return Semantics(
      value: '${(value.clamp(0.0, 1.0) * 100).round()}%',
      child: Container(
        height: 7,
        decoration: ShapeDecoration(
          color: theme.panel,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(999),
            side: BorderSide(color: theme.line),
          ),
        ),
        child: ClipRSuperellipse(
          borderRadius: BorderRadius.circular(999),
          child: LayoutBuilder(
            builder: (context, constraints) => Align(
              alignment: Alignment.centerLeft,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                curve: Curves.ease,
                width: constraints.maxWidth * value.clamp(0.0, 1.0),
                decoration: ShapeDecoration(
                  gradient: LinearGradient(colors: [theme.accent, theme.accent2]),
                  shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(999)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SkyDividerList extends StatelessWidget {
  const SkyDividerList({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return Container(
      decoration: ShapeDecoration(
        color: theme.panel,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(SkyThemeData.radiusSm),
          side: BorderSide(color: theme.line),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Container(height: 1, color: theme.lineSoft),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: children[i],
            ),
          ],
        ],
      ),
    );
  }
}
