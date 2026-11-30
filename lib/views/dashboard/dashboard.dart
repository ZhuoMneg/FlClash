import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'edit.dart';
import 'layout.dart';
import 'style.dart';
import 'widget_registry.dart';
import 'widgets/widgets.dart';

const _overviewWidth = 940.0;

class DashboardView extends ConsumerStatefulWidget {
  const DashboardView({super.key, this.platform});

  /// The host's platform when null.
  final SupportPlatform? platform;

  @override
  ConsumerState<DashboardView> createState() => _DashboardViewState();
}

class _DashboardViewState extends ConsumerState<DashboardView> {
  var _editing = false;
  final _cardKeys = <DashboardWidget, GlobalKey>{};
  late final ScrollController _controller;

  @override
  void initState() {
    super.initState();
    _controller = sheetScrollController(context);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _setEditing(bool editing) {
    setState(() => _editing = editing);
  }

  GlobalKey _cardKeyOf(DashboardWidget widget) =>
      _cardKeys.putIfAbsent(widget, GlobalKey.new);

  @override
  Widget build(BuildContext context) {
    final platform = widget.platform ?? SupportPlatform.currentPlatform;
    final viewSize = ref.watch(viewSizeProvider);
    final sideWidth = ref.watch(sideWidthProvider);
    final scale = math.max(1.0, MediaQuery.textScalerOf(context).scale(1));
    final size = Size(viewSize.width - sideWidth, viewSize.height) / scale;
    final editable =
        platform != SupportPlatform.Windows &&
        !DashboardDensity.of(size).isDesktop;
    if (!editable) {
      _editing = false;
    }
    final editing = _editing;
    final gap = cardSpacingOf(context, ref.watch(viewModeProvider));
    final appLocalizations = context.appLocalizations;
    // The providers learn a resize a frame late, too late for the cards.
    final body = LayoutBuilder(
      builder: (context, constraints) {
        final room = constraints.biggest / scale;
        final automatic = DashboardDensity.of(room);
        final layout =
            platform == SupportPlatform.Windows && !automatic.isDesktop
            ? DashboardDensity.compact
            : automatic;
        return DashboardDensityScope(
          density: layout,
          scale: scale,
          child: layout.isDesktop
              ? _DesktopDashboard(
                  platform: platform,
                  gap: platform == SupportPlatform.Windows ? 16 : gap,
                  narrow: platform == SupportPlatform.Windows
                      ? room.width - (room.width <= 600 ? 32 : 64) <= 600
                      : room.width < 540,
                )
              : _MobileDashboard(
                  controller: _controller,
                  platform: platform,
                  gap: gap,
                  editing: editing,
                  cardKeyOf: _cardKeyOf,
                  onDone: () => _setEditing(false),
                ),
        );
      },
    );
    if (platform == SupportPlatform.Windows) return body;
    return Scaffold(
      backgroundColor: DashboardColors.of(context).page,
      title: editing
          ? appLocalizations.editDashboard
          : appLocalizations.dashboard,
      actions: [
        if (!editing) const LiveStatusButton(),
        if (editable && !editing)
          AppBarActionButton(
            data: IconButtonData(
              glyph: AppGlyphs.edit,
              tooltip: appLocalizations.editDashboard,
              onPressed: () => _setEditing(true),
            ),
          ),
      ],
      confirmationAction: editing
          ? IconButtonData(
              glyph: AppGlyphs.check,
              tooltip: appLocalizations.done,
              onPressed: () => _setEditing(false),
            )
          : null,
      body: body,
    );
  }
}

class _DesktopDashboard extends StatelessWidget {
  const _DesktopDashboard({
    required this.platform,
    required this.gap,
    required this.narrow,
  });

  final bool narrow;

