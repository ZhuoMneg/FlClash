import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'tokens/sky_theme.dart';
import 'widgets/sky_icons.dart';

enum SkyDestination {
  overview('概览', SkyIcons.home),
  proxies('代理', SkyIcons.globe),
  profiles('配置', SkyIcons.file),
  activity('连接', SkyIcons.pulse),
  tunnel('隧道', SkyIcons.tunnel),
  settings('设置', SkyIcons.gear);

  const SkyDestination(this.label, this.icon);

  final String label;
  final SkyIcons icon;
}

class SkyShell extends StatelessWidget {
  const SkyShell({
    super.key,
    required this.destination,
    required this.onDestinationChanged,
    required this.child,
  });

  final SkyDestination destination;
  final ValueChanged<SkyDestination> onDestinationChanged;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return DefaultTextStyle(
      style: theme.textStyle(color: theme.ink),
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
            LayoutBuilder(
              builder: (context, constraints) {
                final narrow = constraints.maxWidth <= 820;
                final topInset = MediaQuery.paddingOf(context).top;
                final topExtra = topInset > 0
                    ? math.max(0.0, topInset - 12)
                    : 0.0;
                final pagePadding = constraints.maxWidth <= 600
                    ? EdgeInsets.fromLTRB(16, 16 + topExtra, 16, 20)
                    : EdgeInsets.fromLTRB(32, 24 + topExtra, 32, 32);
                final content = KeyedSubtree(
                  key: ValueKey(destination),
                  child: SingleChildScrollView(
                    key: const ValueKey('sky-main-scroll'),
                    primary: false,
                    padding: pagePadding,
                    child: child,
                  ),
                );
                final dock = _Dock(
                  destination: destination,
                  onDestinationChanged: onDestinationChanged,
                  narrow: narrow,
                  maxHeight: math.max(
                    0,
                    math.min(610, constraints.maxHeight - 40 - topExtra),
                  ),
                );
                final contentSlot = Expanded(
                  key: const ValueKey('sky-content-slot'),
                  child: content,
                );
                final dockSlot = Padding(
                  key: const ValueKey('sky-dock-slot'),
                  padding: narrow
                      ? EdgeInsets.fromLTRB(
                          8,
                          0,
                          8,
                          8 + MediaQuery.paddingOf(context).bottom,
                        )
                      : EdgeInsets.fromLTRB(16, 24 + topExtra, 0, 0),
                  child: dock,
                );
                return Flex(
                  direction: narrow ? Axis.vertical : Axis.horizontal,
                  crossAxisAlignment: narrow
                      ? CrossAxisAlignment.center
                      : CrossAxisAlignment.start,
                  children: narrow
                      ? [contentSlot, dockSlot]
                      : [dockSlot, contentSlot],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _Dock extends StatelessWidget {
  const _Dock({
    required this.destination,
    required this.onDestinationChanged,
    required this.narrow,
    required this.maxHeight,
  });

  final SkyDestination destination;
  final ValueChanged<SkyDestination> onDestinationChanged;
  final bool narrow;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final radius = BorderRadius.circular(narrow ? 24 : 32);
    final items = SkyDestination.values.map((item) {
      return _NavigationItem(
        key: ValueKey('sky-nav-${item.name}'),
        destination: item,
        selected: destination == item,
        narrow: narrow,
        onPressed: () => onDestinationChanged(item),
      );
    }).toList();
    final navigation = SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(height: 5),
            items[i],
          ],
        ],
      ),
    );
    Widget body = narrow
        ? Row(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(width: 2),
                Expanded(child: items[i]),
              ],
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                key: const ValueKey('sky-brand'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 2,
                ),
                child: Row(
                  children: [
                    SvgPicture.asset(
                      'assets/images/icon_transparent.svg',
                      width: 36,
                      height: 36,
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Text(
                        'FlClash',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textStyle(
                          size: 19,
                          weight: 750,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              if (maxHeight < 100) navigation else Flexible(child: navigation),
            ],
          );
    if (!narrow && maxHeight < 100) {
      body = SingleChildScrollView(child: body);
    }
    Widget content = Padding(
      padding: narrow
          ? const EdgeInsets.all(5)
          : const EdgeInsets.fromLTRB(12, 20, 12, 14),
      child: body,
    );
    if (theme.dockBlur) {
      content = Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment.topLeft,
                  radius: 1,
                  colors: [
                    theme.dockAccentHighlight,
                    theme.accent.withValues(alpha: 0),
                  ],
                  stops: const [0, .58],
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: const Alignment(-.438, -.899),
                  end: const Alignment(.438, .899),
                  colors: [
                    theme.accent2.withValues(alpha: 0),
                    theme.dockAccent2Highlight,
                  ],
                  stops: const [.7, 1],
                ),
              ),
            ),
          ),
          content,
        ],
      );
    }
    Widget surface = DecoratedBox(
      decoration: ShapeDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            SkyThemeData.mixSrgb(
              theme.dockBackground,
              theme.glassSpecularTop,
              .5,
            ),
            theme.dockBackground,
          ],
        ),
        shape: RoundedSuperellipseBorder(borderRadius: radius),
      ),
      child: Padding(padding: const EdgeInsets.all(1), child: content),
    );
    if (theme.dockBlur) {
      surface = ClipRSuperellipse(
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: surface,
        ),
      );
    }
    surface = Container(
      key: ValueKey(narrow ? 'sky-bottom-dock' : 'sky-desktop-dock'),
      decoration: ShapeDecoration(
        shape: RoundedSuperellipseBorder(borderRadius: radius),
        shadows: theme.shadowCard,
      ),
      foregroundDecoration: ShapeDecoration(
        shape: RoundedSuperellipseBorder(
          borderRadius: radius,
          side: BorderSide(color: theme.glassBorder, width: 1),
        ),
      ),
      child: surface,
    );
    if (narrow) return surface;
    return SizedBox(
      width: 228,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: surface,
      ),
    );
  }
}

