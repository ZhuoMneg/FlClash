import 'package:fl_clash/enum/enum.dart';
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

  const windows = Navigation.forPlatform(isWindows: true);
  const upstream = Navigation.forPlatform(isWindows: false);

  List<PageLabel> labelsFor(
    NavigationItemMode mode, {
    bool capturing = false,
    bool trafficStatistics = true,
  }) => [
    for (final item in upstream.getItems(
      openLogs: true,
      hasProxies: true,
      capturing: capturing,
      trafficStatistics: trafficStatistics,
    ))
      if (item.modes.contains(mode)) item.label,
  ];

  test('the desktop sidebar lists requests before proxies while HTTP is '
      'captured, and after profiles otherwise', () {
    expect(labelsFor(NavigationItemMode.desktop), [
      PageLabel.dashboard,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.requests,
      PageLabel.logs,
      PageLabel.usage,
      PageLabel.tools,
    ]);
    expect(labelsFor(NavigationItemMode.desktop, capturing: true), [
      PageLabel.dashboard,
      PageLabel.requests,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.logs,
      PageLabel.usage,
      PageLabel.tools,
    ]);
  });

  test('Windows keeps the six main destinations and their original icons', () {
    for (final capturing in [false, true]) {
      for (final recording in [false, true]) {
        final items = windows.getItems(
          openLogs: true,
          hasProxies: true,
          capturing: capturing,
          trafficStatistics: recording,
        );
        expect(
          [
            for (final item in items)
              if (item.modes.contains(NavigationItemMode.desktop))
                (item.label, item.glyph),
          ],
          [
            (PageLabel.dashboard, AppGlyphs.dashboard),
            (PageLabel.proxies, AppGlyphs.proxies),
            (PageLabel.requests, AppGlyphs.requests),
            (PageLabel.profiles, AppGlyphs.profiles),
            (PageLabel.networkTunnel, AppGlyphs.networkTunnel),
            (PageLabel.tools, AppGlyphs.tools),
          ],
        );
        expect(
          [
            for (final item in items)
              if (item.modes.contains(NavigationItemMode.mobile)) item.label,
          ],
          [
            PageLabel.dashboard,
            PageLabel.proxies,
            if (capturing) PageLabel.requests,
            PageLabel.profiles,
            PageLabel.tools,
          ],
        );
        for (final label in [PageLabel.usage, PageLabel.logs]) {
          expect(items.singleWhere((i) => i.label == label).modes, [
            NavigationItemMode.more,
          ]);
        }
      }
    }
  });

  test('Windows only lists proxies and logs when available', () {
    final items = windows.getItems();
    expect(
      [
        for (final item in items)
          if (item.modes.contains(NavigationItemMode.desktop)) item.label,
      ],
      [
        PageLabel.dashboard,
        PageLabel.requests,
        PageLabel.profiles,
        PageLabel.networkTunnel,
        PageLabel.tools,
      ],
    );
    expect(items.singleWhere((i) => i.label == PageLabel.logs).modes, isEmpty);
  });

  test('logs sit in the desktop sidebar and the mobile tools list', () {
    for (final mode in NavigationItemMode.values) {
      expect(
        labelsFor(mode).contains(PageLabel.logs),
        mode == NavigationItemMode.desktop || mode == NavigationItemMode.more,
        reason: '$mode',
      );
    }
  });

  test('usage leaves the desktop sidebar while traffic statistics are off', () {
    for (final mode in NavigationItemMode.values) {
      expect(
        labelsFor(mode).contains(PageLabel.usage),
        mode == NavigationItemMode.desktop || mode == NavigationItemMode.more,
        reason: 'recording, $mode',
      );
      expect(
        labelsFor(mode, trafficStatistics: false).contains(PageLabel.usage),
        mode == NavigationItemMode.more,
        reason: 'not recording, $mode',
      );
    }
  });

  test('requests leaves the tools list for the mobile bar only while HTTP '
      'is captured', () {
    expect(labelsFor(NavigationItemMode.mobile), [
      PageLabel.dashboard,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.tools,
    ]);
    expect(
      labelsFor(NavigationItemMode.moreFull),
      contains(PageLabel.requests),
    );

    expect(labelsFor(NavigationItemMode.mobile, capturing: true), [
      PageLabel.dashboard,
      PageLabel.requests,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.tools,
    ]);
    expect(
      labelsFor(NavigationItemMode.moreFull, capturing: true),
      isNot(contains(PageLabel.requests)),
    );
  });
}
