import 'package:flutter/widgets.dart';
import 'package:path_parsing/path_parsing.dart';

import '../tokens/sky_theme.dart';

enum SkyIcons {
  home,
  globe,
  file,
  split,
  pulse,
  tunnel,
  tunnelFilled,
  gear,
  arrowDown,
  check,
  x,
  chev,
}

class SkyIcon extends StatelessWidget {
  const SkyIcon(
    this.icon, {
    super.key,
    this.size = 18,
    this.color,
    this.quarterTurns = 0,
  });

  final SkyIcons icon;
  final double size;
  final Color? color;
  final int quarterTurns;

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
        painter: _SkyIconPainter(icon, ink),
      ),
    );
  }
}

class _SkyIconPainter extends CustomPainter {
  _SkyIconPainter(this.icon, this.color);

  final SkyIcons icon;
  final Color color;

  static final Map<SkyIcons, List<Path>> _paths = {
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
  };

  static List<Path> _parse(List<String> paths) => paths.map((source) {
    final proxy = _PathProxy();
    writeSvgPathDataToPath(source, proxy);
    return proxy.path;
  }).toList();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final filled = icon == SkyIcons.tunnelFilled;
    final paint = Paint()
      ..color = color
      ..style = filled ? PaintingStyle.fill : PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final path in _paths[icon]!) {
      if (filled) path.fillType = PathFillType.evenOdd;
      canvas.drawPath(path, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SkyIconPainter oldDelegate) =>
      oldDelegate.icon != icon || oldDelegate.color != color;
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
