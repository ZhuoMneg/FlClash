import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../tokens/sky_theme.dart';

class SkySwitch extends StatefulWidget {
  const SkySwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.label,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? label;

  @override
  State<SkySwitch> createState() => _SkySwitchState();
}

class _SkySwitchState extends State<SkySwitch> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final enabled = widget.onChanged != null;
    final active = enabled && widget.value;
    final track = enabled
        ? (widget.value ? theme.accent : theme.panel)
        : widget.value
        ? SkyThemeData.mixSrgb(theme.panel, theme.accent, 0.45)
        : theme.neutralBg;
    void toggle() => widget.onChanged?.call(!widget.value);
    return FocusableActionDetector(
      enabled: enabled,
      onShowFocusHighlight: (value) => setState(() => _focused = value),
      mouseCursor: enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            toggle();
            return null;
          },
        ),
      },
      child: Semantics(
        label: widget.label,
        enabled: enabled,
        toggled: widget.value,
        onTap: enabled ? toggle : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? toggle : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 42,
            height: 24,
            decoration: BoxDecoration(
              color: track,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: !enabled
                    ? theme.lineStrong
                    : _focused
                    ? theme.accentInk
                    : widget.value
                    ? const Color(0x00000000)
                    : theme.switchBorder,
              ),
              boxShadow: active
                  ? [
                      BoxShadow(
                        color: theme.switchShadow,
                        blurRadius: 8,
                        spreadRadius: -3,
                        offset: const Offset(0, 3),
                      ),
                    ]
                  : null,
            ),
            child: Stack(
              children: [
                if (active)
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        gradient: const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.center,
                          colors: [Color(0x42ffffff), Color(0x00ffffff)],
                          stops: [0, 0.25],
                        ),
                      ),
                    ),
                  ),
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 250),
                  curve: SkyThemeData.easeOut,
                  left: widget.value ? 21 : 3,
                  top: 3,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      color: widget.value
                          ? theme.accentFg
                          : (enabled ? theme.accent : theme.ink3),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