  final SupportPlatform platform;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final density = DashboardDensityScope.of(context);
    final compact = density.isCompact;
    final scale = DashboardDensityScope.scaleOf(context);
    final windows = platform == SupportPlatform.Windows;
    final inset = MediaQuery.sizeOf(context).width <= 600 ? 16.0 : 32.0;
    final base = windows
        ? EdgeInsets.fromLTRB(
            inset,
            inset == 16 ? 16 : 24,
            inset,
            32 + context.bottomInset,
          )
        : EdgeInsetsDirectional.fromSTEB(
            16,
            context.contentTopPadding,
            24,
            24 + MediaQuery.paddingOf(context).bottom,
          );
    final controlHeight =
        (windows
            ? 74.0
            : compact
            ? 68.0
            : 74.0) *
        scale;
    final controls =
        DashboardWidget.networkTakeover.platforms.contains(platform)
        ? const Column(
            spacing: 12,
            children: [
              Expanded(child: NetworkTakeoverTile(TakeoverSwitch.systemProxy)),
              Expanded(child: NetworkTakeoverTile(TakeoverSwitch.tun)),
            ],
          )
        : const VpnTile();
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: base,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _overviewWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: gap,
            children: [
              SizedBox(
                height: 166 * scale,
                child: _OnScreen(
                  child: RepaintBoundary(
                    child: CurrentOutboundCard.overview(
                      showLiveStatus: windows,
                    ),
                  ),
                ),
              ),
              if (narrow) ...[
                SizedBox(
                  height: controlHeight * 2 + 12,
                  child: const TrafficOverviewCard(),
                ),
                SizedBox(height: controlHeight * 2 + 12, child: controls),
              ] else
                SizedBox(
                  height: controlHeight * 2 + 12,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: gap,
                    children: [
                      const Expanded(
                        child: RepaintBoundary(child: TrafficOverviewCard()),
                      ),
                      Expanded(child: controls),
                    ],
                  ),
                ),
              const RepaintBoundary(child: OutboundModeBar()),
              if (platform == SupportPlatform.Windows)
                SizedBox(height: 70 * scale, child: const NetworkTunnelTile()),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileDashboard extends ConsumerWidget {
  const _MobileDashboard({
    required this.controller,
    required this.platform,
    required this.gap,
    required this.editing,
    required this.cardKeyOf,
    required this.onDone,
  });

  final ScrollController controller;
  final SupportPlatform platform;
  final double gap;
  final bool editing;
  final GlobalKey Function(DashboardWidget widget) cardKeyOf;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved = ref.watch(
      dashboardStateProvider.select((state) => state.dashboardWidgets),
    );
    final top = context.contentTopPadding;
    final bottom = 16 + context.bottomInset;
    return CustomScrollView(
      controller: controller,
      // A viewport per card lays them all out and holds the scroll end still.
      scrollCacheExtent: editing
          ? ScrollCacheExtent.viewport(DashboardWidget.values.length.toDouble())
          : null,
      slivers: [
        SliverLayoutBuilder(
          builder: (context, constraints) {
            final side = dashboardMobileSideOf(constraints.crossAxisExtent);
            final widgets = [
              for (final widget in saved)
                if (widget.platforms.contains(platform)) widget,
            ];
            if (editing) {
              return DashboardEditor(
                platform: platform,
                widgets: widgets,
                cardKeyOf: cardKeyOf,
                padding: EdgeInsets.fromLTRB(side, top, side, bottom),
                gap: gap,
                onDone: onDone,
              );
            }
            return SliverPadding(
              padding: EdgeInsets.fromLTRB(side, top, side, bottom),
              // A lazy list estimates the cards it has not laid out from the
              // ones it has; cards this uneven move the scroll end as it goes.
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: gap,
                  children: [
                    for (final widget in widgets)
                      _OnScreen(
                        child: RepaintBoundary(
                          key: cardKeyOf(widget),
                          child: widget.card,
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Stops a card's tickers, polls and provider updates out of view, where an
/// update still costs Impeller a frame of the whole screen.
class _OnScreen extends StatefulWidget {
  const _OnScreen({required this.child});

  final Widget child;

  @override
  State<_OnScreen> createState() => _OnScreenState();
}

class _OnScreenState extends State<_OnScreen> {
  ScrollPosition? _position;
  var _shown = true;
  var _checkPending = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _position) {
      _position?.removeListener(_checkAfterLayout);
      _position = position?..addListener(_checkAfterLayout);
    }
  }

  @override
  void dispose() {
    _position?.removeListener(_checkAfterLayout);
    super.dispose();
  }

  // Only layout places the card, and a card above can move it unscrolled.
  void _checkAfterLayout() {
    if (_checkPending) {
      return;
    }
    _checkPending = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _checkPending = false;
      _check();
    });
  }

  void _check() {
    final box = mounted ? context.findRenderObject() : null;
    if (box is! RenderBox || !box.hasSize || !box.attached) {
      return;
    }
    final RenderObject? viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport is! RenderBox) {
      return;
    }
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(viewport),
      Offset.zero & box.size,
    );
    final shown = rect.overlaps(Offset.zero & viewport.size);
    if (shown != _shown) {
      setState(() => _shown = shown);
    }
  }

  @override
  Widget build(BuildContext context) {
    _checkAfterLayout();
    return TickerMode(enabled: _shown, child: widget.child);
  }
}
