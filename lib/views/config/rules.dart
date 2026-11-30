import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/features.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/views/config/providers.dart';
import 'package:fl_clash/views/profiles/custom/rules.dart';
import 'package:fl_clash/views/profiles/extend/extend.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class AddedRulesView extends ConsumerStatefulWidget {
  const AddedRulesView({super.key});

  @override
  ConsumerState<AddedRulesView> createState() => _AddedRulesViewState();
}

class _AddedRulesViewState extends ConsumerState<AddedRulesView> {
  final _key = uniqueId;
  var _query = SearchQuery('');
  final _searchTexts = Expando<String>();

  List<Rule> _visibleRules(List<Rule> rules) {
    return rules
        .whereMatches(_query, (rule) => rule.searchFields, texts: _searchTexts)
        .toList();
  }

  void _handleSearch(String query) {
    setState(() {
      _query = SearchQuery(query);
    });
  }

  Future<void> _handleAddOrUpdate([Rule? rule]) async {
    final exits = customExitsOf(ref.read(globalRulesProvider).value ?? []);
    final res = await showFormSheet<Rule>(
      context: context,
      builder: (_) => RuleForm(rule: rule, exits: exits),
    );
    if (res == null || !mounted) {
      return;
    }
    ref.read(globalRulesProvider.notifier).put(res);
  }

  void _handleQuickActions() {
    showNestedSheet<void>(
      context,
      builder: (_) => RulePresetSheet(
        onAdd: (rules) => ref.read(globalRulesProvider.notifier).putAll(rules),
      ),
    );
  }

  void _handleSelected(int ruleId) {
    ref.read(itemsProvider(_key).notifier).update((selectedRules) {
      final newSelectedRules = Set<int>.from(selectedRules)
        ..addOrRemove(ruleId);
      return newSelectedRules;
    });
  }

  void _handleSelectAll() {
    final ids = _visibleRules(
      ref.read(globalRulesProvider).value ?? [],
    ).map((item) => item.id).toSet();
    ref.read(itemsProvider(_key).notifier).update((selected) {
      return selected.containsAll(ids) ? {} : ids;
    });
  }

  Future<void> _handleDelete() async {
    final appLocalizations = context.appLocalizations;
    final res = await dialogs.showMessage(
      title: appLocalizations.tip,
      message: TextSpan(
        text: appLocalizations.deleteMultipTip(appLocalizations.rule),
      ),
      destructive: true,
      confirmText: appLocalizations.delete,
    );
    if (res != true || !mounted) {
      return;
    }
    final selectedRules = ref.read(itemsProvider(_key));
    final deletedIds = _visibleRules(
      ref.read(globalRulesProvider).value ?? [],
    ).map((item) => item.id).where(selectedRules.contains).toSet();
    ref.read(globalRulesProvider.notifier).delAll(deletedIds);
    ref.read(itemsProvider(_key).notifier).value = selectedRules.difference(
      deletedIds,
    );
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final rulesState = ref.watch(globalRulesProvider);
    final rules = _visibleRules(rulesState.value ?? []);
    final isSearching = _query.isNotEmpty;
    final selectedRules = ref.watch(itemsProvider(_key));
    final isSelecting = selectedRules.isNotEmpty;
    final selectionActions = [
      IconButtonData(
        glyph: AppGlyphs.delete,
        onPressed: _handleDelete,
        tooltip: appLocalizations.delete,
      ),
      IconButtonData(
        glyph: AppGlyphs.selectAll,
        onPressed: _handleSelectAll,
        tooltip: appLocalizations.selectAll,
      ),
    ];
    return PopGuard(
      onPop: isSelecting
          ? (_) {
              ref.read(itemsProvider(_key).notifier).value = {};
              return false;
            }
          : null,
      child: Scaffold(
        title: appLocalizations.addedRules,
        searchState: AppBarSearchState(onSearch: _handleSearch),
        actions: [
          if (!isSelecting)
            IconButton(
              tooltip: appLocalizations.add,
              onPressed: _handleAddOrUpdate,
              icon: const GlyphIcon(AppGlyphs.addCircle),
            ),
        ],
        iconActions: [
          if (!isSelecting)
            IconButtonData(
              glyph: AppGlyphs.rulePresets,
              onPressed: _handleQuickActions,
              tooltip: appLocalizations.quickActions,
            ),
        ],
        selectionActions: isSelecting ? selectionActions : const [],
        body: NullStatusSwitcher(
          isLoading: rulesState.isLoading,
          isEmpty: rules.isEmpty,
          isSearching: isSearching,
          nullStatus: NullStatus(
            label: appLocalizations.nullTip(appLocalizations.rule),
            illustration: NullStatusIllustration.rules,
          ),
          child: Builder(
            builder: (context) => isSearching
                ? PrismListView(
                    padding: _listPadding(context),
                    itemBuilder: (_, index) =>
                        _buildRuleItem(rules, index, selectedRules),
                    itemExtent: ruleItemHeight,
                    itemCount: rules.length,
                  )
                : PrismReorderableListView(
                    padding: _listPadding(context),
                    itemBuilder: (_, index) => ReorderDragStartListener(
                      key: ObjectKey(rules[index]),
                      index: index,
                      child: _buildRuleItem(rules, index, selectedRules),
                    ),
                    proxyDecorator: (child, index, animation) =>
                        commonProxyDecorator(
                          _buildRuleItem(rules, index, selectedRules),
                          index,
                          animation,
                        ),
                    itemExtent: ruleItemHeight,
                    itemCount: rules.length,
                    onReorderItem: (oldIndex, newIndex) => ref
                        .read(globalRulesProvider.notifier)
                        .order(oldIndex, newIndex),
                  ),
          ),
        ),
      ),
    );
  }

