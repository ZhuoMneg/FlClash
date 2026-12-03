import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../models/sky_snapshot.dart';
import '../tokens/sky_theme.dart';
import '../widgets/sky_button.dart';
import '../widgets/sky_card.dart';
import '../widgets/sky_chip.dart';
import '../widgets/sky_icons.dart';
import '../widgets/sky_input.dart';
import '../widgets/sky_overlay.dart';
import '../widgets/sky_segmented.dart';
import '../widgets/sky_switch.dart';

typedef SkyRoutingDispatch =
    FutureOr<Object?> Function(String action, Map<String, Object?> args);

const _scopes = {'profile': '配置规则', 'global': '全局规则', 'sets': '规则集'};
const _builtInTargets = ['DIRECT', 'REJECT'];
const _ruleTypes = {
  'DOMAIN-SUFFIX': 'DOMAIN-SUFFIX',
  'DOMAIN': 'DOMAIN',
  'DOMAIN-KEYWORD': 'DOMAIN-KEYWORD',
  'IP-CIDR': 'IP-CIDR',
  'GEOIP': 'GEOIP',
};

typedef _RuleAction = ({
  String name,
  String label,
  SkyIcons icon,
  int? direction,
});

const _moveUp = (
  name: 'ruleMove',
  label: '上移',
  icon: SkyIcons.up,
  direction: -1,
);
const _moveDown = (
  name: 'ruleMove',
  label: '下移',
  icon: SkyIcons.down,
  direction: 1,
);
const _delete = (
  name: 'ruleDelete',
  label: '删除',
  icon: SkyIcons.trash,
  direction: null,
);

class SkyRoutingPage extends StatefulWidget {
  const SkyRoutingPage({
    super.key,
    required this.snapshot,
    required this.onDispatch,
    this.embedded = false,
  });

  final SkySnapshotData snapshot;
  final SkyRoutingDispatch onDispatch;
  final bool embedded;

  @override
  State<SkyRoutingPage> createState() => _SkyRoutingPageState();
}

class _SkyRoutingPageState extends State<SkyRoutingPage> {
  final _search = TextEditingController();
  final _testHost = TextEditingController();
  final _testField = GlobalKey();
  final _testFocus = FocusScopeNode();
  final _pendingRules = <(String, String)>{};
  String _scope = 'profile';
  String _testedHost = '';

  @override
  void dispose() {
    _search.dispose();
    _testHost.dispose();
    _testFocus.dispose();
    super.dispose();
  }

  Future<void> _focusTester() async {
    final field = _testField.currentContext;
    if (field == null) return;
    await Scrollable.ensureVisible(
      field,
      alignment: .3,
      duration: const Duration(milliseconds: 220),
      curve: SkyThemeData.easeOut,
    );
    if (mounted) _testFocus.traversalDescendants.firstOrNull?.requestFocus();
  }

  void _test() => setState(() => _testedHost = _normalizeHost(_testHost.text));

  Future<void> _openDraft() async {
    final scope = _scope;
    final snapshot = widget.snapshot;
    final profileId = scope == 'profile' ? snapshot.activeProfileId : null;
    final targets = scope == 'profile' && snapshot.profileRuleTargets.isNotEmpty
        ? snapshot.profileRuleTargets
        : _builtInTargets;
    await showSkyModal<void>(
      context: context,
      title: '新增分流规则',
      subtitle: '保存至${_scopes[scope]}',
      bodyBuilder: (_, close) => _RuleDraft(
        targets: targets,
        onSave: (type, payload, target) {
          if (!mounted ||
              (profileId != null &&
                  profileId != widget.snapshot.activeProfileId)) {
            return Future.value('活动配置已切换，请重新打开窗口。');
          }
          return _dispatch('ruleAdd', {
            'scope': scope,
            'profileId': profileId,
            'type': type,
            'payload': payload,
            'target': target,
          });
        },
        close: close,
      ),
    );
  }

  Future<String?> _dispatch(String action, Map<String, Object?> args) async {
    try {
      final result = await widget.onDispatch(action, args);
      if (result case {'error': final String message} when message.isNotEmpty) {
        return message;
      }
      if (result == false || (result is Map && result.containsKey('error'))) {
        return '操作失败，请重试。';
      }
      return null;
    } catch (_) {
      return '操作失败，请重试。';
    }
  }

