import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';

List<Group> computeSort({
  required List<Group> groups,
  required ProxiesSortType sortType,
  required DelayMap delayMap,
  required Map<String, String> selectedMap,
  required String defaultTestUrl,
}) {
  List<Proxy> sortOfDelay({
    required List<Group> groups,
    required List<Proxy> proxies,
    required DelayMap delayMap,
    required Map<String, String> selectedMap,
    required String testUrl,
    required String groupName,
  }) {
    final delayStates = {
      for (final proxy in proxies)
        proxy.name: computeProxyDelayState(
          proxyName: proxy.name,
          testUrl: testUrl,
          groupName: groupName,
          groups: groups,
          selectedMap: selectedMap,
          delayMap: delayMap,
        ),
    };
    return List.of(proxies)
      ..sort((a, b) => delayStates[a.name]!.compareTo(delayStates[b.name]!));
  }

  List<Proxy> sortOfName(List<Proxy> proxies) {
    return List.of(proxies)..sort((a, b) => a.name.compareTo(b.name));
  }

  return groups.map((group) {
    final proxies = group.all;
    final newProxies = switch (sortType) {
      ProxiesSortType.none => proxies,
      ProxiesSortType.delay => sortOfDelay(
        groups: groups,
        proxies: proxies,
        delayMap: delayMap,
        selectedMap: selectedMap,
        testUrl: group.testUrl.takeFirstValid([defaultTestUrl]),
        groupName: group.name,
      ),
      ProxiesSortType.name => sortOfName(proxies),
    };
    return group.copyWith(all: newProxies);
  }).toList();
}

/// Built-in adapters whose delay probe always fails, so a timeout says nothing.
const _unprobeableProxyTypes = {
  'Reject',
  'RejectDrop',
  'Pass',
  'PassRule',
  'Rematch',
  'Compatible',
  'Dns',
};

List<Group> computeHideTimeout({
  required List<Group> groups,
  required List<Group> allGroups,
  required DelayMap delayMap,
  required Map<String, String> selectedMap,
  required String defaultTestUrl,
}) {
  final realStates = <(String, String), SelectedProxyState>{};
  return groups.map((group) {
    final groupTestUrl = group.testUrl.takeFirstValid([defaultTestUrl]);
    final groupWithNow = allGroups.getGroup(group.name) ?? group;
    final selectedName = groupWithNow.getCurrentSelectedName(
      selectedMap[group.name] ?? '',
    );
    final visible = group.all.where((proxy) {
      // A group's delay is its pick's, and hiding it would take away the only
      // way to choose the group where the mode does not show it on its own.
      if (proxy.name == selectedName ||
          GroupType.values.any((type) => type.name == proxy.type)) {
        return true;
      }
      final state = realStates.putIfAbsent(
        (group.name, proxy.name),
        () => computeRealSelectedProxyState(
          proxy.name,
          groupName: group.name,
          groups: allGroups,
          selectedMap: selectedMap,
        ),
      );
      final directGroup = selectedProxyGroup(
        proxy.name,
        group.name,
        allGroups,
        selectedMap,
      );
      final member = allGroups
          .getGroup(directGroup)
          ?.all
          .where((item) => item.name == state.proxyName)
          .firstOrNull;
      if (_unprobeableProxyTypes.contains(member?.type)) return true;
      final testUrl = state.testUrl.takeFirstValid([groupTestUrl]);
      final delay =
          delayMap[testUrl]?[delayProxyKey(state.proxyName, directGroup)];
      return delay == null || delay > 0;
    }).toList();
    return group.copyWith(all: visible.isEmpty ? group.all : visible);
  }).toList();
}

SelectedProxyState getRealSelectedProxyState(
  SelectedProxyState state, {
  required List<Group> groups,
  required Map<String, String> selectedMap,
  String groupName = '',
}) {
  if (state.proxyName.isEmpty) return state;
  final parent = groups.getGroup(groupName);
  final member = parent?.all
      .where((item) => item.name == state.proxyName)
      .firstOrNull;
  final isMemberNode =
      member != null &&
      !GroupType.values.any((type) => type.name == member.type);
  final group = isMemberNode ? null : groups.getGroup(state.proxyName);
  final newState = state.copyWith(group: true);
  if (group == null) return newState;
  final currentSelectedName = group.getCurrentSelectedName(
    selectedMap[newState.proxyName] ?? '',
  );
  if (currentSelectedName.isEmpty) {
    return newState;
  }
  return getRealSelectedProxyState(
    newState.copyWith(proxyName: currentSelectedName, testUrl: group.testUrl),
    groups: groups,
    selectedMap: selectedMap,
    groupName: group.name,
  );
}

SelectedProxyState computeRealSelectedProxyState(
  String proxyName, {
  String groupName = '',
  required List<Group> groups,
  required Map<String, String> selectedMap,
}) {
  return getRealSelectedProxyState(
    SelectedProxyState(proxyName: proxyName),
    groupName: groupName,
    groups: groups,
    selectedMap: selectedMap,
  );
}

String selectedProxyGroup(
  String proxyName,
  String groupName,
  List<Group> groups,
  Map<String, String> selectedMap,
) {
  var current = proxyName;
  var parent = groupName;
  final visited = <String>{};
  while (visited.add(current)) {
    final member = groups
        .getGroup(parent)
        ?.all
        .where((item) => item.name == current)
        .firstOrNull;
    if (member != null &&
        !GroupType.values.any((type) => type.name == member.type)) {
      break;
    }
    final group = groups.getGroup(current);
    if (group == null) break;
    final next = group.getCurrentSelectedName(selectedMap[current] ?? '');
    if (next.isEmpty) break;
    parent = current;
    current = next;
  }
  return parent;
}

String delayProxyKey(String name, String groupName) =>
    groupName.isEmpty ? name : '$groupName\u0000$name';

String delayTestKey(String testUrl, String proxyName, [String groupName = '']) {
  return '$testUrl\u0000${delayProxyKey(proxyName, groupName)}';
}

DelayState computeProxyDelayState({
  required String proxyName,
  required String testUrl,
  String groupName = '',
  required List<Group> groups,
  required Map<String, String> selectedMap,
  required DelayMap delayMap,
}) {
  final state = computeRealSelectedProxyState(
    proxyName,
    groupName: groupName,
    groups: groups,
    selectedMap: selectedMap,
  );
  final currentDelayMap =
      delayMap[state.testUrl.takeFirstValid([testUrl])] ?? {};
  final directGroup = selectedProxyGroup(
    proxyName,
    groupName,
    groups,
    selectedMap,
  );
  final delay = currentDelayMap[delayProxyKey(state.proxyName, directGroup)];
  return DelayState(delay: delay ?? 0, group: state.group);
}