  EdgeInsets _listPadding(BuildContext context) => EdgeInsets.fromLTRB(
    16,
    context.contentTopPadding,
    16,
    16 + context.bottomInset,
  );

  Widget _buildRuleItem(List<Rule> rules, int index, Set<dynamic> selected) {
    final rule = rules[index];
    return ItemPositionProvider(
      key: ObjectKey(rule),
      position: ItemPosition.get(index, rules.length),
      child: RuleItem(
        isEditing: selected.isNotEmpty,
        rule: rule,
        isSelected: selected.contains(rule.id),
        onSelected: () {
          _handleSelected(rule.id);
        },
        onEdit: (Rule rule) {
          _handleAddOrUpdate(rule);
        },
      ),
    );
  }
}

enum _RuleScope { global, profile, sets }

class RoutingWorkspaceView extends ConsumerStatefulWidget {
  const RoutingWorkspaceView({super.key});

  @override
  ConsumerState<RoutingWorkspaceView> createState() => _RoutingWorkspaceState();
}

class _RoutingWorkspaceState extends ConsumerState<RoutingWorkspaceView> {
  _RuleScope _scope = _RuleScope.global;
  var _search = SearchQuery('');
  int? _pendingProfile;
  bool _applying = false;

  Future<void> _apply(int profileId) async {
    setState(() => _applying = true);
    try {
      final applied = await ref
          .read(setupActionProvider.notifier)
          .applyProfile();
      if (applied && mounted && _pendingProfile == profileId) {
        setState(() => _pendingProfile = null);
      }
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  void _manage(Profile? profile) {
    final editor = switch (_scope) {
      _RuleScope.global => const AddedRulesView(),
      _RuleScope.profile when profile?.type == ProfileType.custom =>
        ProfileIdProvider(
          profileId: profile!.id,
          child: CustomRulesView(profile.id),
        ),
      _RuleScope.profile when profile != null => ExtendView(
        profileId: profile.id,
      ),
      _RuleScope.sets => const ClashProvidersView(),
      _ => null,
    };
    if (editor != null) showNestedSheet<void>(context, builder: (_) => editor);
  }

  Future<void> _edit(Profile? profile, [Rule? rule]) async {
    final global = _scope == _RuleScope.global;
    if (!global && (profile == null || profile.type == ProfileType.custom)) {
      _manage(profile);
      return;
    }
    final exits = customExitsOf([
      ...?ref.read(globalRulesProvider).value,
      if (!global) ...?ref.read(profileRulesProvider(profile!.id)).value,
    ]);
    final result = await showFormSheet<Rule>(
      context: context,
      builder: (_) => RuleForm(rule: rule, exits: exits),
    );
    if (result == null || !mounted) return;
    if (global) {
      ref.read(globalRulesProvider.notifier).put(result);
    } else {
      ref.read(profileRulesProvider(profile!.id).notifier).put(result);
      setState(() => _pendingProfile = profile.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final profile = ref.watch(currentProfileProvider);
    final sets = _scope == _RuleScope.sets;
    final state = switch (_scope) {
      _RuleScope.global => ref.watch(globalRulesProvider),
      _RuleScope.profile when profile != null => ref.watch(
        profileRulesProvider(profile.id),
      ),
      _ => const AsyncData(<Rule>[]),
    };
    final providers = sets
        ? ref.watch(clashProvidersProvider)
        : const AsyncData(<ClashProvider>[]);
    final rules = (state.value ?? const <Rule>[]).indexed
        .where((entry) => _search.matches(entry.$2.searchFields))
        .toList();
    final resources = (providers.value ?? const <ClashProvider>[])
        .where((p) => _search.matches([p.label, p.url, p.behavior.name]))
        .toList();
    final count = sets ? resources.length : rules.length;
    final available = _scope != _RuleScope.profile || profile != null;
    final globalForProfile =
        _scope == _RuleScope.global &&
        profile != null &&
        profile.type != ProfileType.custom;
    final disabled = globalForProfile
        ? ref.watch(profileDisabledRuleIdsProvider(profile.id)).value?.toSet()
        : null;
    final directEdit =
        !sets &&
        (_scope == _RuleScope.global || profile?.type != ProfileType.custom);
    final caption = switch (_scope) {
      _RuleScope.global =>
        globalForProfile
            ? '${l.activeProfile} · ${profile.label}'
            : l.editGlobalRules,
      _RuleScope.profile =>
        profile == null
            ? l.nullTip(l.profile)
            : profile.type == ProfileType.custom
            ? profile.label
            : '${profile.label} · ${l.addedRulesAfterScript}',
      _RuleScope.sets => l.ruleProviders,
    };

    return Scaffold(
      title: l.rules,
      body: AppBarClearance(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 720;
              final summary = Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: 8,
                spacing: 12,
                children: [
                  SegmentedControl<_RuleScope>(
                    segments: [
                      (_RuleScope.global, l.global),
                      (_RuleScope.profile, l.profile),
                      (_RuleScope.sets, l.ruleSet),
                    ],
                    value: _scope,
                    size: TonalButtonSize.compact,
                    onChanged: (scope) => setState(() => _scope = scope),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (profile != null && _pendingProfile == profile.id)
                        OutlinedButton(
                          onPressed: _applying
                              ? null
                              : () => _apply(profile.id),
                          child: Text(l.applyNow),
                        ),
                      if (!wide)
                        IconButton(
                          tooltip: l.ruleMatchHistory,
                          onPressed: () => showNestedSheet<void>(
                            context,
                            builder: (_) => Scaffold(
                              title: l.ruleMatchHistory,
                              body: const AppBarClearance(
                                child: SingleChildScrollView(
                                  child: _RuleMatchHistory(),
                                ),
                              ),
                            ),
                          ),
                          icon: const GlyphIcon(AppGlyphs.filter),
                        ),
                      OutlinedButton(
                        onPressed: available ? () => _manage(profile) : null,
                        child: Text(l.edit),
                      ),
                      if (directEdit)
                        FilledButton(
                          onPressed: available ? () => _edit(profile) : null,
                          child: Text(l.addRule),
                        ),
                    ],
                  ),
                ],
              );
              final table = Container(
                decoration: ShapeDecoration(
                  shape: AppShape.lg.copyWith(
                    side: context.colorScheme.cardEdge,
                  ),
                  color: context.raisedSurfaceLevel.colorOf(
                    context.colorScheme,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        spacing: 10,
                        children: [
                          Expanded(
                            child: TextField(
                              decoration: InputDecoration(
                                hintText: l.search,
                                prefixIcon: const GlyphIcon(
                                  AppGlyphs.search,
                                  size: 18,
                                ),
                                isDense: true,
                              ),
                              onChanged: (text) =>
                                  setState(() => _search = SearchQuery(text)),
                            ),
                          ),
                          Text(
                            sets
                                ? '${l.ruleSet} · $count'
                                : l.rulesCount(count, count.compact),
                            style: AppTextStyle.caption1.of(context),
                          ),
                        ],
                      ),
                    ),
                    if (!sets)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        child: _RuleColumns(
                          index: '#',
                          kind: l.ipType,
                          payload: l.content,
                          target: l.ruleTarget,
                          header: true,
                          toggle: globalForProfile
                              ? Text(
                                  l.enabled,
                                  style: AppTextStyle.caption1.of(context),
                                )
                              : null,
                        ),
                      ),
                    Expanded(
                      child: NullStatusSwitcher(
                        isLoading: state.isLoading || providers.isLoading,
                        isEmpty: count == 0,
                        isSearching: _search.isNotEmpty,
                        nullStatus: NullStatus(
                          label: l.nullTip(sets ? l.ruleSet : l.rule),
                          illustration: NullStatusIllustration.rules,
                        ),
                        child: ListView.builder(
                          padding: EdgeInsets.only(bottom: context.bottomInset),
                          itemCount: count,
                          itemBuilder: (_, i) {
                            if (sets) {
                              final p = resources[i];
                              return ListItem(
                                title: Text(p.label),
                                subtitle: Text(
                                  '${p.behavior.name} · ${p.format.name}',
                                ),
                                onTap: () => _manage(profile),
                              );
                            }
                            final (index, rule) = rules[i];
                            return PressSurface(
                              fill: Colors.transparent,
                              shape: AppShape.all(AppCorner.none),
                              onPressed: () => _edit(profile, rule),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 11,
                              ),
                              child: _RuleColumns(
                                index: '${index + 1}',
                                kind: rule.ruleAction.value,
                                payload: rule.realContent ?? '*',
                                target: rule.realTarget ?? '—',
                                toggle: globalForProfile
                                    ? Switch(
                                        semanticLabel:
                                            '${profile.label} · ${l.enabled} · ${rule.realContent ?? rule.ruleAction.value}',
                                        value:
                                            disabled != null &&
                                            !disabled.contains(rule.id),
                                        onChanged: disabled == null || _applying
                                            ? null
                                            : (enabled) {
                                                final notifier = ref.read(
                                                  profileDisabledRuleIdsProvider(
                                                    profile.id,
                                                  ).notifier,
                                                );
                                                if (enabled) {
                                                  notifier.del(rule.id);
                                                } else {
                                                  notifier.put(rule.id);
                                                }
                                                setState(
                                                  () => _pendingProfile =
                                                      profile.id,
                                                );
                                              },
                                      )
                                    : null,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: ShapeDecoration(
                      shape: AppShape.lg.copyWith(
                        side: context.colorScheme.cardEdge,
                      ),
                      color: context.raisedSurfaceLevel.colorOf(
                        context.colorScheme,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 8,
                      children: [
                        summary,
                        Text(
                          caption,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.footnote.of(context),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 14,
                            children: [
                              Expanded(child: table),
                              const SizedBox(
                                width: 262,
                                child: SingleChildScrollView(
                                  child: _RuleMatchHistory(),
                                ),
                              ),
                            ],
                          )
                        : table,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _RuleColumns extends StatelessWidget {
  const _RuleColumns({
    required this.index,
    required this.kind,
    required this.payload,
    required this.target,
    this.header = false,
    this.toggle,
  });
  final Widget? toggle;
  final String index;
  final String kind;
  final String payload;
  final String target;
  final bool header;

  @override
  Widget build(BuildContext context) {
    final style = AppTextStyle.footnote.of(context, emphasized: header);
    Widget cell(String text, {Color? color}) => EmojiText(
      text,
      maxLines: header ? 1 : 2,
      overflow: TextOverflow.ellipsis,
      style: style.copyWith(color: color),
    );
    return Row(
      spacing: 8,
      children: [
        if (toggle != null) SizedBox(width: 52, child: toggle),
        SizedBox(width: 24, child: cell(index)),
        Expanded(flex: 3, child: cell(kind)),
        Expanded(flex: 5, child: cell(payload)),
        Expanded(
          flex: 3,
          child: cell(
            target,
            color: header ? null : context.colorScheme.primary,
          ),
        ),
      ],
    );
  }
}

class _RuleMatchHistory extends ConsumerStatefulWidget {
  const _RuleMatchHistory();
  @override
  ConsumerState<_RuleMatchHistory> createState() => _RuleMatchHistoryState();
}

class _RuleMatchHistoryState extends ConsumerState<_RuleMatchHistory> {
  String _host = '';
  bool _searched = false;
  TrackerInfo? _hit;
  void _lookup() {
    final host = _host.trim().toLowerCase();
    setState(() {
      _searched = true;
      _hit = ref
          .read(requestsProvider)
          .list
          .reversed
          .where(
            (c) =>
                c.metadata.host.toLowerCase() == host ||
                c.metadata.destinationIP.toLowerCase() == host,
          )
          .firstOrNull;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final hit = _hit;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: ShapeDecoration(
        shape: AppShape.lg.copyWith(side: context.colorScheme.cardEdge),
        color: context.raisedSurfaceLevel.colorOf(context.colorScheme),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(l.ruleMatchHistory, style: AppTextStyle.headline.of(context)),
          TextField(
            decoration: InputDecoration(hintText: '${l.domain} / IP'),
            onChanged: (text) => setState(() {
              _host = text;
              _searched = false;
              _hit = null;
            }),
            onSubmitted: (value) {
              if (value.trim().isNotEmpty) _lookup();
            },
          ),
          FilledButton(
            onPressed: _host.trim().isEmpty ? null : _lookup,
            child: Text(l.search),
          ),
          if (hit != null) ...[
            Text('${l.rule} · ${trackerRuleText(l, hit)}'),
            if (hit.chains.isNotEmpty)
              EmojiText('${l.outbound} · ${hit.chains.reversed.join(' › ')}'),
          ] else if (_searched)
            Text(l.noSearchResults),
        ],
      ),
    );
  }
}
