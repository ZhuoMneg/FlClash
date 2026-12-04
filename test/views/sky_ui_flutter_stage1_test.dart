import 'dart:convert';
import 'dart:ui' as ui;

import 'package:fl_clash/common/preferences.dart';
import 'package:fl_clash/views/sky_ui/flutter/sky_native_view.dart';
import 'package:fl_clash/views/sky_ui/flutter/sky_shell.dart';
import 'package:fl_clash/views/sky_ui/flutter/tokens/sky_theme.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_button.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_card.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_chip.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_icons.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_input.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_progress.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_segmented.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_switch.dart';
import 'package:fl_clash/views/sky_ui/flutter/widgets/sky_toast.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _brandAsset = 'assets/images/icon_transparent.svg';

Widget _host(Widget child) =>
    WidgetsApp(color: const Color(0xffffffff), builder: (_, _) => child);

Finder _nav(SkyDestination destination) =>
    find.byKey(ValueKey('sky-nav-${destination.name}'));

void _viewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> _preferences([Map<String, Object> values = const {}]) async {
  SharedPreferences.setMockInitialValues(values);
  await preferences.rebind();
}

void main() {
  const lightAccents = [
    (0xff006bea, 0xff38a3ff, 0xffffffff, 0xff005abb),
    (0xff485dff, 0xff0ea5a4, 0xffffffff, 0xff384edb),
    (0xff008259, 0xff0ea5a4, 0xffffffff, 0xff04704e),
    (0xffb75700, 0xffea580c, 0xffffffff, 0xff965000),
    (0xffe11d48, 0xfff97316, 0xffffffff, 0xffbe123c),
    (0xff007e75, 0xff485dff, 0xffffffff, 0xff086d65),
  ];
  const darkAccents = [
    (0xff69adff, 0xffa9d6ff, 0xff071d3c, 0xff93c5fd),
    (0xff7c8cff, 0xff3ee0c5, 0xff101331, 0xffaab5ff),
    (0xff34d399, 0xff2dd4bf, 0xff052e20, 0xff6ee7b7),
    (0xfffbbf24, 0xfffb923c, 0xff382000, 0xfffcd34d),
    (0xfffb7185, 0xfffdba74, 0xff3b0714, 0xfffda4af),
    (0xff2dd4bf, 0xff818cf8, 0xff042f2b, 0xff5eead4),
  ];
  const backgrounds = [
    (0xffffffff, 0xffffffff, 0xffffffff),
    (0xff0a0c11, 0xff0f1218, 0xff13161e),
    (0xff000000, 0xff050608, 0xff090b10),
  ];

  for (final mode in SkyThemeMode.values) {
    for (final accent in SkyAccent.values) {
      test('${mode.name} / ${accent.name} matches the CSS color tokens', () {
        final data = SkyThemeData(mode: mode, accent: accent, dockBlur: true);
        final light = mode == SkyThemeMode.light;
        final palette = (light ? lightAccents : darkAccents)[accent.index];
        expect((
          data.accent.toARGB32(),
          data.accent2.toARGB32(),
          data.accentFg.toARGB32(),
          data.accentInk.toARGB32(),
        ), palette);
        expect((
          data.bg.toARGB32(),
          data.sidebar.toARGB32(),
          data.panel.toARGB32(),
        ), backgrounds[mode.index]);
        expect(
          [data.ink, data.ink2, data.ink3].map((color) => color.toARGB32()),
          light
              ? [0xff0f172a, 0xff1e293b, 0xff2b3a4f]
              : [0xffeef2f8, 0xffdde3ee, 0xffc3cce0],
        );
        expect(
          data.glassSurface.toARGB32(),
          [0xe3ffffff, 0xd4151a26, 0xdc0a0d14][mode.index],
        );
        expect(
          data.glassFloating.toARGB32(),
          [0xebffffff, 0xe0161b27, 0xe60b0e16][mode.index],
        );
        expect(
          [
            data.good,
            data.downloadInk,
            data.warn,
            data.warnBg,
            data.bad,
            data.badBg,
            data.neutralBg,
          ].map((color) => color.toARGB32()),
          light
              ? [
                  0xff0062d6,
                  0xff0076ac,
                  0xff864700,
                  0xfffff1d8,
                  0xffa3382c,
                  0xffffede8,
                  0xfff0f5fa,
                ]
              : [
                  0xff93d2ff,
                  0xff63ddff,
                  0xffffd18b,
                  0xff382a18,
                  0xffffb09c,
                  0xff3b2423,
                  0xff202935,
                ],
        );
        expect(data.goodBg.toARGB32(), light ? 0x172a91ff : 0x2942a5ff);
        expect(data.panelSubtle, data.neutralBg);
        expect(
          data.line.toARGB32(),
          [0xffdceafd, 0x12ffffff, 0x14ffffff][mode.index],
        );
        expect(data.lineSoft, data.line);
        expect(
          data.lineStrong.toARGB32(),
          [0xffc4daf6, 0x24ffffff, 0x29ffffff][mode.index],
        );
        expect(
          data.scrim.toARGB32(),
          [0x245592e7, 0x8c000000, 0xb3000000][mode.index],
        );
        expect(data.shadowCard.length, [2, 1, 0][mode.index]);
        expect(
          data.shadowCard.map((shadow) => shadow.blurRadius),
          [
            [18.0, 3.0],
            [50.0],
            <double>[],
          ][mode.index],
        );

        final panelHover = switch (mode) {
          SkyThemeMode.light => Color.lerp(data.panel, data.accent, 0.04),
          SkyThemeMode.dark => const Color(0xff191d27),
          SkyThemeMode.black => const Color(0xff11141d),
        };
        expect(data.panelHover, panelHover);
        expect(
          data.tint,
          Color.lerp(data.panel, data.accent, [0.07, 0.14, 0.16][mode.index]),
        );
        expect(
          data.tintStrong,
          Color.lerp(data.panel, data.accent, [0.10, 0.22, 0.24][mode.index]),
        );
        expect(data.focusRing, data.accent.withValues(alpha: 0.14));
        expect(data.primaryShadow, data.accent.withValues(alpha: 0.26));
        expect(data.dockBackground, data.sidebar.withValues(alpha: 0.76));
        expect(data.dockAccentHighlight, data.accent.withValues(alpha: 0.13));
        expect(data.dockAccent2Highlight, data.accent2.withValues(alpha: 0.09));
        expect(data.switchShadow, data.accent.withValues(alpha: 0.40));
        final alpha = 0.45 + 0.55 * data.line.a;
        expect(data.switchBorder.a, closeTo(alpha, 1e-12));
        expect(
          data.switchBorder.r,
          closeTo(
            (data.accent.r * 0.45 + data.line.r * 0.55 * data.line.a) / alpha,
            1e-12,
          ),
        );
        expect(
          data.switchBorder.g,
          closeTo(
            (data.accent.g * 0.45 + data.line.g * 0.55 * data.line.a) / alpha,
            1e-12,
          ),
        );
        expect(
          data.switchBorder.b,
          closeTo(
            (data.accent.b * 0.45 + data.line.b * 0.55 * data.line.a) / alpha,
            1e-12,
          ),
        );
      });
    }
  }

  test('compact spacing and font features follow Sky tokens', () {
    const normal = SkyThemeData();
    const compact = SkyThemeData(compact: true);
    expect(SkyThemeData.radius, 26);
    expect(SkyThemeData.radiusSm, 20);
    expect(
      normal.cardPadding,
      const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
    );
    expect(
      compact.cardPadding,
      const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    );
    expect(normal.settingsRowPadding.vertical, 28);
    expect(compact.settingsRowPadding.vertical, 22);
    expect(normal.tableCellPadding.horizontal, 28);
    expect(compact.tableCellPadding.horizontal, 24);
    expect((normal.heroEdge, compact.heroEdge), (30, 16));
    expect((normal.trafficRowInset, compact.trafficRowInset), (20, 16));
    expect(
      (normal.routingCellVerticalInset, compact.routingCellVerticalInset),
      (5, 3),
    );
    expect((normal.routingCellHeight, compact.routingCellHeight), (null, 37));
    final style = normal.textStyle(size: 15, weight: 650, tabularFigures: true);
    expect(style.fontFeatures, const [
      ui.FontFeature.tabularFigures(),
      ui.FontFeature.liningFigures(),
    ]);
    expect(normal.textStyle().fontFeatures, isNull);
  });

  test('small text sizes follow the readability scale', () {
    const theme = SkyThemeData();
    for (final (size, expected) in const [
      (10.0, 13.0),
      (12.0, 13.0),
      (12.5, 14.0),
      (13.0, 14.0),
      (13.5, 14.5),
      (14.0, 14.5),
      (14.25, 14.5),
      (14.5, 14.5),
      (15.0, 15.0),
    ]) {
      expect(
        theme.textStyle(size: size).fontSize,
        expected,
        reason: 'size $size',
      );
    }
  });

  test(
    'variable weights increase while static weights retain their mapping',
    () {
      const theme = SkyThemeData();
      for (final (weight, fallback, variable) in const [
        (400.0, FontWeight.w400, 490.0),
        (450.0, FontWeight.w400, 490.0),
        (479.0, FontWeight.w400, 540.0),
        (480.0, FontWeight.w600, 540.0),
        (500.0, FontWeight.w600, 540.0),
        (580.0, FontWeight.w600, 610.0),
        (600.0, FontWeight.w600, 610.0),
        (650.0, FontWeight.w600, 650.0),
        (659.0, FontWeight.w600, 659.0),
        (660.0, FontWeight.w700, 660.0),
        (679.0, FontWeight.w700, 660.0),
        (680.0, FontWeight.w700, 700.0),
        (700.0, FontWeight.w700, 700.0),
        (750.0, FontWeight.w700, 750.0),
        (900.0, FontWeight.w700, 760.0),
      ]) {
        final style = theme.textStyle(weight: weight);
        expect(style.fontWeight, fallback);
        expect(theme.monoTextStyle(weight: weight).fontWeight, fallback);
        expect(style.fontVariations, [
          ui.FontVariation.weight(variable),
          const ui.FontVariation.opticalSize(14.5),
        ]);
      }
    },
  );

  test('optical size follows the resolved size within the font axis range', () {
    const theme = SkyThemeData();
    for (final (size, weight, opticalSize) in const [
      (12.0, 490.0, 14.0),
      (14.25, 490.0, 14.5),
      (15.0, 475.0, 15.0),
      (48.0, 475.0, 32.0),
    ]) {
      expect(theme.textStyle(size: size).fontVariations, [
        ui.FontVariation.weight(weight),
        ui.FontVariation.opticalSize(opticalSize),
      ]);
    }
  });

  test('body and monospace text use platform font stacks', () {
    const theme = SkyThemeData();
    final previous = debugDefaultTargetPlatformOverride;
    addTearDown(() => debugDefaultTargetPlatformOverride = previous);

    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final windowsBody = theme.textStyle();
    final windowsMono = theme.monoTextStyle();
    expect(windowsBody.fontFamily, 'SkyInter');
    expect(windowsBody.fontFamilyFallback, [
      'Microsoft YaHei UI',
      'Microsoft YaHei',
      'Inter',
      'Twemoji',
    ]);
    expect(windowsMono.fontFamily, 'JetBrainsMono');
    expect(windowsMono.fontFamilyFallback, [
      'Cascadia Mono',
      'Consolas',
      'Microsoft YaHei UI',
      'Twemoji',
    ]);

    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final linuxBody = theme.textStyle();
    final linuxMono = theme.monoTextStyle();
    expect(linuxBody.fontFamily, 'SkyInter');
    expect(linuxBody.fontFamilyFallback, [
      'PingFang SC',
      'Noto Sans SC',
      'Inter',
      'Twemoji',
      'sans-serif',
    ]);
    expect(linuxMono.fontFamily, 'JetBrainsMono');
    expect(linuxMono.fontFamilyFallback, [
      'PingFang SC',
      'Noto Sans SC',
      'Twemoji',
      'monospace',
    ]);
  });

  test('monospace text preserves metrics, weights and colors', () {
    const theme = SkyThemeData();
    final style = theme.monoTextStyle();
    expect(style.fontVariations, isNull);
    expect(style.fontSize, 13);
    expect(theme.monoTextStyle(size: 12.5).fontSize, 13);
    expect(style.fontWeight, FontWeight.w400);
    expect(style.height, 1.45);
    expect(style.color, theme.ink);
    final custom = theme.monoTextStyle(
      size: 14,
      weight: 600,
      color: theme.ink2,
      height: 1.75,
    );
    expect(custom.fontSize, 14);
    expect(custom.fontWeight, FontWeight.w600);
    expect(custom.color, theme.ink2);
    expect(custom.height, 1.75);
  });

  test(
    'appearance tolerates malformed, future and incomplete preferences',
    () async {
      await _preferences();
      const defaults = SkyUiAppearance();
      expect(
        (await preferences.getSkyUiAppearance()).toJson(),
        defaults.toJson(),
      );
      for (final raw in ['{', '[]', 42]) {
        await _preferences({'skyUiAppearance': raw});
        expect(
          (await preferences.getSkyUiAppearance()).toJson(),
          defaults.toJson(),
        );
      }
      await _preferences({
        'skyUiAppearance':
            '{"theme":"unknown","accent":"teal","dockBlur":true,"compact":"true","future":0}',
      });
      final restored = await preferences.getSkyUiAppearance();
      expect(
        restored.toJson(),
        const SkyUiAppearance(accent: 'teal', dockBlur: true).toJson(),
      );
      const updated = SkyUiAppearance(
        theme: 'black',
        accent: 'rose',
        compact: true,
      );
      await preferences.saveSkyUiAppearance(updated);
      expect(
        (await preferences.getSkyUiAppearance()).toJson(),
        updated.toJson(),
      );
    },
  );

  test(
    'rapid appearance edits merge with the restored settings and persist',
    () async {
      await _preferences({
        'skyUiAppearance': jsonEncode(
          const SkyUiAppearance(accent: 'teal', compact: true),
        ),
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(skyAppearanceProvider.notifier);
      final themeWrite = notifier.setTheme(SkyThemeMode.dark);
      final blurWrite = notifier.setDockBlur(true);
      expect(container.read(skyAppearanceProvider).theme, 'dark');
      await Future.wait([themeWrite, blurWrite]);
      const expected = SkyUiAppearance(
        theme: 'dark',
        accent: 'teal',
        compact: true,
        dockBlur: true,
      );
      expect(container.read(skyAppearanceProvider).toJson(), expected.toJson());
      expect(
        (await preferences.getSkyUiAppearance()).toJson(),
        expected.toJson(),
      );
    },
  );

  testWidgets('shell has a desktop brand and six interactive destinations', (
    tester,
  ) async {
    _viewport(tester, const Size(1280, 800));
    var destination = SkyDestination.overview;
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (_, setState) => SkyShell(
            destination: destination,
            onDestinationChanged: (value) =>
                setState(() => destination = value),
            child: const Text('Page content'),
          ),
        ),
      ),
    );
    final dock = find.byKey(const ValueKey('sky-desktop-dock'));
    expect(tester.getTopLeft(dock), const Offset(16, 24));
    expect(tester.getSize(dock).width, 228);
    expect(tester.getSize(dock).height, lessThanOrEqualTo(610));
    expect(find.text('FlClash'), findsOneWidget);
    expect(find.byKey(const ValueKey('sky-brand')), findsOneWidget);
    final brandImage = find.descendant(
      of: find.byKey(const ValueKey('sky-brand')),
      matching: find.byType(SvgPicture),
    );
    expect(tester.getSize(brandImage), const Size(36, 36));
    expect(find.byKey(const ValueKey('sky-bottom-dock')), findsNothing);

    SkyIcons tunnelGlyph() => tester
        .widget<SkyIcon>(
          find.descendant(
            of: _nav(SkyDestination.tunnel),
            matching: find.byType(SkyIcon),
          ),
        )
        .icon;
    expect(tunnelGlyph(), SkyIcons.tunnel);
    expect(SkyDestination.values, [
      SkyDestination.overview,
      SkyDestination.proxies,
      SkyDestination.profiles,
      SkyDestination.activity,
      SkyDestination.tunnel,
      SkyDestination.settings,
    ]);
    for (final item in SkyDestination.values) {
      expect(_nav(item), findsOneWidget);
      await tester.tap(_nav(item));
      await tester.pumpAndSettle();
      expect(destination, item);
      expect(
        tunnelGlyph(),
        item == SkyDestination.tunnel ? SkyIcons.tunnelFilled : SkyIcons.tunnel,
      );
    }
    final scroll = find.byKey(const ValueKey('sky-main-scroll'));
    expect(
      tester.widget<SingleChildScrollView>(scroll).padding,
      const EdgeInsets.fromLTRB(32, 24, 32, 32),
    );
    tester.view.physicalSize = const Size(700, 800);
    await tester.pumpAndSettle();
    final bottom = find.byKey(const ValueKey('sky-bottom-dock'));
    expect(find.byKey(const ValueKey('sky-desktop-dock')), findsNothing);
    expect(find.text('FlClash'), findsNothing);
    expect(tester.getBottomLeft(bottom), const Offset(8, 792));
    expect(tester.getSize(bottom).width, 684);
    for (final item in SkyDestination.values) {
      expect(tester.getCenter(_nav(item)).dy, tester.getCenter(bottom).dy);
    }
    await tester.tap(_nav(SkyDestination.tunnel));
    await tester.pumpAndSettle();
    expect(tunnelGlyph(), SkyIcons.tunnelFilled);
    tester.view.physicalSize = const Size(600, 800);
    await tester.pumpAndSettle();
    expect(
      tester.widget<SingleChildScrollView>(scroll).padding,
      const EdgeInsets.fromLTRB(16, 16, 16, 20),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('bundled transparent brand SVG decodes', (tester) async {
    final size = await tester.runAsync(() async {
      final picture = await vg.loadPicture(const SvgAssetLoader(_brandAsset), null);
      final size = picture.size;
      picture.picture.dispose();
      return size;
    });
    expect(size, const Size(512, 512));
  });

  testWidgets(
    'all atoms render and respond through WidgetsApp and an Overlay',
    (tester) async {
      _viewport(tester, const Size(900, 700));
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      var enabled = false;
      var segment = 'A';
      var choice = 1;
      var buttonTaps = 0;
      await tester.pumpWidget(
        _host(
          Overlay.wrap(
            child: SkyTheme(
              data: const SkyThemeData(),
              child: SkyToastOverlay(
                child: StatefulBuilder(
                  builder: (context, setState) => Center(
                    child: SizedBox(
                      width: 700,
                      child: SkyCard(
                        hoverable: true,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SkyCardHeader(
                              title: 'Card',
                              subtitle: 'Subtitle',
                            ),
                            Wrap(
                              children: [
                                for (final variant in SkyButtonVariant.values)
                                  SkyButton(
                                    variant: variant,
                                    onPressed: () => buttonTaps++,
                                    child: Text(variant.name),
                                  ),
                                const SkyButton(
                                  onPressed: null,
                                  child: Text('Disabled'),
                                ),
                                SkyIconButton(
                                  label: 'Icon action',
                                  icon: const SkyIcon(SkyIcons.x),
                                  onPressed: () => buttonTaps++,
                                ),
                              ],
                            ),
                            Wrap(
                              children: [
                                for (final tone in SkyChipTone.values)
                                  SkyChip(
                                    label: tone.name,
                                    tone: tone,
                                    showDot: true,
                                  ),
                              ],
                            ),
                            SkySegmentedControl<String>(
                              value: segment,
                              options: const {'A': 'First', 'B': 'Second'},
                              onChanged: (value) =>
                                  setState(() => segment = value),
                            ),
                            SkySwitch(
                              value: enabled,
                              onChanged: (value) =>
                                  setState(() => enabled = value),
                            ),
                            SkyTextField(
                              controller: controller,
                              placeholder: 'Enter text',
                              clearLabel: 'Clear',
                            ),
                            SkySelect<int>(
                              value: choice,
                              options: const {1: 'Automatic', 2: 'Manual'},
                              onChanged: (value) =>
                                  setState(() => choice = value),
                            ),
                            const SkyProgressBar(value: .64),
                            const SkyDividerList(
                              children: [Text('Row one'), Text('Row two')],
                            ),
                            Wrap(
                              key: const ValueKey('atom-icon-gallery'),
                              children: [
                                for (final icon in SkyIcons.values)
                                  SkyIcon(icon),
                              ],
                            ),
                            SkyButton(
                              onPressed: () =>
                                  SkyToastOverlay.show(context, 'Saved'),
                              child: const Text('Show toast'),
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
        ),
      );
      expect(find.text('Subtitle'), findsOneWidget);
      expect(find.byType(SkyChip), findsNWidgets(5));
      final gallery = find.byKey(const ValueKey('atom-icon-gallery'));
      expect(
        tester
            .widgetList<SkyIcon>(
              find.descendant(of: gallery, matching: find.byType(SkyIcon)),
            )
            .map((icon) => icon.icon),
        SkyIcons.values,
      );
      expect(find.byType(SkyProgressBar), findsOneWidget);
      expect(find.text('Row two'), findsOneWidget);
      for (final variant in SkyButtonVariant.values) {
        await tester.tap(find.widgetWithText(SkyButton, variant.name));
      }
      await tester.tap(find.byType(SkyIconButton));
      await tester.tap(find.text('Disabled'));
      expect(buttonTaps, 5);

      await tester.tap(find.byType(SkySwitch));
      await tester.tap(find.text('Second'));
      await tester.pumpAndSettle();
      expect(enabled, isTrue);
      expect(segment, 'B');
      await tester.tap(find.text('Automatic'));
      await tester.pumpAndSettle();
      expect(find.text('Manual'), findsOneWidget);
      final selectedMark = find.byWidgetPredicate(
        (widget) => widget is SkyIcon && widget.icon == SkyIcons.check,
      );
      expect(selectedMark, findsNWidgets(2));
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      expect(find.text('Manual'), findsNothing);
      await tester.tap(find.text('Automatic'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manual'));
      await tester.pumpAndSettle();
      expect(choice, 2);
      expect(find.text('Automatic'), findsNothing);

      await tester.tap(find.text('Manual'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(choice, 1);
      final editable = find.byType(EditableText);
      await tester.tap(editable);
      await tester.pump();
      expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
      await tester.enterText(editable, 'stage 1');
      await tester.pump();
      expect(controller.text, 'stage 1');
      await tester.tap(find.bySemanticsLabel('Clear'));
      await tester.pump();
      expect(controller.text, isEmpty);
      await tester.tap(find.text('Show toast'));
      await tester.pump();
      expect(find.byType(SkyToast), findsOneWidget);
      expect(find.text('Saved'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 2301));
      expect(find.text('Saved'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('settings changes appearance and opens both exits', (
    tester,
  ) async {
    _viewport(tester, const Size(1280, 960));
    await tester.runAsync(() => _preferences());
    var web = 0;
    var home = 0;
    await tester.pumpWidget(
      _host(
        ProviderScope(
          child: SkyNativeView(
            onOpenWebView: () => web++,
            onOpenHome: () => home++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    SkyThemeData data() => tester.widget<SkyTheme>(find.byType(SkyTheme)).data;
    expect(data().mode, SkyThemeMode.light);
    await tester.tap(_nav(SkyDestination.settings));
    await tester.pumpAndSettle();
    final themeControl = find.byType(SkySegmentedControl<SkyThemeMode>);
    final dark = find.descendant(of: themeControl, matching: find.text('深色'));
    await tester.tap(dark);
    await tester.tap(find.byKey(const ValueKey('sky-accent-emerald')));
    await tester.pumpAndSettle();
    expect(data().mode, SkyThemeMode.dark);
    expect(data().accent, const Color(0xff34d399));
    for (final label in ['Dock 模糊', '紧凑模式']) {
      final control = find.byWidgetPredicate(
        (widget) => widget is SkySwitch && widget.label == label,
      );
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }
    expect(data().compact, isTrue);
    expect(data().dockBlur, isTrue);
    expect(find.byType(BackdropFilter), findsOneWidget);
    await tester.tap(_nav(SkyDestination.settings));
    await tester.pumpAndSettle();
    expect(find.text('外观与主题'), findsOneWidget);
    await tester.ensureVisible(find.text('对比 WebView2 原版'));
    await tester.tap(find.text('对比 WebView2 原版'));
    await tester.ensureVisible(find.text('经典界面'));
    await tester.tap(find.text('经典界面'));
    expect((web, home), (1, 1));
    expect(tester.takeException(), isNull);
  });
}
