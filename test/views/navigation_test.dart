import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/common/common.dart'
    show system, usesWindowsSkyNavigation;
import 'package:fl_clash/ui/icons/app_glyphs.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('no navigation view carries a global key of its own', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (value) {
          context = value;
          return const SizedBox();
        },
      ),
    );

    final items = navigation.getItems(openLogs: true, hasProxies: true);

    for (final item in items) {
      expect(item.builder(context).key, isNot(isA<GlobalKey>()));
    }
  });

  List<PageLabel> labelsFor(
    NavigationItemMode mode, {
    bool capturing = false,
  }) => [
    for (final item in navigation.getItems(
      openLogs: true,
      hasProxies: true,
      capturing: capturing,
    ))
      if (item.modes.contains(mode)) item.label,
  ];

  test('the desktop sidebar follows the workspace order', () {
    for (final capturing in [false, true]) {
      expect(labelsFor(NavigationItemMode.desktop, capturing: capturing), [
        PageLabel.dashboard,
        PageLabel.proxies,
        PageLabel.profiles,
        PageLabel.rules,
        PageLabel.requests,
        if (system.isWindows) PageLabel.networkTunnel,
        PageLabel.tools,
      ]);
    }
  });

  test('the Windows tunnel precedes tools with a tunnel glyph', () {
    final items = navigation.getItems(openLogs: true, hasProxies: true);
    final desktop = [
      for (final item in items)
        if (item.modes.contains(NavigationItemMode.desktop)) item,
    ];
    final index = desktop.indexWhere(
      (item) => item.label == PageLabel.networkTunnel,
    );
    if (system.isWindows) {
      expect(index, greaterThanOrEqualTo(0));
      expect(desktop[index].glyph, AppGlyphs.networkTunnel);
      expect(desktop[index + 1].label, PageLabel.tools);
    } else {
      expect(index, -1);
    }
  });

  test('logs open from the tools list alone', () {
    for (final mode in NavigationItemMode.values) {
      expect(
        labelsFor(mode).contains(PageLabel.logs),
        mode == NavigationItemMode.more,
        reason: '$mode',
      );
    }
  });

  test(
    'phone capture controls the requests shortcut and Windows keeps all workspaces',
    () {
      expect(labelsFor(NavigationItemMode.mobile), [
        PageLabel.dashboard,
        PageLabel.proxies,
        PageLabel.profiles,
        if (usesWindowsSkyNavigation) ...[PageLabel.rules, PageLabel.requests],
        if (system.isWindows) PageLabel.networkTunnel,
        PageLabel.tools,
      ]);
      expect(
        labelsFor(NavigationItemMode.moreFull),
        usesWindowsSkyNavigation
            ? isNot(contains(PageLabel.requests))
            : contains(PageLabel.requests),
      );

      expect(labelsFor(NavigationItemMode.mobile, capturing: true), [
        PageLabel.dashboard,
        PageLabel.proxies,
        PageLabel.profiles,
        if (usesWindowsSkyNavigation) PageLabel.rules,
        PageLabel.requests,
        if (system.isWindows) PageLabel.networkTunnel,
        PageLabel.tools,
      ]);
      expect(
        labelsFor(NavigationItemMode.moreFull, capturing: true),
        isNot(contains(PageLabel.requests)),
      );
    },
  );
}
