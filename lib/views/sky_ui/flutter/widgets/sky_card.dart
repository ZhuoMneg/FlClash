import 'package:flutter/widgets.dart';

import '../tokens/sky_theme.dart';

class SkyCard extends StatefulWidget {
  const SkyCard({
    super.key,
    required this.child,
    this.hoverable = false,
    this.padding,
  });

  final Widget child;
  final bool hoverable;
  final EdgeInsetsGeometry? padding;

  @override
  State<SkyCard> createState() => _SkyCardState();
}

class _SkyCardState extends State<SkyCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return MouseRegion(
      onEnter: widget.hoverable ? (_) => setState(() => _hovered = true) : null,
      onExit: widget.hoverable ? (_) => setState(() => _hovered = false) : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: widget.padding ?? theme.cardPadding,
        decoration: BoxDecoration(
          color: _hovered ? theme.panelHover : theme.panel,
          borderRadius: BorderRadius.circular(SkyThemeData.radius),
          border: Border.all(color: theme.line),
          boxShadow: theme.shadowCard,
        ),
        child: widget.child,
      ),
    );
  }
}

class SkyCardHeader extends StatelessWidget {
  const SkyCardHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: theme.textStyle(
                  size: 13,
                  weight: 600,
                  color: theme.ink2,
                ),
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  style: theme.textStyle(size: 12, color: theme.ink3),
                ),
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}
