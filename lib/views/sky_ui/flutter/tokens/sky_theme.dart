import 'package:fl_clash/common/preferences.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, FlutterError, FlutterErrorDetails, TargetPlatform;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum SkyThemeMode { light, dark, black }

enum SkyAccent { blue, indigo, emerald, amber, rose, teal }

typedef _AccentPalette = ({
  Color accent,
  Color second,
  Color foreground,
  Color ink,
});

const _lightAccents = <SkyAccent, _AccentPalette>{
  SkyAccent.blue: (
    accent: Color(0xff006bea),
    second: Color(0xff38a3ff),
    foreground: Color(0xffffffff),
    ink: Color(0xff005abb),
  ),
  SkyAccent.indigo: (
    accent: Color(0xff485dff),
    second: Color(0xff0ea5a4),
    foreground: Color(0xffffffff),
    ink: Color(0xff384edb),
  ),
  SkyAccent.emerald: (
    accent: Color(0xff008259),
    second: Color(0xff0ea5a4),
    foreground: Color(0xffffffff),
    ink: Color(0xff04704e),
  ),
  SkyAccent.amber: (
    accent: Color(0xffb75700),
    second: Color(0xffea580c),
    foreground: Color(0xffffffff),
    ink: Color(0xff965000),
  ),
  SkyAccent.rose: (
    accent: Color(0xffe11d48),
    second: Color(0xfff97316),
    foreground: Color(0xffffffff),
    ink: Color(0xffbe123c),
  ),
  SkyAccent.teal: (
    accent: Color(0xff007e75),
    second: Color(0xff485dff),
    foreground: Color(0xffffffff),
    ink: Color(0xff086d65),
  ),
};

const _darkAccents = <SkyAccent, _AccentPalette>{
  SkyAccent.blue: (
    accent: Color(0xff69adff),
    second: Color(0xffa9d6ff),
    foreground: Color(0xff071d3c),
    ink: Color(0xff93c5fd),
  ),
  SkyAccent.indigo: (
    accent: Color(0xff7c8cff),
    second: Color(0xff3ee0c5),
    foreground: Color(0xff101331),
    ink: Color(0xffaab5ff),
  ),
  SkyAccent.emerald: (
    accent: Color(0xff34d399),
    second: Color(0xff2dd4bf),
    foreground: Color(0xff052e20),
    ink: Color(0xff6ee7b7),
  ),
  SkyAccent.amber: (
    accent: Color(0xfffbbf24),
    second: Color(0xfffb923c),
    foreground: Color(0xff382000),
    ink: Color(0xfffcd34d),
  ),
  SkyAccent.rose: (
    accent: Color(0xfffb7185),
    second: Color(0xfffdba74),
    foreground: Color(0xff3b0714),
    ink: Color(0xfffda4af),
  ),
  SkyAccent.teal: (
    accent: Color(0xff2dd4bf),
    second: Color(0xff818cf8),
    foreground: Color(0xff042f2b),
    ink: Color(0xff5eead4),
  ),
};

class SkyThemeData {
  const SkyThemeData({
    this.mode = SkyThemeMode.light,
    SkyAccent accent = SkyAccent.blue,
    this.dockBlur = false,
    this.compact = false,
  }) : accentChoice = accent;

  factory SkyThemeData.fromAppearance(SkyUiAppearance appearance) =>
      SkyThemeData(
        mode: SkyThemeMode.values.firstWhere(
          (mode) => mode.name == appearance.theme,
          orElse: () => SkyThemeMode.light,
        ),
        accent: SkyAccent.values.firstWhere(
          (accent) => accent.name == appearance.accent,
          orElse: () => SkyAccent.blue,
        ),
        dockBlur: appearance.dockBlur,
        compact: appearance.compact,
      );

  static const radius = 26.0;
  static const radiusSm = 20.0;
  static const easeOut = Cubic(0.22, 1, 0.36, 1);
  static const _transparent = Color(0x00000000);
  static const _white = Color(0xffffffff);
  static const _black = Color(0xff000000);

  final SkyThemeMode mode;
  final SkyAccent accentChoice;
  final bool dockBlur;
  final bool compact;

  bool get isLight => mode == SkyThemeMode.light;
  _AccentPalette get _accent =>
      (isLight ? _lightAccents : _darkAccents)[accentChoice]!;
  Color get accent => _accent.accent;
  Color get accent2 => _accent.second;
  Color get accentFg => _accent.foreground;
  Color get accentInk => _accent.ink;

