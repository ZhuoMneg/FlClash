import 'dart:async';
import 'dart:math';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/common.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'card.dart';
import 'common.dart';
import 'group_tabs.dart';

class ProxiesTabView extends ConsumerStatefulWidget {
  const ProxiesTabView({super.key, this.workspace = false});

  final bool workspace;

  static Map<String, PageStorageKey> pageListStoreMap = {};

  @override
  ConsumerState<ProxiesTabView> createState() => ProxiesTabViewState();
}

class ProxiesTabViewState extends ConsumerState<ProxiesTabView>
    with TickerProviderStateMixin {
  TabController? _tabController;
  final Map<String, ScrollController> _scrollControllers = {};
  int _columns = 1;

  @override
  void initState() {
    super.initState();
    ref.listenManual(proxiesTabControllerStateProvider, (prev, next) {
      if (prev == next) {
        return;
      }
      if (!stringListEquality.equals(prev?.groupNames, next.groupNames)) {
        final groupNames = next.groupNames;
        final currentGroupName = next.currentGroupName;
        final index = groupNames.indexWhere((item) => item == currentGroupName);
        _updateTabController(groupNames.length, index);
      }
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    _destroyTabController();
    for (final controller in _scrollControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  ScrollController _scrollControllerOf(String groupName) {
    return _scrollControllers.putIfAbsent(
      groupName,
      () => sheetScrollController(context),
    );
  }

  // The page of a dropped group still holds its controller until this frame
  // unmounts it.
  void _pruneScrollControllers(List<Group> groups) {
    final names = {for (final group in groups) group.name};
    final dropped = [
      for (final entry in _scrollControllers.entries)
        if (!names.contains(entry.key)) entry,
    ];
    for (final entry in dropped) {
      _scrollControllers.remove(entry.key);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => entry.value.dispose(),
      );
    }
  }

  void scrollToGroupSelected() {
    final group = currentGroup;
    final controller = _scrollControllers[group?.name];
    if (group == null || controller == null) {
      return;
    }
    final cardType = ref.read(proxiesTabStateProvider).proxyCardType;
    final rowOffset = selectedRowOffset(
      proxies: group.all,
      selectedProxyName: ref.read(selectedProxyNameProvider(group.name)),
      columns: _columns,
      rowExtent: getRowExtent(cardType),
    );
    if (rowOffset == null) {
      return;
    }
    animateScrollTo(controller, rowOffset);
  }

  Future<void> delayTestCurrentGroup() async {
    final group = currentGroup;
    if (group == null) {
      return;
    }
    await ref
        .read(proxiesActionProvider.notifier)
        .delayTestPageGroup(group.name);
  }

  Group? get currentGroup {
    return _getGroup(_tabController?.index);
  }

  Group? _getGroup(int? index) {
    final groups = ref.read(proxiesTabStateProvider).groups;
    if (index == null || index < 0 || index >= groups.length) {
      return null;
    }
    return groups[index];
  }

  void _tabControllerListener([int? index]) {
    final group = _getGroup(index ?? _tabController?.index);
    if (group == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      ref
          .read(proxiesActionProvider.notifier)
          .updateCurrentGroupName(group.name);
    });
  }

  void _destroyTabController() {
    _tabController?.removeListener(_tabControllerListener);
    _tabController?.dispose();
    _tabController = null;
  }

  // An empty group list keeps the previous controller: the outgoing tab bar
  // still drives it while the empty state animates in.
  void _updateTabController(int length, int index) {
    if (length == 0) {
      return;
    }
    _destroyTabController();
    final realIndex = index == -1 ? 0 : index;
    final controller = TabController(
      length: length,
      initialIndex: realIndex,
      vsync: this,
    );
    _tabController = controller;
    _tabControllerListener(realIndex);
    controller.addListener(_tabControllerListener);
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    ref.watch(themeSettingProvider.select((state) => state.textScale));
    final groups = ref.watch(
      proxiesTabStateProvider.select((state) => state.groups),
    );
    final cardType = ref.watch(
      proxiesTabStateProvider.select((state) => state.proxyCardType),
    );
    final proxiesLayout = ref.watch(
      proxiesStyleSettingProvider.select((state) => state.layout),
    );
    final isSearching = ref.watch(
      queryProvider(
        QueryTag.proxies,
      ).select((query) => SearchQuery(query).isNotEmpty),
    );
    final spacious = widget.workspace;
    _pruneScrollControllers(groups);
    final controller = _tabController;
    return NullStatusSwitcher(
      isEmpty: groups.isEmpty || controller == null,
      isSearching: isSearching,
      nullStatus: NullStatus(
        illustration: NullStatusIllustration.proxies,
        label: appLocalizations.nullTip(appLocalizations.proxies),
      ),
      child: controller == null
          ? const SizedBox.shrink()
          : AppBarClearance(
              child: Column(
                children: [
                  Padding(
                    padding: EdgeInsets.only(
                      top: context.contentTopPadding - context.appBarInset,
                      bottom: 16,
                    ),
                    child: GroupTabs(
                      controller: controller,
                      groups: groups,
                      spacious: spacious,
                    ),
                  ),
                  Expanded(
                    child: WidthBuilder(
                      builder: (_, width) {
                        final available = max(width - 32, 0.0);
                        final columns = spacious && width >= 700
                            ? switch (proxiesLayout) {
                                ProxiesLayout.standard =>
                                  ((available + 12) / 252).floor().clamp(3, 4),
                                ProxiesLayout.tight =>
                                  ((available + 8) / 200).floor().clamp(3, 6),
                                ProxiesLayout.loose =>
                                  ((available + 12) / 290).floor().clamp(2, 4),
                              }
                            : spacious &&
                                  proxiesLayout == ProxiesLayout.standard
                            ? max(1, ((available + 12) / 252).floor())
                            : getProxiesColumns(available, proxiesLayout);
                        _columns = columns;
                        return TabBarView(
                          controller: controller,
                          children: [
                            for (final group in groups)
                              ProxyGroupView(
                                key: ValueKey(group.name),
                                controller: _scrollControllerOf(group.name),
                                group: group,
                                columns: columns,
                                spacious: spacious,
                                cardType: cardType,
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class ProxyGroupView extends ConsumerWidget {
  final Group group;
  final ScrollController controller;
  final int columns;
  final bool spacious;
  final ProxyCardType cardType;

  const ProxyGroupView({
    super.key,
    required this.group,
    required this.controller,
    required this.columns,
    this.spacious = false,
    required this.cardType,
  });

  PageStorageKey _getPageStorageKey(WidgetRef ref) {
    final profile = ref.read(currentProfileProvider);
    final key =
        '${profile?.id}_${ScrollPositionCacheKey.proxiesTabList.name}_${group.name}';
    return ProxiesTabView.pageListStoreMap.updateCacheValue(
      key,
      () => PageStorageKey(key),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final proxies = group.all;
    final grid = Scrollbar(
      controller: controller,
      thumbVisibility: true,
      child: ArrivalCacheExtentBuilder(
        builder: (cacheExtent) => GridView.builder(
          key: _getPageStorageKey(ref),
          controller: controller,
          scrollCacheExtent: cacheExtent,
          padding: context.listInsets.page(bottom: 16 + context.bottomInset),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: proxyGridSpacing,
            crossAxisSpacing: spacious ? 12 : 8,
            mainAxisExtent: getItemHeight(cardType),
          ),
          itemCount: proxies.length,
          addAutomaticKeepAlives: false,
          findChildIndexCallback: proxyIndexFinder(proxies),
          itemBuilder: (_, index) {
            final proxy = proxies[index];
            return MemoBuilder(
              key: ValueKey(proxy.name),
              inputs: [
                proxy,
                group.name,
                group.type,
                group.testUrl,
                cardType,
                spacious,
              ],
              builder: (_) => ProxyCard(
                testUrl: group.testUrl,
                groupType: group.type,
                type: cardType,
                proxy: proxy,
                groupName: group.name,
                spacious: spacious,
              ),
            );
          },
        ),
      ),
    );
    return spacious
        ? Column(
            children: [
              _GroupHeading(group: group),
              Expanded(child: grid),
            ],
          )
        : grid;
  }
}

class _GroupHeading extends ConsumerWidget {
  const _GroupHeading({required this.group});
  final Group group;

  void _selectLowest(WidgetRef ref, BuildContext context) {
    String? best;
    int? minimum;
    for (final proxy in group.all) {
      final delay = ref.read(
        delayProvider(proxyName: proxy.name, testUrl: group.testUrl),
      );
      if (delay != null && delay > 0 && (minimum == null || delay < minimum)) {
        minimum = delay;
        best = proxy.name;
      }
    }
    if (best == null) {
      dialogs.showBanner(context.appLocalizations.noMeasuredDelays);
      return;
    }
    selectGroupProxy(
      ref,
      groupName: group.name,
      groupType: group.type,
      proxyName: best,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.appLocalizations;
    final testing = ref.watch(
      delayTestingGroupsProvider.select((s) => s.contains(group.name)),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final title = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              EmojiText(
                group.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.title3.of(context, emphasized: true),
              ),
              Text(
                group.type.name,
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: context.colorScheme.onSurfaceVariant),
              ),
            ],
          );
          final actions = Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton(
                onPressed: testing
                    ? null
                    : () => ref
                          .read(proxiesActionProvider.notifier)
                          .delayTestPageGroup(group.name),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 5,
                  children: [
                    if (testing)
                      const ActivityIndicator(size: 16)
                    else
                      const GlyphIcon(AppGlyphs.bolt, size: 16),
                    Text(l.delayTest),
                  ],
                ),
              ),
              if (group.type == GroupType.Selector)
                FilledButton(
                  onPressed: testing ? null : () => _selectLowest(ref, context),
                  child: Text(l.selectLowestDelay),
                ),
            ],
          );
          return constraints.maxWidth <
                  MediaQuery.textScalerOf(context).scale(540)
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [title, actions],
                )
              : Row(
                  spacing: 12,
                  children: [
                    Expanded(child: title),
                    actions,
                  ],
                );
        },
      ),
    );
  }
}
