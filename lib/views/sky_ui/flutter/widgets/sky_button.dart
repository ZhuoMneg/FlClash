import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../tokens/sky_theme.dart';

enum SkyButtonVariant { primary, ghost, subtle, danger }

class SkyButton extends StatefulWidget {
  const SkyButton({
    super.key,
    required this.child,
    required this.onPressed,
    this.variant = SkyButtonVariant.subtle,
    this.icon,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    this.minWidth,
    this.radius = 999,
    this.iconOnly = false,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final SkyButtonVariant variant;
  final Widget? icon;
  final EdgeInsetsGeometry padding;
  final double? minWidth;
  final double radius;
  final bool iconOnly;

  @override
  State<SkyButton> createState() => _SkyButtonState();
}

class _SkyButtonState extends State<SkyButton> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final enabled = widget.onPressed != null;
    final (restingBackground, foreground, border) = !enabled
        ? (theme.panel, theme.ink3, theme.lineStrong)
        : switch (widget.variant) {
            SkyButtonVariant.primary => (
              theme.accent,
              theme.accentFg,
              _hovered ? theme.ink : theme.accentInk,
            ),
            SkyButtonVariant.ghost => (
              _hovered ? theme.panelHover : const Color(0x00000000),
              _hovered ? theme.ink : theme.ink2,
              const Color(0x00000000),
            ),
            SkyButtonVariant.subtle => (
              _hovered ? theme.panelHover : theme.panel,
              widget.iconOnly
                  ? (_hovered ? theme.accentInk : theme.ink2)
                  : theme.ink,
              _hovered ? theme.accentInk : theme.lineStrong,
            ),
            SkyButtonVariant.danger => (
              _hovered && !theme.isLight ? theme.dangerHover : theme.panel,
              theme.bad,
              _hovered ? theme.bad : theme.dangerBorder,
            ),
          };
    final background = switch (restingBackground) {
      _ when !enabled || !_pressed => restingBackground,
      Color(a: 0) => theme.panelHover,
      _ => SkyThemeData.mixSrgb(
        restingBackground,
        theme.isLight ? const Color(0xff000000) : const Color(0xffffffff),
        widget.variant == SkyButtonVariant.primary ? 0.12 : 0.06,
      ),
    };
    return FocusableActionDetector(
      enabled: enabled,
      mouseCursor: enabled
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
            widget.onPressed?.call();
            return null;
          },
        ),
      },
      child: Semantics(
        button: true,
        enabled: enabled,
        onTap: widget.onPressed,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: widget.padding,
            constraints: widget.minWidth == null
                ? null
                : BoxConstraints(minWidth: widget.minWidth!),
            decoration: ShapeDecoration(
              color: background,
              shadows: enabled && widget.variant == SkyButtonVariant.primary
                  ? [
                      BoxShadow(
                        color: theme.primaryShadow,
                        blurRadius: 10,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(widget.radius),
                side: BorderSide(color: _focused ? theme.accentInk : border),
              ),
            ),
            child: IconTheme.merge(
              data: IconThemeData(color: foreground, size: 18),
              child: DefaultTextStyle.merge(
                style: theme.textStyle(
                  size: 13,
                  weight: widget.variant == SkyButtonVariant.primary
                      ? 600
                      : 500,
                  color: foreground,
                  height: 1.2,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (widget.icon != null) ...[
                      widget.icon!,
                      const SizedBox(width: 7),
                    ],
                    widget.child,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SkyIconButton extends StatelessWidget {
  const SkyIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final Widget icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      child: SizedBox(
        width: 34,
        height: 34,
        child: SkyButton(
          onPressed: onPressed,
          padding: EdgeInsets.zero,
          radius: 15,
          iconOnly: true,
          child: Center(child: icon),
        ),
      ),
    );
  }
}
