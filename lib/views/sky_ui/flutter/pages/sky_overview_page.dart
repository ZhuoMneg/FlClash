import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../models/sky_snapshot.dart';
import '../tokens/sky_theme.dart';
import '../widgets/sky_card.dart';
import '../widgets/sky_chip.dart';
import '../widgets/sky_icons.dart';
import '../widgets/sky_switch.dart';

typedef SkyOverviewDispatch =
    void Function(String action, Map<String, Object?> args);

class SkyOverviewPage extends StatelessWidget {
  const SkyOverviewPage({
    super.key,
    required this.snapshot,
    required this.onDispatch,
    required this.onOpenTunnel,
  });

  final SkySnapshotData snapshot;
  final SkyOverviewDispatch onDispatch;
  final VoidCallback onOpenTunnel;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 940),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final stacked = width <= 600;
            final traffic = _TrafficCard(
              key: const ValueKey('sky-overview-traffic'),
              snapshot: snapshot,
              rateSize: (width * .021).clamp(22, 30),
              stacked: stacked,
            );
            final takeover = _TakeoverStack(
              key: const ValueKey('sky-overview-takeover'),
              snapshot: snapshot,
              onDispatch: onDispatch,
            );
            return Column(
              spacing: 16,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Hero(
                  snapshot: snapshot,
                  onDispatch: onDispatch,
                  width: width,
                  stacked: stacked,
                ),
                Semantics(
                  key: const ValueKey('sky-overview-controls'),
                  label: '流量与接管',
                  child: stacked
                      ? Column(
                          spacing: 16,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [traffic, takeover],
                        )
                      : IntrinsicHeight(
                          child: Row(
                            spacing: 16,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: traffic),
                              Expanded(child: takeover),
                            ],
                          ),
                        ),
                ),
                _ModeCard(
                  mode: snapshot.mode,
                  onChanged: (mode) => onDispatch('mode', {'mode': mode.name}),
                ),
                _TunnelBar(
                  snapshot: snapshot,
                  mobile: stacked,
                  onOpen: onOpenTunnel,
                  onToggle: (enabled) =>
                      onDispatch('tunnelToggle', {'enabled': enabled}),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

RoundedSuperellipseBorder _shape(
  double radius, [
  BorderSide side = BorderSide.none,
]) => RoundedSuperellipseBorder(
  borderRadius: BorderRadius.all(Radius.circular(radius)),
  side: side,
);

class _Hero extends StatefulWidget {
  const _Hero({
    required this.snapshot,
    required this.onDispatch,
    required this.width,
    required this.stacked,
  });

  final SkySnapshotData snapshot;
  final SkyOverviewDispatch onDispatch;
  final double width;
  final bool stacked;

  @override
  State<_Hero> createState() => _HeroState();
}

class _HeroState extends State<_Hero> with TickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  );
  late final _opacity = AnimationController(
    vsync: this,
    value: widget.snapshot.running ? 1 : 0,
    duration: const Duration(milliseconds: 550),
  )..addStatusListener(_visibilityChanged);
  late final _fade = CurvedAnimation(parent: _opacity, curve: Curves.ease);
  late final _fiberPainter = _FiberPainter(_motion, () => _seconds);
  double _elapsedBeforeStop = 0;
  bool _reducedMotion = false;

  double get _seconds =>
      _elapsedBeforeStop +
      (_motion.lastElapsedDuration?.inMicroseconds ?? 0) / 1000000;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    _syncMotion();
  }

  @override
  void didUpdateWidget(_Hero oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.snapshot.running != widget.snapshot.running) _syncMotion();
  }

  void _syncMotion() {
    final running = widget.snapshot.running;
    if (running && !_reducedMotion) {
      if (!_motion.isAnimating) _motion.repeat();
    } else if (_motion.isAnimating) {
      _elapsedBeforeStop = _seconds;
      _motion.stop(canceled: false);
    }
    if (_reducedMotion) {
      _opacity.value = running ? 1 : 0;
    } else if (running) {
      _opacity.forward();
    } else {
      _opacity.reverse();
    }
  }

  void _visibilityChanged(AnimationStatus status) {
    if (status == AnimationStatus.dismissed) setState(() {});
  }

  @override
  void dispose() {
    _fade.dispose();
    _opacity.dispose();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final snapshot = widget.snapshot;
    final mobile = widget.stacked;
    final visible = snapshot.running || !_opacity.isDismissed;
    final edge = theme.compact
        ? 16.0
        : mobile
        ? 14.0
        : 30.0;
    final disc = mobile ? 58.0 : 78.0;
    final gap = mobile ? 8.0 : 24.0;
    final actionWidth = mobile ? 132.0 : 152.0;
    final infoWidth = widget.width - 2 * (edge + 1) - gap - actionWidth;
    final vertical = infoWidth < 120;
    final information = _information(theme, mobile);
    final shape = _shape(SkyThemeData.radius, BorderSide(color: theme.line));
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: theme.panel,
        shape: shape,
        shadows: theme.shadowCard,
      ),
      child: ClipRSuperellipse(
        borderRadius: shape.borderRadius,
        child: Stack(
          children: [
            if (visible)
              Positioned.fill(
                child: IgnorePointer(
                  child: FadeTransition(
                    opacity: _fade.drive(
                      Tween<double>(begin: 0, end: theme.isLight ? .48 : 1),
                    ),
                    child: RepaintBoundary(
                      child: ShaderMask(
                        blendMode: BlendMode.dstIn,
                        shaderCallback: (bounds) =>
                            (widget.stacked
                                    ? const LinearGradient(
                                        colors: [
                                          Color(0x00000000),
                                          Color(0xff000000),
                                        ],
                                        stops: [.49, .63],
                                      )
                                    : const LinearGradient(
                                        colors: [
                                          Color(0x00000000),
                                          Color(0x52000000),
                                          Color(0xff000000),
                                        ],
                                        stops: [.22, .34, .48],
                                      ))
                                .createShader(bounds),
                        child: CustomPaint(
                          key: const ValueKey('sky-overview-fibers'),
                          painter: _fiberPainter,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Container(
              constraints: const BoxConstraints(minHeight: 166),
              padding: EdgeInsets.symmetric(
                horizontal: edge + 1,
                vertical:
                    (theme.compact
                        ? 14
                        : mobile
                        ? 18
                        : 15) +
                    1,
              ),
              child: Flex(
                direction: vertical ? Axis.vertical : Axis.horizontal,
                mainAxisSize: vertical ? MainAxisSize.min : MainAxisSize.max,
                crossAxisAlignment: vertical
                    ? CrossAxisAlignment.stretch
                    : CrossAxisAlignment.center,
                spacing: gap,
                children: [
                  if (vertical) information else Expanded(child: information),
                  SizedBox(
                    width: actionWidth,
                    child: Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      children: [
                        if (visible)
                          Positioned(
                            width: disc * 1.5,
                            height: disc * 1.5,
                            child: IgnorePointer(
                              child: FadeTransition(
                                opacity: _fade,
                                child: RepaintBoundary(
                                  child: CustomPaint(
                                    painter: _OrbitPainter(
                                      _motion,
                                      disc,
                                      () => _seconds,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        _OverviewAction(
                          key: const ValueKey('sky-overview-power'),
                          label: snapshot.running ? '停止运行' : '启动运行',
                          toggled: snapshot.running,
                          onTap: () => widget.onDispatch('power', {
                            'enabled': !snapshot.running,
                          }),
                          builder: (hovered, pressed, focused) =>
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 240),
                                curve: SkyThemeData.easeOut,
                                transformAlignment: Alignment.center,
                                transform: pressed
                                    ? (Matrix4.identity()
                                        ..scaleByDouble(.94, .94, 1, 1))
                                    : Matrix4.translationValues(
                                        0,
                                        hovered ? -2 : 0,
                                        0,
                                      ),
                                width: disc,
                                height: disc,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: snapshot.running
                                      ? theme.accent
                                      : theme.panel,
                                  border: Border.all(
                                    color: focused
                                        ? theme.accentInk
                                        : theme.lineStrong,
                                  ),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x2415528e),
                                      blurRadius: 8,
                                      offset: Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: SkyIcon(
                                  SkyIcons.power,
                                  size: 30,
                                  strokeWidth: 2.2,
                                  color: snapshot.running
                                      ? theme.accentFg
                                      : theme.accentInk,
                                ),
                              ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _information(SkyThemeData theme, bool mobile) {
    final snapshot = widget.snapshot;
    final exit = currentExit(snapshot);
    final nameSize = mobile ? 21.0 : (widget.width * .022).clamp(24.0, 32.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '当前出站',
              style: theme.textStyle(size: 14, weight: 650, height: 1.5),
            ),
            SkyChip(
              label: snapshot.running ? '运行中' : '已停止',
              tone: snapshot.running ? SkyChipTone.good : SkyChipTone.neutral,
              showDot: true,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          exit.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textStyle(
            size: nameSize,
            weight: 750,
            height: 1.2,
            letterSpacing: -.01 * nameSize,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          exit.detail,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textStyle(size: 13, color: theme.ink2, height: 1.5),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: widget.width <= 380 ? 14 : 26,
          runSpacing: 8,
          children: [
            _Metric(label: '出口 IP', child: _exitIp(theme, exit.ip)),
            _Metric(
              label: '本次运行时长',
              child: Text(
                fmtUptime(snapshot.startedAt, snapshot.running),
                style: _metricStyle(theme),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _exitIp(SkyThemeData theme, String? ip) {
    final snapshot = widget.snapshot;
    final dim = theme.textStyle(size: 14, color: theme.ink3, height: 1.5);
    if (!snapshot.running || snapshot.safeMode) return Text('—', style: dim);
    void refresh() => widget.onDispatch('refreshExit', const {});
    if (ip != null && ip.isNotEmpty) {
      return _OverviewAction(
        key: const ValueKey('sky-overview-refresh-exit'),
        label: '刷新出口 IP',
        onTap: refresh,
        builder: (hovered, _, focused) => Text(
          snapshot.hideIp ? '•••••' : ip,
          style: _metricStyle(
            theme,
          ).copyWith(color: hovered || focused ? theme.accentInk : theme.ink),
        ),
      );
    }
    if (snapshot.exitPhase == SkyExitPhase.failed) {
      return Wrap(
        spacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('查询失败', style: dim),
          _OverviewAction(
            key: const ValueKey('sky-overview-refresh-exit'),
            onTap: refresh,
            builder: (_, _, _) => Text(
              '重试',
              style: theme.textStyle(
                size: 14,
                color: theme.accentInk,
                weight: 600,
              ),
            ),
          ),
        ],
      );
    }
    return Text('查询中…', style: dim);
  }

  TextStyle _metricStyle(SkyThemeData theme) =>
      theme.textStyle(size: 15, weight: 700, height: 1.5, tabularFigures: true);
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    spacing: 2,
    children: [
      Text(
        label,
        style: SkyTheme.of(
          context,
        ).textStyle(size: 12, color: SkyTheme.of(context).ink3, height: 1.5),
      ),
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 30),
        child: Align(
          widthFactor: 1,
          heightFactor: 1,
          alignment: Alignment.centerLeft,
          child: child,
        ),
      ),
    ],
  );
}

class _TrafficCard extends StatelessWidget {
  const _TrafficCard({
    super.key,
    required this.snapshot,
    required this.rateSize,
    required this.stacked,
  });

  final SkySnapshotData snapshot;
  final double rateSize;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    Widget row(bool upload) {
      final rate = fmtSpeed(upload ? snapshot.up : snapshot.down);
      final total = fmtBytes(upload ? snapshot.totalUp : snapshot.totalDown);
      final content = Padding(
        padding: EdgeInsets.symmetric(horizontal: theme.trafficRowInset),
        child: Row(
          spacing: 12,
          children: [
            _TileIcon(
              icon: upload ? SkyIcons.up : SkyIcons.down,
              color: upload ? theme.good : theme.downloadInk,
              background: theme.goodBg,
            ),
            Expanded(
              child: _RowText(
                title: upload ? '上传' : '下载',
                subtitle: '累计 $total',
              ),
            ),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: rate.value),
                  TextSpan(
                    text: ' ${rate.unit}',
                    style: theme.textStyle(
                      size: 12,
                      weight: 500,
                      color: theme.ink3,
                      letterSpacing: 0,
                    ),
                  ),
                ],
              ),
              textAlign: TextAlign.right,
              style: theme.textStyle(
                size: rateSize,
                weight: 700,
                height: 1.2,
                letterSpacing: -.015 * rateSize,
                tabularFigures: true,
              ),
            ),
          ],
        ),
      );
      return stacked
          ? ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 65),
              child: IntrinsicHeight(child: content),
            )
          : Expanded(child: content);
    }

    return SkyCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          row(true),
          const SizedBox(height: 14),
          row(false),
        ],
      ),
    );
  }
}

class _TakeoverStack extends StatelessWidget {
  const _TakeoverStack({
    super.key,
    required this.snapshot,
    required this.onDispatch,
  });

  final SkySnapshotData snapshot;
  final SkyOverviewDispatch onDispatch;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    Widget row(
      String key,
      String title,
      String subtitle,
      SkyIcons icon,
      bool enabled,
    ) {
      return DecoratedBox(
        decoration: ShapeDecoration(
          color: theme.panel,
          shape: _shape(SkyThemeData.radiusSm, BorderSide(color: theme.line)),
          shadows: theme.shadowCard,
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: theme.compact ? 17 : 21,
            vertical: theme.compact ? 15 : 17,
          ),
          child: Row(
            spacing: 12,
            children: [
              _TileIcon(
                icon: icon,
                color: theme.good,
                background: theme.goodBg,
              ),
              Expanded(
                child: _RowText(title: title, subtitle: subtitle),
              ),
              SkySwitch(
                label: title,
                value: enabled,
                onChanged: (value) =>
                    onDispatch('takeover', {'key': key, 'enabled': value}),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      spacing: 12,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row(
          'sysProxy',
          '系统代理',
          '127.0.0.1:${snapshot.mixedPort}',
          SkyIcons.globe,
          snapshot.sysProxy,
        ),
        row('tun', '虚拟网卡', '接管系统网络流量', SkyIcons.lan, snapshot.tun),
      ],
    );
  }
}

class _TileIcon extends StatelessWidget {
  const _TileIcon({
    required this.icon,
    required this.color,
    required this.background,
  });

  final SkyIcons icon;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) => Container(
    width: 42,
    height: 42,
    alignment: Alignment.center,
    decoration: ShapeDecoration(color: background, shape: _shape(16)),
    child: SkyIcon(icon, color: color),
  );
}

class _RowText extends StatelessWidget {
  const _RowText({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: theme.textStyle(size: 14, weight: 700, height: 1.5)),
        Text(
          subtitle,
          style: theme.textStyle(size: 12, color: theme.ink3, height: 1.5),
        ),
      ],
    );
  }
}

class _ModeCard extends StatefulWidget {
  const _ModeCard({required this.mode, required this.onChanged});

  final SkyOutboundMode mode;
  final ValueChanged<SkyOutboundMode> onChanged;

  @override
  State<_ModeCard> createState() => _ModeCardState();
}

class _ModeCardState extends State<_ModeCard> {
  final _focusNodes = [for (final _ in SkyOutboundMode.values) FocusNode()];

  void _select(int index) {
    const options = SkyOutboundMode.values;
    final item = index % options.length;
    _focusNodes[item].requestFocus();
    widget.onChanged(options[item]);
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final index = _focusNodes.indexWhere((node) => node.hasFocus);
    if (index == -1) return KeyEventResult.ignored;
    final target = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowUp => index - 1,
      LogicalKeyboardKey.arrowRight ||
      LogicalKeyboardKey.arrowDown => index + 1,
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => SkyOutboundMode.values.length - 1,
      _ => null,
    };
    if (target == null) return KeyEventResult.ignored;
    _select(target);
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    for (final node in _focusNodes) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final mode = widget.mode;
    return SkyCard(
      child: Column(
        spacing: 12,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '出站模式',
            style: theme.textStyle(
              size: 13,
              weight: 600,
              color: theme.ink2,
              height: 1.5,
            ),
          ),
          Focus(
            canRequestFocus: false,
            onKeyEvent: _handleKey,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: theme.panel,
                shape: _shape(999, BorderSide(color: theme.line)),
              ),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Row(
                  spacing: 2,
                  children: [
                    for (final option in SkyOutboundMode.values)
                      Expanded(
                        child: _OverviewAction(
                          focusNode: _focusNodes[option.index],
                          skipTraversal: mode != option,
                          selected: mode == option,
                          onTap: () => _select(option.index),
                          builder: (hovered, pressed, focused) {
                            final selected = mode == option;
                            return AnimatedScale(
                              duration: const Duration(milliseconds: 220),
                              curve: SkyThemeData.easeOut,
                              scale: pressed ? .97 : 1,
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                constraints: const BoxConstraints(
                                  minHeight: 38,
                                ),
                                alignment: Alignment.center,
                                decoration: ShapeDecoration(
                                  color: selected
                                      ? theme.accent
                                      : hovered
                                      ? theme.panelHover
                                      : theme.panel,
                                  shape: _shape(
                                    999,
                                    focused
                                        ? BorderSide(color: theme.accentInk)
                                        : BorderSide.none,
                                  ),
                                  shadows: selected
                                      ? [
                                          BoxShadow(
                                            color: theme.primaryShadow,
                                            blurRadius: 8,
                                            offset: const Offset(0, 2),
                                          ),
                                        ]
                                      : null,
                                ),
                                child: Text(
                                  option.label,
                                  style: theme.textStyle(
                                    size: 14,
                                    weight: selected ? 600 : 500,
                                    color: selected
                                        ? theme.accentFg
                                        : hovered
                                        ? theme.accentInk
                                        : theme.ink2,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Text(
            mode.description,
            style: theme.textStyle(size: 13, color: theme.ink2, height: 1.5),
          ),
        ],
      ),
    );
  }
}

class _TunnelBar extends StatelessWidget {
  const _TunnelBar({
    required this.snapshot,
    required this.mobile,
    required this.onOpen,
    required this.onToggle,
  });

  final SkySnapshotData snapshot;
  final bool mobile;
  final VoidCallback onOpen;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    final wg = tunnelStatus(snapshot);
    final tone = switch (wg.tone) {
      SkyTunnelTone.good => SkyChipTone.good,
      SkyTunnelTone.warn => SkyChipTone.warn,
      SkyTunnelTone.bad => SkyChipTone.bad,
      SkyTunnelTone.neutral => SkyChipTone.neutral,
    };
    return SkyCard(
      padding: EdgeInsets.zero,
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: _OverviewAction(
              key: const ValueKey('sky-overview-tunnel-link'),
              onTap: onOpen,
              builder: (hovered, pressed, focused) => DecoratedBox(
                decoration: ShapeDecoration(
                  color: hovered || pressed ? theme.panelHover : null,
                  shape: _shape(
                    SkyThemeData.radius,
                    focused
                        ? BorderSide(color: theme.accentInk)
                        : BorderSide.none,
                  ),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: mobile ? 12 : 22,
                    vertical: 12,
                  ),
                  child: Row(
                    spacing: mobile ? 8 : 12,
                    children: [
                      _TileIcon(
                        icon: wg.peer == null
                            ? SkyIcons.tunnel
                            : SkyIcons.tunnelFilled,
                        color: theme.accentInk,
                        background: theme.tint,
                      ),
                      Expanded(
                        child: Column(
                          spacing: 2,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 10,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  '隧道',
                                  style: theme.textStyle(
                                    size: 14,
                                    weight: 700,
                                    height: 1.5,
                                    color: hovered
                                        ? theme.accentInk
                                        : theme.ink,
                                  ),
                                ),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: SkyChip(label: wg.label, tone: tone),
                                ),
                              ],
                            ),
                            Text(
                              tunnelDisplay(wg),
                              style: theme.textStyle(
                                size: 12,
                                color: theme.ink2,
                                height: 1.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!mobile) SkyIcon(SkyIcons.chev, color: theme.ink3),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(right: mobile ? 12 : 20),
            child: SkySwitch(
              label: 'WireGuard 隧道',
              value: wg.ready && snapshot.tunnel.enabled,
              onChanged: wg.ready ? onToggle : (_) => onOpen(),
            ),
          ),
        ],
      ),
    );
  }
}

class _OverviewAction extends StatefulWidget {
  const _OverviewAction({
    super.key,
    this.label,
    this.selected,
    this.toggled,
    this.focusNode,
    this.skipTraversal = false,
    required this.onTap,
    required this.builder,
  });

  final String? label;
  final bool? selected;
  final bool? toggled;
  final FocusNode? focusNode;
  final bool skipTraversal;
  final VoidCallback onTap;
  final Widget Function(bool hovered, bool pressed, bool focused) builder;

  @override
  State<_OverviewAction> createState() => _OverviewActionState();
}

class _OverviewActionState extends State<_OverviewAction> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.label,
    button: widget.toggled == null,
    toggled: widget.toggled,
    selected: widget.selected,
    onTap: widget.onTap,
    child: FocusableActionDetector(
      focusNode: widget.focusNode,
      skipTraversal: widget.skipTraversal,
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
            widget.onTap();
            return null;
          },
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: widget.builder(_hovered, _pressed, _focused),
      ),
    ),
  );
}

class _FiberPainter extends CustomPainter {
  _FiberPainter(Listenable clock, this.elapsed) : super(repaint: clock);

  final double Function() elapsed;
  static const _delays = [
    -.3,
    -1.7,
    -3.1,
    -.9,
    -2.4,
    -3.9,
    -1.3,
    -2.8,
    -4.2,
    -.6,
  ];
  static const _opacities = [1.0, .62, .26];
  static final _fibers = [
    _line(210, 14, 380, 4, 560, 12, 710, 46, 794, 74),
    _line(245, 38, 410, 18, 575, 44, 705, 64, 790, 80),
    _line(265, 64, 430, 82, 585, 38, 718, 68, 795, 84),
    _line(250, 92, 415, 112, 575, 72, 715, 86, 795, 90),
    _line(275, 118, 435, 98, 590, 132, 722, 108, 796, 98),
    _line(240, 144, 415, 162, 580, 126, 712, 116, 792, 104),
    _line(205, 168, 395, 178, 585, 156, 720, 128, 796, 108),
    _line(944, 14, 898, 12, 868, 28, 852, 54, 842, 78),
    _line(944, 76, 904, 60, 882, 68, 864, 78, 846, 90),
    _line(944, 160, 902, 174, 872, 150, 854, 124, 842, 102),
  ];
  static final _lengths = _fibers
      .map((path) => path.computeMetrics().single)
      .toList();

  static Path _line(
    double x0,
    double y0,
    double x1,
    double y1,
    double x2,
    double y2,
    double x,
    double y,
    double x3,
    double y3,
  ) => Path()
    ..moveTo(x0, y0)
    ..cubicTo(x1, y1, x2, y2, x, y)
    ..cubicTo(2 * x - x2, 2 * y - y2, x3, y3, 834, 90);

  @override
  void paint(Canvas canvas, Size size) {
    final seconds = elapsed();
    canvas.save();
    canvas.scale(size.width / 940, size.height / 180);
    final pulse = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.05
      ..strokeCap = StrokeCap.round;
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.05
      ..strokeCap = StrokeCap.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.25);
    for (final fiber in _fibers) {
      canvas.drawPath(fiber, pulse..color = const Color(0x382898ff));
    }
    for (final (index, metric) in _lengths.indexed) {
      for (final (tail, opacity) in _opacities.indexed) {
        final phase = ((seconds - _delays[index] - tail * .125) % 4.6) / 4.6;
        final offset = -12 + 113.3 * phase;
        final start = math.max(0.0, offset) * metric.length / 100;
        final end = math.min(100.0, offset + 4.2) * metric.length / 100;
        if (start >= end) continue;
        final dash = metric.extractPath(start, end);
        canvas.drawPath(
          dash,
          glow..color = const Color(0xff62caff).withValues(alpha: opacity),
        );
        canvas.drawPath(
          dash,
          pulse..color = const Color(0xff2898ff).withValues(alpha: opacity),
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FiberPainter oldDelegate) =>
      oldDelegate.elapsed != elapsed;
}

class _OrbitPainter extends CustomPainter {
  _OrbitPainter(Listenable clock, this.disc, this.elapsed)
    : super(repaint: clock);

  final double disc;
  final double Function() elapsed;

  static final _outer = Path()
    ..moveTo(6, 60)
    ..arcToPoint(const Offset(108, 35), radius: const Radius.circular(54));
  static final _inner = Path()
    ..moveTo(107, 60)
    ..arcToPoint(const Offset(18, 81), radius: const Radius.circular(47));
  static final _outerInk = ui.Gradient.linear(
    const Offset(0, 60),
    const Offset(114, 60),
    const [Color(0x0039aaff), Color(0xff39aaff)],
  );
  static final _innerInk = ui.Gradient.linear(
    const Offset(120, 60),
    const Offset(13, 60),
    const [Color(0x0039aaff), Color(0xff72c9ff)],
  );

  @override
  void paint(Canvas canvas, Size size) {
    final seconds = elapsed();
    final center = size.center(Offset.zero);
    final ripple = Curves.easeOut.transform(
      (seconds % 3.2 / (3.2 * .85)).clamp(0, 1),
    );
    canvas.drawCircle(
      center,
      (disc / 2 + 1) * (1 + .48 * ripple),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = const Color(0xff55aeff).withValues(alpha: .5 * (1 - ripple)),
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.5;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(disc * 1.46 / 120);
    for (final (path, ink, angle) in [
      (_outer, _outerInk, seconds / 9),
      (_inner, _innerInk, -seconds / 6),
    ]) {
      canvas.save();
      canvas.rotate(2 * math.pi * (angle % 1));
      canvas.translate(-60, -60);
      canvas.drawPath(path, paint..shader = ink);
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OrbitPainter oldDelegate) =>
      oldDelegate.disc != disc || oldDelegate.elapsed != elapsed;
}
