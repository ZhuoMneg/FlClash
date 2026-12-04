import 'package:flutter/widgets.dart';

import '../tokens/sky_theme.dart';

enum SkyChipTone { neutral, good, warn, bad, accent }

class SkyChip extends StatelessWidget {
  const SkyChip({
    super.key,
    required this.label,
    this.tone = SkyChipTone.neutral,
    this.showDot = false,
  });

  final String label;
  final SkyChipTone tone;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final (foreground, background) = switch (tone) {
      SkyChipTone.neutral => (theme.ink2, theme.neutralBg),
      SkyChipTone.good || SkyChipTone.accent => (theme.good, theme.goodBg),
      SkyChipTone.warn => (theme.warn, theme.warnBg),
      SkyChipTone.bad => (theme.bad, theme.badBg),
    };
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: background,
        shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(999)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showDot) ...[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: foreground,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: theme.textStyle(size: 12, weight: 500, color: foreground),
            ),
          ],
        ),
      ),
    );
  }
}