  Color get bg => switch (mode) {
    SkyThemeMode.light => _white,
    SkyThemeMode.dark => const Color(0xff0a0c11),
    SkyThemeMode.black => _black,
  };
  Color get sidebar => switch (mode) {
    SkyThemeMode.light => _white,
    SkyThemeMode.dark => const Color(0xff0f1218),
    SkyThemeMode.black => const Color(0xff050608),
  };
  Color get panel => switch (mode) {
    SkyThemeMode.light => _white,
    SkyThemeMode.dark => const Color(0xff13161e),
    SkyThemeMode.black => const Color(0xff090b10),
  };
  Color get panelHover => switch (mode) {
    SkyThemeMode.light => mixSrgb(panel, accent, 0.04),
    SkyThemeMode.dark => const Color(0xff191d27),
    SkyThemeMode.black => const Color(0xff11141d),
  };
  Color get panelSubtle => neutralBg;
  Color get glassSurface => switch (mode) {
    SkyThemeMode.light => const Color(0xe3ffffff),
    SkyThemeMode.dark => const Color(0xd4151a26),
    SkyThemeMode.black => const Color(0xdc0a0d14),
  };
  Color get glassSurfaceHover => switch (mode) {
    SkyThemeMode.light => mixSrgb(const Color(0xeeffffff), accent, 0.04),
    SkyThemeMode.dark => const Color(0xcc1c2232),
    SkyThemeMode.black => const Color(0xd9111520),
  };
  Color get glassFloating => switch (mode) {
    SkyThemeMode.light => const Color(0xebffffff),
    SkyThemeMode.dark => const Color(0xe0161b27),
    SkyThemeMode.black => const Color(0xe60b0e16),
  };
  Color get glassSpecularTop => switch (mode) {
    SkyThemeMode.light => const Color(0xf5ffffff),
    SkyThemeMode.dark => const Color(0x26ffffff),
    SkyThemeMode.black => const Color(0x1cffffff),
  };
  Color get glassSpecularBottom => switch (mode) {
    SkyThemeMode.light => mixSrgb(const Color(0x88ffffff), accent, 0.08),
    SkyThemeMode.dark => const Color(0x0affffff),
    SkyThemeMode.black => const Color(0x08ffffff),
  };
  Color get glassBorder => switch (mode) {
    SkyThemeMode.light => mixSrgb(const Color(0xe6ffffff), accent, 0.24),
    SkyThemeMode.dark => const Color(0x26ffffff),
    SkyThemeMode.black => const Color(0x24ffffff),
  };
  Color get ink => isLight ? const Color(0xff0f172a) : const Color(0xffeef2f8);
  Color get ink2 => isLight ? const Color(0xff1e293b) : const Color(0xffdde3ee);
  Color get ink3 => isLight ? const Color(0xff2b3a4f) : const Color(0xffc3cce0);
  Color get line => switch (mode) {
    SkyThemeMode.light => const Color(0xffdceafd),
    SkyThemeMode.dark => _white.withValues(alpha: 0.07),
    SkyThemeMode.black => _white.withValues(alpha: 0.08),
  };
  Color get lineSoft => line;
  Color get lineStrong => switch (mode) {
    SkyThemeMode.light => const Color(0xffc4daf6),
    SkyThemeMode.dark => _white.withValues(alpha: 0.14),
    SkyThemeMode.black => _white.withValues(alpha: 0.16),
  };
  Color get scrim => switch (mode) {
    SkyThemeMode.light => const Color(0xff5592e7).withValues(alpha: 0.14),
    SkyThemeMode.dark => _black.withValues(alpha: 0.55),
    SkyThemeMode.black => _black.withValues(alpha: 0.7),
  };
  Color get good => isLight ? const Color(0xff0062d6) : const Color(0xff93d2ff);
  Color get goodBg => isLight
      ? const Color(0xff2a91ff).withValues(alpha: 0.09)
      : const Color(0xff42a5ff).withValues(alpha: 0.16);
  Color get downloadInk =>
      isLight ? const Color(0xff0076ac) : const Color(0xff63ddff);
  Color get warn => isLight ? const Color(0xff864700) : const Color(0xffffd18b);
  Color get warnBg =>
      isLight ? const Color(0xfffff1d8) : const Color(0xff382a18);
  Color get bad => isLight ? const Color(0xffa3382c) : const Color(0xffffb09c);
  Color get badBg =>
      isLight ? const Color(0xffffede8) : const Color(0xff3b2423);
  Color get neutralBg =>
      isLight ? const Color(0xfff0f5fa) : const Color(0xff202935);

  List<BoxShadow> get shadowCard => switch (mode) {
    SkyThemeMode.light => const [
      BoxShadow(
        color: Color(0x333178da),
        offset: Offset(0, 5),
        blurRadius: 18,
        spreadRadius: -8,
      ),
      BoxShadow(color: Color(0x0a3178da), offset: Offset(0, 1), blurRadius: 3),
    ],
    SkyThemeMode.dark => const [
      BoxShadow(
        color: Color(0x99000000),
        offset: Offset(0, 20),
        blurRadius: 50,
        spreadRadius: -20,
      ),
    ],
    SkyThemeMode.black => const [],
  };

