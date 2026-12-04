import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../tokens/sky_theme.dart';
import 'sky_icons.dart';
import 'sky_overlay.dart';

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
        decoration: ShapeDecoration(
          color: theme.panel,
          shadows: focused
              ? [BoxShadow(color: theme.focusRing, spreadRadius: 3)]
              : const [],
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: focused ? theme.accentInk : theme.lineStrong),
          ),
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

class _SkySelectState<T> extends State<SkySelect<T>> with WidgetsBindingObserver {
  @override
  void didChangeMetrics() {
    _entry?.markNeedsBuild();
  }

  final LayerLink _link = LayerLink();
  final GlobalKey _targetKey = GlobalKey();
  final FocusNode _focusNode = FocusNode();
  OverlayEntry? _entry;
  bool _hovering = false;
  int _activeIndex = 0;
  List<MapEntry<T, String>> _openOptions = [];
  List<GlobalKey> _rowKeys = [];
  final Set<ScrollPosition> _ancestorPositions = {};
  bool _closePending = false;

  bool get _enabled => widget.onChanged != null && widget.options.isNotEmpty;

  void _closeAfterLayout() {
    final entry = _entry;
    if (entry == null || _closePending) return;
    _closePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_entry, entry)) _close();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _watchAncestorScroll() {
    WidgetsBinding.instance.addObserver(this);
    context.visitAncestorElements((element) {
      if (element is StatefulElement && element.state is ScrollableState) {
        final position = (element.state as ScrollableState).position;
        if (_ancestorPositions.add(position)) {
          position.addListener(_closeAfterLayout);
        }
      }
      return true;
    });
  }

  void _stopWatchingScroll() {
    WidgetsBinding.instance.removeObserver(this);
    for (final position in _ancestorPositions) {
      position.removeListener(_closeAfterLayout);
    }
    _ancestorPositions.clear();
  }

  void _revealActive() {
    final entry = _entry;
    final index = _activeIndex;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_entry, entry) || index != _activeIndex ||
          _closePending) {
        return;
      }
      final row = _rowKeys[index].currentContext;
      final box = row?.findRenderObject();
      if (row != null && box is RenderBox && box.attached && box.hasSize) {
        Scrollable.of(row).position.ensureVisible(box, alignment: .5);
      }
    });
  }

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
    _stopWatchingScroll();
    _entry?.remove();
    _entry?.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _close() {
    if (_entry == null) return;
    _stopWatchingScroll();
    _rowKeys = [];
    _closePending = false;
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
    _rowKeys = List.generate(_openOptions.length, (_) => GlobalKey());
    _activeIndex = math.max(
      0,
      _openOptions.indexWhere((option) => option.key == widget.value),
    );
    _entry = OverlayEntry(
      builder: (context) {
        final view = View.of(context);
        final metrics = MediaQueryData.fromView(view);
        final insets = metrics.viewInsets;
        final windowRect = Rect.fromLTRB(
          insets.left, insets.top,
          metrics.size.width - insets.right,
          metrics.size.height - insets.bottom,
        );
        return LayoutBuilder(
          builder: (_, constraints) =>
              _buildMenu(overlay, theme, constraints.biggest, windowRect),
        );
      },
    );
    overlay.insert(_entry!);
    _watchAncestorScroll();
    _revealActive();
    setState(() {});
  }

  Widget _buildMenu(
    OverlayState overlay,
    SkyThemeData theme,
    Size overlaySize,
    Rect windowRect,
  ) {
    final target = _targetKey.currentContext?.findRenderObject() as RenderBox?;
    final overlayBox = overlay.context.findRenderObject() as RenderBox?;
    if (target == null ||
        overlayBox == null ||
        !target.hasSize ||
        !overlayBox.hasSize) {
      _closeAfterLayout();
      return const SizedBox.shrink();
    }
    final entry = _entry;
    final origin = target.localToGlobal(Offset.zero, ancestor: overlayBox);
    // A keyboard resize can lay out the modal after the menu in the same frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          identical(_entry, entry) &&
          target.attached &&
          overlayBox.attached &&
          target.localToGlobal(Offset.zero, ancestor: overlayBox) != origin) {
        _entry?.markNeedsBuild();
      }
    });
    final visible = (Offset.zero & overlaySize).intersect(Rect.fromPoints(
      overlayBox.globalToLocal(windowRect.topLeft),
      overlayBox.globalToLocal(windowRect.bottomRight),
    ));
    final anchor = origin & target.size;
    final bounds = visible.deflate(8);
    if (bounds.isEmpty || !visible.overlaps(anchor)) {
      _closeAfterLayout();
      return const SizedBox.shrink();
    }
    const menuGap = 6.0;
    final lowerTop = math.max(bounds.top, anchor.bottom + menuGap);
    final upperBottom = math.min(bounds.bottom, anchor.top - menuGap);
    final below = math.max(0.0, bounds.bottom - lowerTop);
    final above = math.max(0.0, upperBottom - bounds.top);
    final desiredHeight = math.min(
      _openOptions.length * 36.0 + 14,
      math.min(280.0, overlaySize.height * .45),
    );
    final openAbove = desiredHeight > below && above > below;
    final menuHeight = math.min(desiredHeight, openAbove ? above : below);
    if (menuHeight < 36 + 14 || bounds.width <= 14) {
      _closeAfterLayout();
      return const SizedBox.shrink();
    }
    final width = math.min(math.max(target.size.width, 180.0), bounds.width);
    final left = math.max(bounds.left, math.min(origin.dx, bounds.right - width));
    final top = openAbove ? upperBottom - menuHeight : lowerTop;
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
          targetAnchor: Alignment.topLeft,
          followerAnchor: Alignment.topLeft,
          offset: Offset(left - origin.dx, top - origin.dy),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              height: menuHeight,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: menuHeight),
                child: SkyFloatingSurface(
                  theme: theme,
                  borderRadius: BorderRadius.circular(18),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: PrimaryScrollController.none(child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final (index, option) in _openOptions.indexed)
                            _SkySelectOption(
                              key: _rowKeys[index],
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
                    )),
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
    if (!_enabled || event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.tab) {
      _close();
      return KeyEventResult.ignored;
    }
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
        _revealActive();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final isOpen = _entry != null;
    final enabled = _enabled;
    final focused = enabled && _focusNode.hasFocus;
    return CompositedTransformTarget(
      link: _link,
      child: Focus(
        focusNode: _focusNode,
        canRequestFocus: enabled,
        onFocusChange: (hasFocus) {
          if (!mounted) return;
          if (!hasFocus && _entry != null) {
            _close();
          } else {
            setState(() {});
          }
        },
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
              child: AnimatedContainer(
                key: _targetKey,
                duration: const Duration(milliseconds: 150),
                constraints: const BoxConstraints(minHeight: 34),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: ShapeDecoration(
                  color: !enabled
                      ? theme.neutralBg
                      : (_hovering ? theme.panelHover : theme.panel),
                  shadows: enabled && (focused || isOpen)
                      ? [BoxShadow(color: theme.focusRing, spreadRadius: 3)]
                      : const [],
                  shape: RoundedSuperellipseBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: !enabled
                          ? theme.line
                          : focused || isOpen || _hovering
                          ? theme.accentInk
                          : theme.lineStrong,
                    ),
                  ),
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
                          color: enabled ? theme.ink : theme.ink3,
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
                        color: enabled ? theme.accentInk : theme.ink3,
                      ),
                    ),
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

class _SkySelectOption extends StatefulWidget {
  const _SkySelectOption({
    super.key,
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
            decoration: ShapeDecoration(
              color: widget.selected
                  ? theme.tint
                  : active
                  ? theme.panelHover
                  : const Color(0x00000000),
              shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(12)),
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
