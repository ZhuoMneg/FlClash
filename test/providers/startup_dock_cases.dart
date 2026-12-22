part of 'state_derived_test.dart';

void _registerStartupDock() {
  group('the dock while the app starts', () {
    Group group(String name, {bool hidden = false}) =>
        Group(name: name, type: GroupType.Selector, hidden: hidden);

    ({ProviderContainer container, List<List<PageLabel>> dock}) startUp({
      Mode mode = Mode.rule,
    }) {
      final started = ProviderContainer(
        overrides: [
          ...buildConfigOverrides(
            Config(
              themeProps: const ThemeProps(),
              appSettingProps: const AppSettingProps(openLogs: true),
              patchClashConfig: defaultClashConfig.copyWith(mode: mode),
            ),
          ),
          profilesProvider.overrideWith(
            () => TestProfiles([Profile.normal(label: 'saved')]),
          ),
        ],
      );
      addTearDown(started.dispose);
      started.read(viewSizeProvider.notifier).value = const Size(400, 800);
      final dock = <List<PageLabel>>[];
      started.listen(currentNavigationItemsStateProvider, (_, next) {
        dock.add([for (final item in next.value) item.label]);
      }, fireImmediately: true);
      return (container: started, dock: dock);
    }

    test('keeps the proxies item from the saved profile until init ends, by '
        'which time the groups are in', () async {
      final run = startUp();
      expect(run.dock.single, contains(PageLabel.proxies));

      await pumpEventQueue();
      run.container.read(groupsProvider.notifier).value = [group('Proxy')];
      await pumpEventQueue();
      run.container.read(initProvider.notifier).value = true;
      await pumpEventQueue();

      expect(
        run.dock.every((items) => items.contains(PageLabel.proxies)),
        isTrue,
      );
      expect(run.dock.last, run.dock.first);
    });

    test('drops the proxies item when init ends without any group', () async {
      final run = startUp();

      await pumpEventQueue();
      run.container.read(initProvider.notifier).value = true;
      await pumpEventQueue();

      expect(run.dock.map((items) => items.contains(PageLabel.proxies)), [
        true,
        false,
      ]);
    });

    test('never shows the proxies item in direct mode', () async {
      final run = startUp(mode: Mode.direct);

      await pumpEventQueue();
      run.container.read(initProvider.notifier).value = true;
      await pumpEventQueue();
      run.container.read(groupsProvider.notifier).value = [group('Proxy')];
      await pumpEventQueue();

      expect(
        run.dock.any((items) => items.contains(PageLabel.proxies)),
        isFalse,
      );
    });

    test('a rejected config, for which the core reports only the hidden '
        'GLOBAL, hides the proxies item in rule mode once init ends', () async {
      final run = startUp();

      await pumpEventQueue();
      run.container.read(groupsProvider.notifier).value = [
        group('GLOBAL', hidden: true),
      ];
      await pumpEventQueue();
      expect(run.dock.last, contains(PageLabel.proxies));
      run.container.read(initProvider.notifier).value = true;
      await pumpEventQueue();

      expect(run.dock.map((items) => items.contains(PageLabel.proxies)), [
        true,
        false,
      ]);
    });

    for (final (mode, kept) in [(Mode.rule, false), (Mode.global, true)]) {
      test('switching to a config without groups, for which the core reports '
          'only GLOBAL, ${kept ? 'keeps' : 'drops'} the proxies item in '
          '${mode.name} mode', () async {
        final run = startUp(mode: mode);
        run.container.read(initProvider.notifier).value = true;
        run.container.read(groupsProvider.notifier).value = [group('Proxy')];
        await pumpEventQueue();
        expect(run.dock.last, contains(PageLabel.proxies));
        run.dock.clear();

        run.container.read(groupsProvider.notifier).value = [
          group('GLOBAL', hidden: true),
        ];
        await pumpEventQueue();

        expect(
          run.dock.map((items) => items.contains(PageLabel.proxies)),
          kept ? isEmpty : [false],
        );
        expect(
          run.container
              .read(currentNavigationItemsStateProvider)
              .value
              .any((item) => item.label == PageLabel.proxies),
          kept,
        );
      });
    }
  });
}