  List<BoxShadow> get selectShadow => [
    BoxShadow(
      color: (isLight ? const Color(0xff0f285a) : _black).withValues(
        alpha: isLight ? 0.18 : 0.70,
      ),
      offset: const Offset(0, 14),
      blurRadius: 36,
      spreadRadius: -10,
    ),
    BoxShadow(
      color: (isLight ? const Color(0xff0f285a) : _black).withValues(
        alpha: isLight ? 0.06 : 0.36,
      ),
      offset: const Offset(0, 2),
      blurRadius: 8,
    ),
  ];

  List<BoxShadow> get glassFloatingShadow => isLight
      ? const [
          BoxShadow(
            color: Color(0x333178da),
            offset: Offset(0, 12),
            blurRadius: 32,
            spreadRadius: -8,
          ),
          BoxShadow(
            color: Color(0x14335480),
            offset: Offset(0, 2),
            blurRadius: 6,
          ),
        ]
      : selectShadow;

  Color get tint => mixSrgb(panel, accent, switch (mode) {
    SkyThemeMode.light => 0.07,
    SkyThemeMode.dark => 0.14,
    SkyThemeMode.black => 0.16,
  });
  Color get tintStrong => mixSrgb(panel, accent, switch (mode) {
    SkyThemeMode.light => 0.10,
    SkyThemeMode.dark => 0.22,
    SkyThemeMode.black => 0.24,
  });
  Color get activeNavLine => mixSrgb(line, accent, 0.14);
  Color get dockBackground =>
      dockBlur ? mixSrgb(_transparent, sidebar, 0.76) : sidebar;
  Color get dockAccentHighlight => mixSrgb(_transparent, accent, 0.13);
  Color get dockAccent2Highlight => mixSrgb(_transparent, accent2, 0.09);
  Color get primaryShadow => mixSrgb(_transparent, accent, 0.26);
  Color get dangerBorder => mixSrgb(line, bad, 0.35);
  Color get dangerHover => isLight ? panel : mixSrgb(panel, bad, 0.08);
  Color get switchBorder => mixSrgb(line, accent, 0.45);
  Color get switchShadow => mixSrgb(_transparent, accent, 0.40);
  Color get focusRing => mixSrgb(_transparent, accent, 0.14);
  Color get proxySelectionBg => mixSrgb(panel, accent, 0.06);
  Color get proxySelectionLine => mixSrgb(line, accent, 0.65);
  Color get activeProfileLine => mixSrgb(line, accent, 0.55);
  Color get yamlStringInk => mixSrgb(ink, downloadInk, 0.80);
  Color get tunnelStageLine => mixSrgb(line, accent, 0.42);
  Color get tunnelStageBorder => mixSrgb(line, accent, 0.24);

  EdgeInsets get cardPadding => compact
      ? const EdgeInsets.symmetric(horizontal: 16, vertical: 14)
      : const EdgeInsets.symmetric(horizontal: 20, vertical: 18);
  EdgeInsets get settingsRowPadding => compact
      ? const EdgeInsets.symmetric(horizontal: 16, vertical: 11)
      : const EdgeInsets.symmetric(horizontal: 18, vertical: 14);
  EdgeInsets get tableCellPadding => compact
      ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
      : const EdgeInsets.symmetric(horizontal: 14, vertical: 10);
  double get heroEdge => compact ? 16 : 30;
  double get trafficRowInset => compact ? 16 : 20;
  double get routingCellVerticalInset => compact ? 3 : 5;
  double? get routingCellHeight => compact ? 37 : null;

  static bool get _isWindows => defaultTargetPlatform == TargetPlatform.windows;

  TextStyle textStyle({
    double size = 14,
    double weight = 400,
    Color? color,
    bool tabularFigures = false,
    double? letterSpacing,
    double height = 1.5,
    TextLeadingDistribution leadingDistribution = TextLeadingDistribution.even,
  }) {
    final resolvedSize = _readableFontSize(size);
    return TextStyle(
      inherit: false,
      color: color ?? ink,
      fontFamily: 'SkyInter',
      fontFamilyFallback: _isWindows
          ? const ['Microsoft YaHei UI', 'Microsoft YaHei', 'Inter', 'Twemoji']
          : const [
              'PingFang SC',
              'Noto Sans SC',
              'Inter',
              'Twemoji',
              'sans-serif',
            ],
      fontSize: resolvedSize,
      fontWeight: _fontWeight(weight),
      fontVariations: [
        FontVariation.weight(_variableWeight(weight, resolvedSize)),
        FontVariation.opticalSize(resolvedSize.clamp(14.0, 32.0)),
      ],
      fontFeatures: tabularFigures
          ? const [FontFeature.tabularFigures(), FontFeature.liningFigures()]
          : null,
      letterSpacing: letterSpacing,
      height: height,
      leadingDistribution: leadingDistribution,
    );
  }

