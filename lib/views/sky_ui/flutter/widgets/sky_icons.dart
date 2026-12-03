import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:path_parsing/path_parsing.dart';

import '../tokens/sky_theme.dart';

enum SkyIcons {
  home,
  globe,
  file,
  split,
  pulse,
  sliders,
  alert,
  tunnel,
  tunnelFilled,
  gear,
  arrowDown,
  check,
  x,
  chev,
  up,
  down,
  lan,
  power,
  refresh,
  bolt,
  star,
  plus,
  link,
  code,
  copy,
  search,
  arrowUp,
  trash,
  edit,
  qrCode,
  filter,
  play,
  pause,
  terminal,
}

class SkyIcon extends StatelessWidget {
  const SkyIcon(
    this.icon, {
    super.key,
    this.size = 18,
    this.color,
    this.quarterTurns = 0,
    this.strokeWidth = 1.8,
    this.filled = false,
  });

  final SkyIcons icon;
  final double size;
  final Color? color;
  final int quarterTurns;
  final double strokeWidth;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final ink =
        color ??
        context.dependOnInheritedWidgetOfExactType<IconTheme>()?.data.color ??
        SkyTheme.of(context).ink2;
    return RotatedBox(
      quarterTurns: quarterTurns,
      child: CustomPaint(
        size: Size.square(size),
        painter: _SkyIconPainter(icon, ink, strokeWidth, filled),
      ),
    );
  }
}

class _SkyIconPainter extends CustomPainter {
  _SkyIconPainter(this.icon, this.color, this.strokeWidth, this.filled);

  final SkyIcons icon;
  final Color color;
  final double strokeWidth;
  final bool filled;

