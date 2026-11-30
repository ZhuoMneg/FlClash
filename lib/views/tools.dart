import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/about.dart';
import 'package:fl_clash/views/access.dart';
import 'package:fl_clash/views/backup_and_restore.dart';
import 'package:fl_clash/views/config/general.dart';
import 'package:fl_clash/views/hotkey.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'config/advanced.dart';
import 'config/network.dart';
import 'developer.dart';
import 'disclaimer.dart';
import 'theme.dart';

class ToolsView extends ConsumerStatefulWidget {
  const ToolsView({super.key});

  @override
  ConsumerState<ToolsView> createState() => _ToolViewState();
}

class _ToolViewState extends ConsumerState<ToolsView> {
  late final ScrollController _controller;
  final _sections = List.generate(5, (_) => GlobalKey());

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

  Widget _buildNavigationMenuItem(NavigationItem navigationItem) {
    return ListItem.open(
      leading: GlyphIcon(navigationItem.glyph),
      title: Text(navigationItem.label.label),
      widget: navigationItem.builder(context),
      forceFull: navigationItem.modes.contains(NavigationItemMode.moreFull),
    );
  }

  @override
  Widget build(BuildContext context) {
    final developerMode = ref.watch(
      appSettingProvider.select((state) => state.developerMode),
    );
    final l = context.appLocalizations;
    final navigationItems = ref
        .watch(moreToolsSelectorStateProvider)
        .navigationItems;
    final sections = <(String, List<Widget>)>[
      (
        l.style,
        [
          const _ThemeModeRow(),
          const ThemeAccentPresets(),
          if (system.isMacOS || system.isWindows)
            ConfigToggleItem(
              title: (l) => l.backgroundBlur,
              selector: themeSettingProvider.select(
                (state) => state.sidebarBlur,
              ),
              onChanged: (ref, value) => ref
                  .read(themeSettingProvider.notifier)
                  .update((state) => state.copyWith(sidebarBlur: value)),
            ),
          const _ThemeItem(),
          const _LocaleItem(),
        ],
      ),
      (
        l.network,
        [
          if (system.isDesktop) ...const [SystemProxyItem(), TUNItem()],
          if (system.isAndroid) ...const [
            VpnSystemProxyItem(),
            Ipv6Item(),
            _AccessItem(),
          ],
          const PortItem(),
          const _GeneralItem(),
        ],
      ),
      (
        l.logsAndDiagnostics,
        [
          ...navigationItems.map(_buildNavigationMenuItem),
          if (system.isDesktop) const _HotkeyItem(),
          const _AdvancedConfigItem(),
          if (developerMode) const _DeveloperItem(),
        ],
      ),
      (l.backup, [const _BackupItem()]),
      (l.other, [const _InfoItem(), const _DisclaimerItem()]),
    ];
    return Scaffold(
      title: l.settings,
      header: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 660) return const SizedBox.shrink();
          return Padding(
            padding: context.listInsets.page(bottom: 6),
            child: Card(
              inert: true,
              padding: const EdgeInsets.all(6),
              child: Wrap(
                spacing: 4,
                children: [
                  for (var i = 0; i < sections.length; i++)
                    TonalButton(
                      size: TonalButtonSize.compact,
                      label: sections[i].$1,
                      onPressed: () => Scrollable.ensureVisible(
                        _sections[i].currentContext!,
                        duration: context.motionDuration(commonDuration),
                        curve: Curves.easeOut,
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
      body: Builder(
        builder: (context) => SingleChildScrollView(
          key: toolsStoreKey,
          controller: _controller,
          padding: context.listInsets.page(
            top: context.sectionsTopPadding,
            bottom: 20 + context.bottomInset,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < sections.length; i++)
                KeyedSubtree(
                  key: _sections[i],
                  child: generateSection(
                    title: sections[i].$1,
                    items: sections[i].$2,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemeModeRow extends ConsumerWidget {
  const _ThemeModeRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.appLocalizations;
    final mode = ref.watch(
      themeSettingProvider.select(
        (s) => (s.themeMode, s.themeMode == ThemeMode.dark && s.pureBlack),
      ),
    );
    return ListItem<(ThemeMode, bool)>.options(
      leading: const GlyphIcon(AppGlyphs.sun),
      title: Text(l.themeMode),
      options: const [
        (ThemeMode.light, false),
        (ThemeMode.dark, false),
        (ThemeMode.dark, true),
        (ThemeMode.system, false),
      ],
      value: mode,
      textBuilder: (value) => switch (value) {
        (ThemeMode.system, _) => l.auto,
        (ThemeMode.light, _) => l.light,
        (ThemeMode.dark, false) => l.dark,
        (ThemeMode.dark, true) => l.pureBlack,
      },
      onChanged: (value) => ref
          .read(themeSettingProvider.notifier)
          .update(
            (state) => state.copyWith(
              themeMode: value.$1,
              pureBlack: value.$1 == ThemeMode.dark
                  ? value.$2
                  : state.pureBlack,
            ),
          ),
    );
  }
}

class _LocaleItem extends ConsumerWidget {
  const _LocaleItem();

  String _getLocaleString(BuildContext context, Locale? locale) {
    if (locale == null) return context.appLocalizations.defaultText;
    return locale.label;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(
      appSettingProvider.select((state) => state.locale),
    );
    final currentLocale = getLocaleForString(locale);
    return ListItem<Locale?>.options(
      leading: const GlyphIcon(AppGlyphs.language),
      title: Text(context.appLocalizations.language),
      options: [null, ...AppLocalizations.supportedLocales],
      onChanged: (Locale? locale) {
        ref
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(locale: locale?.toString()));
      },
      textBuilder: (locale) => _getLocaleString(context, locale),
      value: currentLocale == null
          ? null
          : basicLocaleListResolution([
              currentLocale,
            ], AppLocalizations.supportedLocales),
    );
  }
}

class _ThemeItem extends StatelessWidget {
  const _ThemeItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.paintbrush),
      title: Text(context.appLocalizations.theme),
      widget: const ThemeView(),
    );
  }
}

class _BackupItem extends StatelessWidget {
  const _BackupItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.cloudSync),
      title: Text(context.appLocalizations.backupAndRestore),
      widget: const BackupAndRestore(),
    );
  }
}

class _HotkeyItem extends StatelessWidget {
  const _HotkeyItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.keyboard),
      title: Text(context.appLocalizations.hotkeyManagement),
      widget: const HotKeyView(),
    );
  }
}

class _AccessItem extends StatelessWidget {
  const _AccessItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.appsList),
      title: Text(context.appLocalizations.accessControl),
      widget: const AccessView(),
    );
  }
}

class _GeneralItem extends StatelessWidget {
  const _GeneralItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.settings),
      title: Text(context.appLocalizations.general),
      widget: const GeneralView(),
    );
  }
}

class _AdvancedConfigItem extends StatelessWidget {
  const _AdvancedConfigItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.wrench),
      title: Text(context.appLocalizations.advancedConfig),
      widget: const AdvancedConfigView(),
    );
  }
}

class _DisclaimerItem extends StatelessWidget {
  const _DisclaimerItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.gavel),
      title: Text(context.appLocalizations.disclaimer),
      widget: const DisclaimerView(),
    );
  }
}

class _InfoItem extends StatelessWidget {
  const _InfoItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.info),
      title: Text(context.appLocalizations.about),
      widget: const AboutView(),
    );
  }
}

class _DeveloperItem extends StatelessWidget {
  const _DeveloperItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.cpu),
      title: Text(context.appLocalizations.developerMode),
      widget: const DeveloperView(),
    );
  }
}