  TextStyle monoTextStyle({
    double size = 13,
    double weight = 400,
    Color? color,
    double height = 1.45,
  }) => TextStyle(
    inherit: false,
    color: color ?? ink,
    fontFamily: 'JetBrainsMono',
    fontFamilyFallback: _isWindows
        ? const ['Cascadia Mono', 'Consolas', 'Microsoft YaHei UI', 'Twemoji']
        : const ['PingFang SC', 'Noto Sans SC', 'Twemoji', 'monospace'],
    fontSize: size < 13 ? 13.0 : size,
    fontWeight: _fontWeight(weight),
    height: height,
  );

  static double _readableFontSize(double size) => switch (size) {
    <= 12 => 13.0,
    <= 13 => 14.0,
    <= 14.5 => 14.5,
    _ => size,
  };

  static double _variableWeight(double weight, double resolvedSize) =>
      switch (weight) {
        <= 450 => resolvedSize <= 14.5 ? 490.0 : 475.0,
        < 580 => 540.0,
        < 680 => weight.clamp(610.0, 660.0),
        _ => weight.clamp(700.0, 760.0),
      };

  static FontWeight _fontWeight(double weight) => switch (weight) {
    < 480 => FontWeight.w400,
    < 660 => FontWeight.w600,
    _ => FontWeight.w700,
  };

  static Color mixSrgb(Color from, Color to, double weight) {
    // CSS interpolates premultiplied sRGB channels, including transparent stops.
    final toAlpha = to.a * weight;
    final alpha = from.a * (1 - weight) + toAlpha;
    if (alpha == 0) return _transparent;
    return Color.lerp(
      from.withValues(alpha: 1),
      to.withValues(alpha: 1),
      toAlpha / alpha,
    )!.withValues(alpha: alpha);
  }
}

class SkyTheme extends InheritedWidget {
  const SkyTheme({super.key, required this.data, required super.child});

  final SkyThemeData data;

  static SkyThemeData of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SkyTheme>()?.data ??
      const SkyThemeData();

  @override
  bool updateShouldNotify(SkyTheme oldWidget) =>
      oldWidget.data.mode != data.mode ||
      oldWidget.data.accentChoice != data.accentChoice ||
      oldWidget.data.dockBlur != data.dockBlur ||
      oldWidget.data.compact != data.compact;
}

final skyAppearanceProvider =
    NotifierProvider<SkyAppearanceNotifier, SkyUiAppearance>(
      SkyAppearanceNotifier.new,
    );

class SkyAppearanceNotifier extends Notifier<SkyUiAppearance> {
  List<SkyUiAppearance Function(SkyUiAppearance)>? _beforeRestore;
  late Future<void> _writes;

  @override
  SkyUiAppearance build() {
    final pending = <SkyUiAppearance Function(SkyUiAppearance)>[];
    _beforeRestore = pending;
    _writes = _restore(pending).catchError((Object error, StackTrace stack) {
      if (identical(_beforeRestore, pending)) _beforeRestore = null;
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'SkyAppearanceNotifier',
      ));
    });
    return const SkyUiAppearance();
  }

  Future<void> _restore(
    List<SkyUiAppearance Function(SkyUiAppearance)> pending,
  ) async {
    var restored = await preferences.getSkyUiAppearance();
    if (!ref.mounted || !identical(_beforeRestore, pending)) return;
    for (final change in pending) {
      restored = change(restored);
    }
    _beforeRestore = null;
    state = restored;
  }

  Future<void> _change(SkyUiAppearance Function(SkyUiAppearance) change) {
    _beforeRestore?.add(change);
    state = change(state);
    final write = _writes.then<void>((_) async {
      if (ref.mounted) await preferences.saveSkyUiAppearance(state);
    });
    _writes = write.catchError((Object _) {});
    return write;
  }

  Future<void> setTheme(SkyThemeMode theme) =>
      _change((current) => current.copyWith(theme: theme.name));

  Future<void> setAccent(SkyAccent accent) =>
      _change((current) => current.copyWith(accent: accent.name));

  Future<void> setDockBlur(bool dockBlur) =>
      _change((current) => current.copyWith(dockBlur: dockBlur));

  Future<void> setCompact(bool compact) =>
      _change((current) => current.copyWith(compact: compact));
}
