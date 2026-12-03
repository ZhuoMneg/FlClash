import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../tokens/sky_theme.dart';
import 'sky_icons.dart';

class SkyTextField extends StatefulWidget {
  const SkyTextField({
    super.key,
    required this.controller,
    this.placeholder = '',
    this.label,
    this.clearLabel,
    this.prefix,
    this.suffix,
    this.onChanged,
  });

  final TextEditingController controller;
  final String placeholder;
  final String? label;
  final String? clearLabel;
  final Widget? prefix;
  final Widget? suffix;
  final ValueChanged<String>? onChanged;

  @override
  State<SkyTextField> createState() => _SkyTextFieldState();
}

class _SkyTextFieldState extends State<SkyTextField> {
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_refresh);
    widget.controller.addListener(_refresh);
  }

  @override
  void didUpdateWidget(covariant SkyTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_refresh);
      widget.controller.addListener(_refresh);
    }
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refresh);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final focused = _focusNode.hasFocus;
    final style = theme.textStyle(size: 13, weight: 500, color: theme.ink);
    return Semantics(
      label: widget.label,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: theme.panel,
          border: Border.all(
            color: focused ? theme.accentInk : theme.lineStrong,
          ),
          borderRadius: BorderRadius.circular(14),
          boxShadow: focused
              ? [BoxShadow(color: theme.focusRing, spreadRadius: 3)]
              : const [],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.prefix case final prefix?) ...[
              prefix,
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  if (widget.controller.text.isEmpty)
                    IgnorePointer(
                      child: Text(
                        widget.placeholder,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.copyWith(color: theme.ink3),
                      ),
                    ),
                  EditableText(
                    controller: widget.controller,
                    focusNode: _focusNode,
                    style: style,
                    cursorColor: theme.accent,
                    backgroundCursorColor: theme.ink3,
                    selectionColor: theme.tintStrong,
                    maxLines: 1,
                    onChanged: widget.onChanged,
                  ),
                ],
              ),
            ),
            if (widget.clearLabel != null &&
                widget.controller.text.isNotEmpty) ...[
              const SizedBox(width: 8),
              TextFieldTapRegion(
                child: Semantics(
                  container: true,
                  button: true,
                  label: widget.clearLabel,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      widget.controller.clear();
                      widget.onChanged?.call('');
                    },
                    child: SkyIcon(SkyIcons.x, size: 15, color: theme.ink3),
                  ),
                ),
              ),
            ],
            if (widget.suffix case final suffix?) ...[
              const SizedBox(width: 8),
              suffix,
            ],
          ],
        ),
      ),
    );
  }
}

class SkySelect<T> extends StatefulWidget {
  const SkySelect({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.label,
  });

  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;
  final String? label;

  @override
  State<SkySelect<T>> createState() => _SkySelectState<T>();
}

class _SkySelectState<T> extends State<SkySelect<T>> {
  final LayerLink _link = LayerLink();
  final GlobalKey _targetKey = GlobalKey();
  final FocusNode _focusNode = FocusNode();
  OverlayEntry? _entry;
  bool _hovering = false;
  int _activeIndex = 0;
  List<MapEntry<T, String>> _openOptions = [];