  static final Map<SkyIcons, List<Path>> _paths = {
    SkyIcons.edit: _parse([
      'M13.5 6.5l4 4M4 20l4.5-1 11-11a2.8 2.8 0 0 0-4-4l-11 11L4 20z',
    ]),
    SkyIcons.qrCode: _parse([
      'M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h3v3h3M14 20h2M20 14v1M20 19v1',
    ]),
    SkyIcons.plus: _parse(['M12 5v14M5 12h14']),
    SkyIcons.filter: _parse(['M3 4h18l-7 8v6l-4 2v-8z']),
    SkyIcons.play: _parse(['M8 5l12 7-12 7z']),
    SkyIcons.pause: _parse(['M9 5v14M15 5v14']),
    SkyIcons.terminal: _parse(['M4 5h16v14H4zM7 9l3 3-3 3M13 15h4']),
    SkyIcons.link: _parse([
      'M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1',
    ]),
    SkyIcons.code: _parse(['m8 7-5 5 5 5M16 7l5 5-5 5M14 4l-4 16']),
    SkyIcons.copy: _parse([
      'M10 8H18A2 2 0 0 1 20 10V18A2 2 0 0 1 18 20H10A2 2 0 0 1 8 18V10A2 2 0 0 1 10 8Z',
      'M16 8V5a1 1 0 0 0-1-1H5a1 1 0 0 0-1 1v10a1 1 0 0 0 1 1h3',
    ]),
    SkyIcons.search: _parse([
      'M4 11a7 7 0 1 0 14 0a7 7 0 1 0-14 0',
      'm20 20-3.5-3.5',
    ]),
    SkyIcons.arrowUp: _parse(['m6 14 6-6 6 6']),
    SkyIcons.trash: _parse([
      'M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3',
    ]),
    SkyIcons.home: _parse([
      'M3 10.5 12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z',
    ]),
    SkyIcons.globe: _parse([
      'M3 12a9 9 0 1 0 18 0a9 9 0 1 0-18 0',
      'M3 12h18M12 3c2.5 2.6 3.8 5.6 3.8 9s-1.3 6.4-3.8 9c-2.5-2.6-3.8-5.6-3.8-9S9.5 5.6 12 3z',
    ]),
    SkyIcons.file: _parse([
      'M14 3H6a1 1 0 0 0-1 1v16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1V8z',
      'M14 3v5h5M8.5 13h7M8.5 17h5',
    ]),
    SkyIcons.split: _parse([
      'M6 3v6a4 4 0 0 0 4 4h4a4 4 0 0 1 4 4v4M18 3v6a4 4 0 0 1-4 4',
      'm3 6 3-3 3 3M15 6l3-3 3 3',
    ]),
    SkyIcons.pulse: _parse(['M3 12h4l2.5-6 5 12L17 12h4']),
    SkyIcons.sliders: _parse(['M4 7h16M4 17h16M9 4v6M15 14v6']),
    SkyIcons.alert: _parse(['M12 3 2 20h20z', 'M12 10v4M12 17.5h.01']),
    SkyIcons.tunnel: _parse([
      'M4 18.5V12A8 8 0 0 1 20 12V18.5A1.5 1.5 0 0 1 18.5 20H5.5A1.5 1.5 0 0 1 4 18.5Z',
      'M8.5 20V13.5A3.5 3.5 0 0 1 15.5 13.5V20',
      'M12 14.5V19.5',
    ]),
    SkyIcons.tunnelFilled: _parse([
      'M4 18.5V12A8 8 0 0 1 20 12V18.5A1.5 1.5 0 0 1 18.5 20H5.5A1.5 1.5 0 0 1 4 18.5Z M7.6 20V13.5A4.4 4.4 0 0 1 16.4 13.5V20H14.6V13.5A2.6 2.6 0 0 0 9.4 13.5V20Z M11.1 14.5A.9 .9 0 0 1 12.9 14.5V19.5A.9 .9 0 0 1 12.748 20H11.252A.9 .9 0 0 1 11.1 19.5Z',
    ]),
    SkyIcons.gear: _parse([
      'M9 12a3 3 0 1 0 6 0a3 3 0 1 0-6 0',
      'M12 2v3M12 19v3M4.9 4.9l2.1 2.1M17 17l2.1 2.1M2 12h3M19 12h3M4.9 19.1 7 17M17 7l2.1-2.1',
    ]),
    SkyIcons.arrowDown: _parse(['m6 10 6 6 6-6']),
    SkyIcons.check: _parse(['m5 12 5 5 9-10']),
    SkyIcons.x: _parse(['M6 6l12 12M18 6 6 18']),
    SkyIcons.chev: _parse(['m9 6 6 6-6 6']),
    SkyIcons.up: _parse(['M12 19V5M6 11l6-6 6 6']),
    SkyIcons.down: _parse(['M12 5v14M6 13l6 6 6-6']),
    SkyIcons.lan: _parse([
      'M5 4H19A2 2 0 0 1 21 6V14A2 2 0 0 1 19 16H5A2 2 0 0 1 3 14V6A2 2 0 0 1 5 4Z',
      'M8 20h8M12 16v4',
    ]),
    SkyIcons.power: _parse(['M12 3v9', 'M6.3 6.3a8 8 0 1 0 11.4 0']),
    SkyIcons.refresh: _parse([
      'M20 11a8 8 0 0 0-14.8-4M4 4v4h4M4 13a8 8 0 0 0 14.8 4M20 20v-4h-4',
    ]),
    SkyIcons.bolt: _parse(['M13 2 4 14h7l-1 8 9-12h-7z']),
    SkyIcons.star: _parse([
      'm12 3 2.8 5.7 6.2.9-4.5 4.4 1 6.2L12 17.3 6.5 20.2l1-6.2L3 9.6l6.2-.9z',
    ]),
  };

  static List<Path> _parse(List<String> paths) => paths.map((source) {
    final proxy = _PathProxy();
    writeSvgPathDataToPath(source, proxy);
    return proxy.path;
  }).toList();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final scale = math.min(size.width, size.height) / 24;
    final effectiveStrokeWidth = scale < 1
        ? (1.38 / scale).clamp(strokeWidth, strokeWidth * 1.35)
        : strokeWidth;
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final tunnelSilhouette = icon == SkyIcons.tunnelFilled;
    final fill = filled || tunnelSilhouette
        ? (Paint()
            ..isAntiAlias = true
            ..color = color
            ..style = PaintingStyle.fill)
        : null;
    final stroke = Paint()
      ..isAntiAlias = true
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = effectiveStrokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final path in _paths[icon]!) {
      if (tunnelSilhouette) path.fillType = PathFillType.evenOdd;
      if (fill != null) canvas.drawPath(path, fill);
      if (!tunnelSilhouette) canvas.drawPath(path, stroke);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SkyIconPainter oldDelegate) =>
      oldDelegate.icon != icon ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.filled != filled;
}

class _PathProxy implements PathProxy {
  final path = Path();

  @override
  void moveTo(double x, double y) => path.moveTo(x, y);

  @override
  void lineTo(double x, double y) => path.lineTo(x, y);

  @override
  void cubicTo(
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
  ) => path.cubicTo(x1, y1, x2, y2, x3, y3);

  @override
  void close() => path.close();
}
