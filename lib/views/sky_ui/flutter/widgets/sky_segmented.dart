import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../tokens/sky_theme.dart';

class SkySegmentedControl<T> extends StatelessWidget {
  const SkySegmentedControl({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: theme.panel,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(999),
          side: BorderSide(color: theme.line),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Wrap(
          spacing: 2,
          children: [
            for (final option in options.entries)
              _Segment(
                label: option.value,
                selected: option.key == value,
                onTap: () => onChanged(option.key),
              ),
          ],
        ),
      ),
    );
  }
}

class _Segment extends StatefulWidget {
  const _Segment({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_Segment> createState() => _SegmentState();
}

class _SegmentState extends State<_Segment> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final foreground = widget.selected
        ? theme.accentFg
        : _hovered
        ? theme.accentInk
        : theme.ink2;
    return FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      onShowHoverHighlight: (value) => setState(() => _hovered = value),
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
      child: Semantics(
        button: true,
        selected: widget.selected,
        onTap: widget.onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 5),
            decoration: ShapeDecoration(
              color: widget.selected
                  ? theme.accent
                  : _hovered
                  ? theme.panelHover
                  : theme.panel,
              shadows: widget.selected
                  ? [
                      BoxShadow(
                        color: theme.primaryShadow,
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
              shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(999)),
            ),
            child: AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 150),
              style: theme.textStyle(
                size: 13,
                weight: widget.selected ? 600 : 500,
                color: foreground,
              ),
              child: Text(widget.label),
            ),
          ),
        ),
      ),
    );
  }
}