  Future<String?> _changeRule(
    SkyRuleItem rule,
    String action,
    String? profileId, {
    int? direction,
  }) async {
    if (!mounted) return '活动配置已切换，请重新打开窗口。';
    final key = (rule.scope, rule.id);
    if (!_pendingRules.add(key)) return '规则正在更新。';
    setState(() {});
    try {
      return await _dispatch(action, {
        'scope': rule.scope,
        'profileId': profileId,
        'id': rule.id,
        'direction': ?direction,
      });
    } finally {
      _pendingRules.remove(key);
      if (mounted) setState(() {});
    }
  }

  Future<void> _showDetails(SkyRuleItem rule, List<_RuleAction> actions) async {
    final profileId = widget.snapshot.activeProfileId;
    var busy = false;
    String? error;
    await showSkyModal<void>(
      context: context,
      title: rule.type,
      subtitle: _scopes[rule.scope] ?? rule.scope,
      bodyBuilder: (context, _) {
        final theme = SkyTheme.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text('匹配内容', style: theme.textStyle(size: 12, color: theme.ink2)),
            DefaultSelectionStyle(
              selectionColor: theme.tintStrong,
              child: SelectableRegion(
                selectionControls: emptyTextSelectionControls,
                child: Text(_payload(rule), style: theme.textStyle()),
              ),
            ),
            _resultLine(
              theme,
              '目标策略',
              rule.target,
              color: _targetColor(theme, rule.target),
            ),
            _resultLine(
              theme,
              '状态',
              rule.locked
                  ? '只读锁定'
                  : rule.enabled
                  ? '已启用'
                  : '已禁用',
            ),
            if (rule.count case final count?)
              _resultLine(theme, '规则集条数', '$count 条'),
          ],
        );
      },
      footerBuilder: (_, close) => StatefulBuilder(
        builder: (context, refresh) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: 8,
            children: [
              if (error case final message?) _RoutingError(message),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final action in actions)
                    SkyButton(
                      variant: action == _delete
                          ? SkyButtonVariant.danger
                          : SkyButtonVariant.subtle,
                      onPressed: busy
                          ? null
                          : () async {
                              if (busy) return;
                              refresh(() {
                                busy = true;
                                error = null;
                              });
                              final failure = await _changeRule(
                                rule,
                                action.name,
                                profileId,
                                direction: action.direction,
                              );
                              if (!context.mounted) return;
                              if (failure == null) {
                                close();
                              } else {
                                refresh(() {
                                  busy = false;
                                  error = failure;
                                });
                              }
                            },
                      child: Text(action.label),
                    ),
                  SkyButton(onPressed: close, child: const Text('关闭')),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        _workspace(),
        LayoutBuilder(
          builder: (_, constraints) {
            final rules = _ruleTable(theme);
            final tester = _tester(theme);
            if (widget.embedded || constraints.maxWidth < 900) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [rules, tester],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Expanded(child: rules),
                SizedBox(
                  width: math.min(304, constraints.maxWidth * .28),
                  child: tester,
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _workspace() {
    final snapshot = widget.snapshot;
    return SkyCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          SkySegmentedControl<String>(
            value: _scope,
            options: _scopes,
            onChanged: (scope) => setState(() => _scope = scope),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SkyButton(
                icon: const SkyIcon(SkyIcons.filter),
                onPressed: _focusTester,
                child: const Text('规则测试'),
              ),
              if (_scope != 'sets')
                SkyButton(
                  variant: SkyButtonVariant.primary,
                  icon: const SkyIcon(SkyIcons.plus),
                  onPressed:
                      snapshot.actions.contains('ruleAdd') &&
                          (_scope != 'profile' ||
                              snapshot.activeProfileId != null)
                      ? _openDraft
                      : null,
                  child: const Text('新增规则'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _ruleTable(SkyThemeData theme) {
    final snapshot = widget.snapshot;
    final ordered = snapshot.rules
        .where(
          (rule) =>
              rule.scope == _scope &&
              (_scope != 'profile' || _isActiveProfileRule(rule, snapshot)),
        )
        .toList();
    final movable = ordered.where((rule) => !rule.locked);
    final first = movable.firstOrNull;
    final last = movable.lastOrNull;
    final query = _search.text.trim().toLowerCase();
    final rows = [
      for (final (index, rule) in ordered.indexed)
        if (query.isEmpty ||
            '${rule.type} ${rule.payload} ${rule.target}'
                .toLowerCase()
                .contains(query))
          (index + 1, rule),
    ];
    final headerStyle = theme.textStyle(
      size: 12,
      weight: 600,
      color: theme.ink2,
    );
    final rowHeight = theme.routingCellHeight ?? 42;
    return SkyCard(
      padding: EdgeInsets.zero,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final columns = _RoutingColumns(bounds.maxWidth);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: theme.cardPadding.copyWith(top: 12, bottom: 12),
                child: Row(
                  spacing: 10,
                  children: [
                    Expanded(
                      child: SkyTextField(
                        key: const ValueKey('sky-routing-search'),
                        controller: _search,
                        placeholder: '搜索规则类型、域名或策略',
                        label: '搜索规则',
                        clearLabel: '清除搜索',
                        prefix: const SkyIcon(SkyIcons.search, size: 16),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    Text(
                      '共 ${rows.length} 条',
                      style: theme.textStyle(
                        size: 13,
                        color: theme.ink2,
                        tabularFigures: true,
                      ),
                    ),
                  ],
                ),
              ),
              ColoredBox(color: theme.line, child: const SizedBox(height: 1)),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: DefaultTextStyle(
                  style: headerStyle,
                  child: columns.build(
                    enabled: const Text('启用'),
                    order: const Text('顺序'),
                    type: const Text('类型'),
                    payload: const Text('匹配内容'),
                    target: const Text('策略'),
                    scope: const Text('作用域'),
                    actions: const Text('操作'),
                  ),
                ),
              ),
              if (rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    '没有匹配的规则',
                    textAlign: TextAlign.center,
                    style: theme.textStyle(size: 13, color: theme.ink3),
                  ),
                )
              else
                SizedBox(
                  height: math.min(rows.length, 12) * rowHeight,
                  child: CustomScrollView(
                    key: ValueKey((_scope, query)),
                    semanticChildCount: rows.length,
                    slivers: [
                      SliverFixedExtentList.builder(
                        itemCount: rows.length,
                        itemExtent: rowHeight,
                        itemBuilder: (_, index) {
                          final (position, rule) = rows[index];
                          return _ruleRow(
                            theme,
                            columns,
                            rule,
                            position,
                            hasPrevious: rule != first,
                            hasNext: rule != last,
                          );
                        },
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _ruleRow(
    SkyThemeData theme,
    _RoutingColumns columns,
    SkyRuleItem rule,
    int position, {
    required bool hasPrevious,
    required bool hasNext,
  }) {
    final snapshot = widget.snapshot;
    final pending = _pendingRules.contains((rule.scope, rule.id));
    final canMove =
        !pending && !rule.locked && snapshot.actions.contains('ruleMove');
    final canDelete =
        !pending &&
        !rule.locked &&
        rule.scope != 'sets' &&
        snapshot.actions.contains('ruleDelete');
    final actions = <_RuleAction, bool>{
      _moveUp: canMove && hasPrevious,
      _moveDown: canMove && hasNext,
      if (rule.scope != 'sets') _delete: canDelete,
    };
    void details() => unawaited(
      _showDetails(rule, [
        for (final action in actions.entries)
          if (action.value) action.key,
      ]),
    );

    return DecoratedBox(
      key: ValueKey('sky-rule-${rule.scope}-${rule.id}'),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.line)),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: theme.routingCellVerticalInset),
        child: columns.build(
          enabled: Align(
            alignment: Alignment.centerLeft,
            child: SkySwitch(
              label: '启用规则 ${_payload(rule)}',
              value: rule.enabled,
              onChanged:
                  !pending &&
                      rule.canToggle &&
                      snapshot.actions.contains('ruleToggle')
                  ? (_) => _changeRule(
                      rule,
                      'ruleToggle',
                      snapshot.activeProfileId,
                    ).ignore()
                  : null,
            ),
          ),
          order: Text(
            '$position',
            style: theme.textStyle(
              size: 13,
              color: theme.ink2,
              tabularFigures: true,
            ),
          ),
          type: Align(
            alignment: Alignment.centerLeft,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: theme.goodBg,
                shape: const RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.all(
                    Radius.circular(SkyThemeData.radiusSm),
                  ),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  rule.type,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme
                      .textStyle(size: 11, weight: 600, color: theme.good)
                      .copyWith(fontFamily: 'monospace'),
                ),
              ),
            ),
          ),
          payload: SkyButton(
            variant: SkyButtonVariant.ghost,
            padding: EdgeInsets.zero,
            onPressed: details,
            child: Flexible(
              fit: FlexFit.tight,
              child: Text(
                rule.scope == 'sets' && rule.count != null
                    ? '${_payload(rule)} · ${rule.count} 条'
                    : _payload(rule),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textStyle(
                  size: 13,
                  color: rule.payload.isEmpty ? theme.ink3 : theme.ink,
                ),
              ),
            ),
          ),
          target: Text(
            rule.target,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textStyle(
              size: 13,
              weight: 600,
              color: _targetColor(theme, rule.target),
            ),
          ),
          scope: SkyChip(label: _scopes[rule.scope] ?? rule.scope),
          actions: columns.showActions
              ? Row(
                  spacing: 3,
                  children: [
                    for (final entry in actions.entries)
                      SizedBox.square(
                        dimension: 28,
                        child: SkyIconButton(
                          key: ValueKey(
                            'sky-rule-${entry.key.label}-${rule.id}',
                          ),
                          icon: SkyIcon(entry.key.icon, size: 15),
                          label: '${entry.key.label} ${_payload(rule)}',
                          onPressed: entry.value
                              ? () => _changeRule(
                                  rule,
                                  entry.key.name,
                                  snapshot.activeProfileId,
                                  direction: entry.key.direction,
                                ).ignore()
                              : null,
                        ),
                      ),
                  ],
                )
              : SkyButton(
                  variant: SkyButtonVariant.ghost,
                  padding: const EdgeInsets.symmetric(
                    vertical: 3,
                    horizontal: 5,
                  ),
                  onPressed: details,
                  child: const Text('更多'),
                ),
        ),
      ),
    );
  }

  Widget _tester(SkyThemeData theme) {
    final result = _testedHost.isEmpty
        ? null
        : _match(widget.snapshot, _testedHost);
    return SkyCard(
      padding: theme.cardPadding.copyWith(top: 12, bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            spacing: 8,
            children: [
              SkyIcon(SkyIcons.filter, size: 16, color: theme.accentInk),
              Expanded(
                child: Text(
                  '规则命中测试器',
                  style: theme.textStyle(size: 13, weight: 600),
                ),
              ),
            ],
          ),
          FocusScope(
            node: _testFocus,
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter): _test,
                const SingleActivator(LogicalKeyboardKey.numpadEnter): _test,
              },
              child: SkyTextField(
                key: _testField,
                controller: _testHost,
                label: '测试目的域名或 IP',
                placeholder: '输入域名或 IP',
                prefix: const SkyIcon(SkyIcons.link, size: 16),
              ),
            ),
          ),
          SkyButton(
            variant: SkyButtonVariant.primary,
            icon: const SkyIcon(SkyIcons.play, size: 15),
            onPressed: _test,
            child: const Text('测试匹配'),
          ),
          if (result != null)
            DecoratedBox(
              decoration: ShapeDecoration(
                color: theme.panel,
                shape: RoundedSuperellipseBorder(
                  borderRadius: const BorderRadius.all(
                    Radius.circular(SkyThemeData.radiusSm),
                  ),
                  side: BorderSide(color: theme.line),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Column(
                  spacing: 8,
                  children: [
                    _resultLine(theme, '命中规则', result.rule),
                    _resultLine(
                      theme,
                      '目标策略',
                      result.target,
                      color: _targetColor(theme, result.target),
                    ),
                    _resultLine(theme, '最终出口', result.exit),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RoutingColumns {
  const _RoutingColumns(this.width);

  final double width;

  bool get showScope => width > 790;
  bool get showActions => width > 640;
  bool get showSecondary => width > 540;

  Widget build({
    required Widget enabled,
    required Widget order,
    required Widget type,
    required Widget payload,
    required Widget target,
    required Widget scope,
    required Widget actions,
  }) => Row(
    children: [
      _cell(56, enabled),
      if (showSecondary) _cell(48, order),
      _cell(
        showScope
            ? 142
            : width < 340
            ? 98
            : 112,
        type,
      ),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7),
          child: payload,
        ),
      ),
      if (showSecondary) _cell(100, target),
      if (showScope) _cell(88, scope),
      _cell(showActions ? 108 : 62, actions),
    ],
  );
}

Widget _cell(double width, Widget child) => SizedBox(
  width: width,
  child: Padding(
    padding: const EdgeInsets.symmetric(horizontal: 7),
    child: child,
  ),
);

Widget _resultLine(
  SkyThemeData theme,
  String label,
  String value, {
  Color? color,
}) => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  spacing: 10,
  children: [
    Text(label, style: theme.textStyle(size: 13, color: theme.ink2)),
    Expanded(
      child: Text(
        value.isEmpty ? '—' : value,
        textAlign: TextAlign.end,
        style: theme.textStyle(size: 13, weight: 650, color: color),
      ),
    ),
  ],
);

class _RuleDraft extends StatefulWidget {
  const _RuleDraft({
    required this.targets,
    required this.onSave,
    required this.close,
  });

  final List<String> targets;
  final Future<String?> Function(String type, String payload, String target)
  onSave;
  final VoidCallback close;

  @override
  State<_RuleDraft> createState() => _RuleDraftState();
}

class _RuleDraftState extends State<_RuleDraft> {
  final _payload = TextEditingController();
  String _type = _ruleTypes.keys.first;
  late String _target = widget.targets.first;
  late Map<String, String> _targetOptions;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _targetOptions = {for (final target in widget.targets) target: target};
  }

  @override
  void didUpdateWidget(covariant _RuleDraft oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.targets, widget.targets)) {
      _targetOptions = {for (final target in widget.targets) target: target};
      if (!_targetOptions.containsKey(_target)) {
        _target = widget.targets.first;
      }
    }
  }

  @override
  void dispose() {
    _payload.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final payload = _payload.text.trim();
    if (payload.isEmpty) {
      setState(() => _error = '请输入匹配内容。');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.onSave(_type, payload, _target);
    if (!mounted) return;
    if (error == null) {
      widget.close();
    } else {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    Widget field(String label, Widget input) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 5,
      children: [
        Text(label, style: theme.textStyle(size: 13, color: theme.ink2)),
        input,
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        IgnorePointer(
          ignoring: _busy,
          child: ExcludeFocus(
            excluding: _busy,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                field(
                  '规则类型',
                  SkySelect<String>(
                    key: const ValueKey('sky-rule-type'),
                    value: _type,
                    options: _ruleTypes,
                    label: '规则类型',
                    onChanged: (type) => setState(() => _type = type),
                  ),
                ),
                field(
                  '匹配内容',
                  SkyTextField(
                    key: const ValueKey('sky-rule-payload'),
                    controller: _payload,
                    label: '匹配内容',
                    placeholder: 'example.com',
                  ),
                ),
                field(
                  '目标策略',
                  SkySelect<String>(
                    key: const ValueKey('sky-rule-target'),
                    value: _target,
                    options: _targetOptions,
                    label: '目标策略',
                    onChanged: (target) => setState(() => _target = target),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_error case final error?) _RoutingError(error),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            SkyButton(
              onPressed: _busy ? null : widget.close,
              child: const Text('取消'),
            ),
            SkyButton(
              variant: SkyButtonVariant.primary,
              onPressed: _busy ? null : _submit,
              child: const Text('添加规则'),
            ),
          ],
        ),
      ],
    );
  }
}

class _RoutingError extends StatelessWidget {
  const _RoutingError(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = SkyTheme.of(context);
    return Semantics(
      liveRegion: true,
      child: Text(text, style: theme.textStyle(size: 12, color: theme.bad)),
    );
  }
}

String _payload(SkyRuleItem rule) => rule.payload.isEmpty ? '*' : rule.payload;

bool _isActiveProfileRule(SkyRuleItem rule, SkySnapshotData snapshot) =>
    snapshot.activeProfileId != null &&
    rule.profileId == snapshot.activeProfileId;

bool _isWireGuard(String target) => const {
  '__HOME_ROUTER_WG__',
  'WG',
  'WIREGUARD',
}.contains(target.toUpperCase());

Color _targetColor(SkyThemeData theme, String target) =>
    switch (target.toUpperCase()) {
      'DIRECT' => theme.good,
      'REJECT' || 'REJECT-DROP' => theme.bad,
      _ => _isWireGuard(target) ? theme.accentInk : theme.ink,
    };

String _normalizeHost(String host) =>
    host.trim().toLowerCase().replaceFirst(RegExp(r'\.$'), '');

({String rule, String target, String exit}) _match(
  SkySnapshotData snapshot,
  String host,
) {
  final active = snapshot.rules.where((rule) => rule.enabled);
  final ordered = [
    ...active.where(
      (rule) => rule.scope == 'profile' && _isActiveProfileRule(rule, snapshot),
    ),
    ...active.where((rule) => rule.scope == 'global'),
  ];
  final address = InternetAddress.tryParse(host);
  final hit =
      ordered.where((rule) => _matches(rule, host, address)).firstOrNull ??
      ordered.where((rule) => rule.type.toUpperCase() == 'MATCH').firstOrNull;
  final target = hit != null && hit.target.isNotEmpty
      ? hit.target
      : snapshot.groups.firstOrNull?.name ?? 'DIRECT';
  return (
    rule: hit == null
        ? '默认主策略组'
        : [hit.type, if (hit.payload.isNotEmpty) hit.payload].join(','),
    target: target,
    exit: _resolveExit(snapshot.groups, target),
  );
}

bool _matches(SkyRuleItem rule, String host, InternetAddress? address) {
  final value = _normalizeHost(rule.payload);
  if (value.isEmpty) return false;
  return switch (rule.type.toUpperCase()) {
    'DOMAIN' => host == value,
    'DOMAIN-SUFFIX' => host == value || host.endsWith('.$value'),
    'DOMAIN-KEYWORD' => host.contains(value),
    'IP-CIDR' || 'IP-CIDR6' => _matchesPrefix(address, value),
    'GEOIP' => value == 'lan' && _isLan(address),
    _ => false,
  };
}

bool _matchesPrefix(InternetAddress? address, String cidr) {
  if (address == null) return false;
  final fields = cidr.split('/');
  if (fields.length != 2) return false;
  final network = InternetAddress.tryParse(fields.first);
  final bits = int.tryParse(fields.last);
  if (network == null ||
      network.type != address.type ||
      bits == null ||
      bits < 0 ||
      bits > address.rawAddress.length * 8) {
    return false;
  }
  final base = network.rawAddress;
  final input = address.rawAddress;
  final bytes = bits ~/ 8;
  for (var i = 0; i < bytes; i++) {
    if (base[i] != input[i]) return false;
  }
  final remaining = bits % 8;
  return remaining == 0 ||
      base[bytes] >> (8 - remaining) == input[bytes] >> (8 - remaining);
}

bool _isLan(InternetAddress? address) {
  if (address == null) return false;
  if (address.isLoopback || address.isLinkLocal) return true;
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv6) {
    return (bytes[0] & 0xfe) == 0xfc;
  }
  return bytes[0] == 10 ||
      (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
      (bytes[0] == 192 && bytes[1] == 168);
}

String _resolveExit(List<SkyProxyGroup> groups, String target) {
  final selections = {for (final group in groups) group.name: group.now};
  final visited = <String>{};
  var name = target;
  while (visited.add(name)) {
    switch (name.toUpperCase()) {
      case 'DIRECT':
        return '直连';
      case 'REJECT' || 'REJECT-DROP':
        return '拦截';
    }
    if (_isWireGuard(name)) return 'WireGuard 隧道';
    final next = selections[name];
    if (next == null || next.isEmpty) return name;
    name = next;
  }
  return '暂无出站';
}