class _NavigationItem extends StatefulWidget {
  const _NavigationItem({
    super.key,
    required this.destination,
    required this.selected,
    required this.narrow,
    required this.onPressed,
  });

  final SkyDestination destination;
  final bool selected;
  final bool narrow;
  final VoidCallback onPressed;

  @override
  State<_NavigationItem> createState() => _NavigationItemState();
}

class _NavigationItemState extends State<_NavigationItem> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final active = widget.selected;
    final color = active || _hovered ? theme.accentInk : theme.ink2;
    final icon = widget.destination == SkyDestination.tunnel && active
        ? SkyIcons.tunnelFilled
        : widget.destination.icon;
    final label = Text(
      widget.destination.label,
      key: active && widget.destination == SkyDestination.tunnel
          ? const ValueKey('sky-current-destination')
          : null,
      maxLines: widget.narrow ? 1 : null,
      overflow: widget.narrow ? TextOverflow.ellipsis : null,
      style: theme.textStyle(
        size: 15,
        weight: active ? 700 : 600,
        color: color,
        height: widget.narrow ? 1.2 : 1.5,
      ),
    );
    final tile = Container(
      width: widget.narrow ? 24 : 32,
      height: widget.narrow ? 24 : 32,
      decoration: BoxDecoration(
        color: active ? theme.panel : theme.tint,
        borderRadius: BorderRadius.circular(13),
        boxShadow: active ? theme.shadowCard : null,
      ),
      alignment: Alignment.center,
      child: SkyIcon(icon, size: 20, color: active ? theme.accentInk : color),
    );
    return Semantics(
      button: true,
      selected: active,
      label: widget.destination.label,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (value) => setState(() => _hovered = value),
        onShowFocusHighlight: (value) => setState(() => _focused = value),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onPressed();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            constraints: BoxConstraints(minHeight: widget.narrow ? 48 : 0),
            padding: widget.narrow
                ? const EdgeInsets.symmetric(horizontal: 1, vertical: 5)
                : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: active ? null : (_hovered ? theme.panelHover : null),
              gradient: active
                  ? LinearGradient(
                      begin: const Alignment(-.906, -.423),
                      end: const Alignment(.906, .423),
                      colors: [theme.tintStrong, theme.tint],
                    )
                  : null,
              borderRadius: BorderRadius.circular(999),
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: _focused
                  ? Border.all(color: theme.accentInk, width: 2)
                  : (active && theme.isLight
                        ? Border.all(color: theme.activeNavLine)
                        : null),
            ),
            child: widget.narrow
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [tile, const SizedBox(height: 2), label],
                  )
                : Row(
                    children: [
                      tile,
                      const SizedBox(width: 11),
                      Expanded(child: label),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