  @override
  void didUpdateWidget(covariant SkySelect<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_entry != null &&
        (!mapEquals(oldWidget.options, widget.options) ||
            oldWidget.value != widget.value ||
            widget.onChanged == null)) {
      final entry = _entry;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(_entry, entry)) _close();
      });
    }
  }

  @override
  void dispose() {
    _entry?.remove();
    _entry?.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _close() {
    if (_entry == null) return;
    _entry!.remove();
    _entry!.dispose();
    _entry = null;
    if (mounted) setState(() {});
  }

  void _open() {
    if (widget.onChanged == null || widget.options.isEmpty || _entry != null) {
      return;
    }
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    final theme = SkyTheme.of(context);
    _openOptions = widget.options.entries.toList();
    _activeIndex = math.max(
      0,
      _openOptions.indexWhere((option) => option.key == widget.value),
    );
    _entry = OverlayEntry(
      builder: (context) {
        final inset = MediaQuery.maybeViewInsetsOf(context)?.bottom ?? 0;
        final keyboardTop = inset > 0
            ? MediaQuery.sizeOf(context).height - inset
            : null;
        return LayoutBuilder(
          builder: (_, constraints) =>
              _buildMenu(overlay, theme, constraints.biggest, keyboardTop),
        );
      },
    );
    overlay.insert(_entry!);
    setState(() {});
  }

  Widget _buildMenu(
    OverlayState overlay,
    SkyThemeData theme,
    Size overlaySize,
    double? keyboardTop,
  ) {
    final target = _targetKey.currentContext?.findRenderObject() as RenderBox?;
    final overlayBox = overlay.context.findRenderObject() as RenderBox?;
    if (target == null ||
        overlayBox == null ||
        !target.hasSize ||
        !overlayBox.hasSize) {
      return const SizedBox.shrink();
    }
    final origin = target.localToGlobal(Offset.zero, ancestor: overlayBox);
    // A keyboard resize can lay out the modal after the menu in the same frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _entry != null &&
          target.attached &&
          overlayBox.attached &&
          target.localToGlobal(Offset.zero, ancestor: overlayBox) != origin) {
        _entry?.markNeedsBuild();
      }
    });
    final visibleBottom = keyboardTop == null
        ? overlaySize.height
        : overlayBox
              .globalToLocal(Offset(0, keyboardTop))
              .dy
              .clamp(0.0, overlaySize.height);
    const menuGap = 6.0;
    final below = math.max(
      0.0,
      visibleBottom - origin.dy - target.size.height - 8 - menuGap,
    );
    final above = math.max(0.0, origin.dy - 8 - menuGap);
    final desiredHeight = math.min(
      _openOptions.length * 36.0 + 14,
      math.min(280.0, overlaySize.height * .45),
    );
    final openAbove = desiredHeight > below && above > below;
    final menuHeight = math.min(desiredHeight, openAbove ? above : below);
    if (menuHeight <= 14) return const SizedBox.shrink();
    final width = math.min(
      math.max(target.size.width, 180.0),
      math.max(0.0, overlaySize.width - 16),
    );
    final horizontalOffset = (origin.dx + width + 8 > overlaySize.width)
        ? overlaySize.width - 8 - origin.dx - width
        : math.max(0.0, 8 - origin.dx);
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _close,
          ),
        ),
        CompositedTransformFollower(
          link: _link,
          showWhenUnlinked: false,
          targetAnchor: openAbove ? Alignment.topLeft : Alignment.bottomLeft,
          followerAnchor: Alignment.topLeft,
          offset: Offset(
            horizontalOffset,
            openAbove ? -menuHeight - menuGap : menuGap,
          ),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              height: menuHeight,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: menuHeight),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.panel,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: theme.lineStrong),
                    boxShadow: theme.selectShadow,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final (index, option) in _openOptions.indexed)
                            _SkySelectOption(
                              label: option.value,
                              selected: option.key == widget.value,
                              active: index == _activeIndex,
                              theme: theme,
                              onTap: () {
                                _close();
                                widget.onChanged?.call(option.key);
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape && _entry != null) {
      _close();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.space) {
      if (_entry == null) {
        _open();
      } else if (_openOptions.isNotEmpty) {
        final value = _openOptions[_activeIndex].key;
        _close();
        widget.onChanged?.call(value);
      }
      return KeyEventResult.handled;
    }
    if ((event.logicalKey == LogicalKeyboardKey.arrowDown ||
            event.logicalKey == LogicalKeyboardKey.arrowUp) &&
        widget.options.isNotEmpty) {
      if (_entry == null) {
        _open();
      } else {
        final direction = event.logicalKey == LogicalKeyboardKey.arrowDown
            ? 1
            : -1;
        _activeIndex =
            (_activeIndex + direction + _openOptions.length) %
            _openOptions.length;
        _entry?.markNeedsBuild();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final isOpen = _entry != null;
    final enabled = widget.onChanged != null;
    return CompositedTransformTarget(
      link: _link,
      child: Focus(
        focusNode: _focusNode,
        onKeyEvent: _onKey,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() => _hovering = false),
          child: Semantics(
            label: widget.label,
            value: widget.options[widget.value] ?? '',
            button: true,
            enabled: enabled,
            expanded: isOpen,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: enabled
                  ? () {
                      _focusNode.requestFocus();
                      isOpen ? _close() : _open();
                    }
                  : null,
              child: Opacity(
                opacity: enabled ? 1 : .65,
                child: AnimatedContainer(
                  key: _targetKey,
                  duration: const Duration(milliseconds: 150),
                  constraints: const BoxConstraints(minHeight: 34),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: _hovering && enabled
                        ? theme.panelHover
                        : theme.panel,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isOpen || (_hovering && enabled)
                          ? theme.accentInk
                          : theme.lineStrong,
                    ),
                    boxShadow: isOpen
                        ? [BoxShadow(color: theme.focusRing, spreadRadius: 3)]
                        : const [],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          widget.options[widget.value] ?? '',
                          overflow: TextOverflow.ellipsis,
                          style: theme.textStyle(
                            size: 13,
                            weight: 500,
                            color: theme.ink,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      AnimatedRotation(
                        turns: isOpen ? .5 : 0,
                        duration: const Duration(milliseconds: 180),
                        curve: SkyThemeData.easeOut,
                        child: SkyIcon(
                          SkyIcons.arrowDown,
                          size: 14,
                          color: theme.accentInk,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SkySelectOption extends StatefulWidget {
  const _SkySelectOption({
    required this.label,
    required this.selected,
    required this.active,
    required this.theme,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool active;
  final SkyThemeData theme;
  final VoidCallback onTap;

  @override
  State<_SkySelectOption> createState() => _SkySelectOptionState();
}

class _SkySelectOptionState extends State<_SkySelectOption> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final active = _hover || widget.active;
    final color = widget.selected ? theme.accentInk : theme.ink;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Semantics(
        button: true,
        selected: widget.selected,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: widget.selected
                  ? theme.tint
                  : active
                  ? theme.panelHover
                  : theme.panel,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.label,
                    style: theme.textStyle(
                      size: 13,
                      weight: widget.selected ? 600 : 500,
                      color: color,
                    ),
                  ),
                ),
                if (widget.selected)
                  SkyIcon(SkyIcons.check, size: 15, color: theme.accentInk),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
