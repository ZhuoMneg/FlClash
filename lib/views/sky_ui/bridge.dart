import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/network_tunnel.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/about.dart';
import 'package:fl_clash/views/backup_and_restore.dart';
import 'package:fl_clash/views/connection/connection_poller.dart';
import 'package:flutter/foundation.dart' show compute, visibleForTesting;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yaml/yaml.dart' show loadYaml;

Future<bool?> _readRunningIpv6(String path) async {
  final config = loadYaml(await File(path).readAsString());
  return config is Map ? config['ipv6'] as bool? ?? true : null;
}

@visibleForTesting
class SkyInterfaceCache {
  SkyInterfaceCache(this.load);
  final Future<List<String>> Function() load;
  List<String>? value;
  int _generation = 0;

  Future<List<String>?> refresh({required bool Function() mounted}) async {
    final generation = ++_generation;
    final result = await load();
    if (!mounted() || generation != _generation) return null;
    return value = result;
  }
}

class SkyUiBridge {
  SkyUiBridge(this.ref, this.context);

  final WidgetRef ref;
  final BuildContext context;
  final _connections = ConnectionPoller();
  final _interfaces = SkyInterfaceCache(() async => [
    for (final item in await NetworkInterface.list())
      if (item.includesIPv4) item.name,
  ]);
  Map<String, Object?> _tunnelStatus = const {};
  NetworkTunnelSettings? _polledTunnel;
  Object? _polledTunnelCore;
  int _tunnelPoll = 0;
  num? _memoryMb;
  final _favorites = <(int, String), Set<String>>{};
  int _ruleRequest = 0;
  (int, DateTime?)? _ruleFile;
  List<Map<String, Object?>> _importedRules = const [];
  int? _startedAt;
  int? _lastRuntime;
  (int?, DateTime, int)? _ipv6File;
  bool? _runningIpv6;

  static final _logUrl = RegExp(r'https?://[^\s"<>]+', caseSensitive: false);
  static final _ruleSeparators = RegExp(r'[,\r\n]');
  static const _tunnelOutbound = '__HOME_ROUTER_WG__';
  static const _builtInTargets = {'DIRECT', 'REJECT'};
  static const _ruleDraftTypes = {
    RuleAction.DOMAIN,
    RuleAction.DOMAIN_SUFFIX,
    RuleAction.DOMAIN_KEYWORD,
    RuleAction.IP_CIDR,
    RuleAction.GEOIP,
  };

  bool _usesTunnel(int? profileId, NetworkTunnelSettings tunnel) =>
      !ref.read(safeModeProvider) &&
      system.isWindows &&
      tunnel.extension &&
      tunnel.appliesTo(profileId);

  Set<String> _profileRuleTargets(int? profileId) {
    if (profileId == null ||
        ref.read(coreStatusProvider) != CoreStatus.connected ||
        ref.read(runTimeProvider) == null) {
      return _builtInTargets;
    }
    final tunnel = ref.read(networkSettingProvider).networkTunnel;
    return {
      for (final group in ref.read(groupsProvider))
        if (group.name != _tunnelOutbound &&
            group.name.isNotEmpty &&
            !group.name.contains(_ruleSeparators))
          group.name,
      if (_usesTunnel(profileId, tunnel) && tunnel.enabled) _tunnelOutbound,
      ..._builtInTargets,
    };
  }

  Group? _visibleGroup(List<Group> groups, String? selected) {
    return groups.where((group) => group.name == selected).firstOrNull ??
        groups.firstOrNull;
  }

  static const _actions = [
    'refresh',
    'power',
    'mode',
    'takeover',
    'refreshExit',
    'selectNode',
    'selectGroup',
    'favoriteNode',
    'testGroup',
    'testNode',
    'profileSelect',
    'profileUpdate',
    'profileUpdateAll',
    'profileDelete',
    'profilePreview',
    'profileImportFile',
    'profileImportUrl',
    'ruleAdd',
    'ruleToggle',
    'ruleDelete',
    'ruleMove',
    'closeConn',
    'closeAll',
    'tunnelStatus',
    'tunnelRefresh',
    'tunnelImport',
    'tunnelToggle',
    'tunnelDependency',
    'tunnelBind',
    'tunnelNic',
    'settings',
    'flushDns',
    'runGc',
    'updateGeo',
    'openBackup',
    'openAbout',
    'checkUpdate',
  ];

  Map<String, Object?> snapshot({
    String? page,
    bool includeSettingsLogs = false,
    String? activityTab,
    bool includeActivityLogs = false,
  }) {
    final activity = page == null || page == 'activity';
    final profiles = page == null || page == 'profiles';
    final coreStatus = ref.read(coreStatusProvider);
    final runTime = ref.read(runTimeProvider);
    if (runTime == null) {
      _startedAt = null;
    } else if (_lastRuntime == null || runTime < _lastRuntime!) {
      _startedAt = DateTime.now().millisecondsSinceEpoch - runTime;
    }
    _lastRuntime = runTime;
    final patch = ref.read(patchClashConfigProvider);
    final network = ref.read(networkSettingProvider);
    final app = ref.read(appSettingProvider);
    final traffic = ref.read(trafficsProvider).list.lastOrNull;
    final total = ref.read(totalTrafficProvider);
    final profileId = ref.read(currentProfileIdProvider);
    final tunnel = network.networkTunnel;
    final ipv6ForcedByTunnel =
        _usesTunnel(profileId, tunnel) && tunnel.ipv6.isNotEmpty;
    final runningIpv6 =
        coreStatus == CoreStatus.connected &&
            runTime != null &&
            _ipv6File?.$1 == profileId
        ? _runningIpv6
        : null;
    final ipv6 = patch.generalOverrideKeys.contains(GeneralOverrideKey.ipv6)
        ? patch.ipv6
        : runningIpv6 ?? patch.ipv6;
    final needsGroups =
        profiles ||
        page == 'proxies' ||
        page == 'overview' && patch.mode == Mode.global;
    final groups = needsGroups ? ref.read(groupsProvider) : <Group>[];
    final currentGroups = needsGroups
        ? ref.read(currentGroupsStateProvider).value
        : <Group>[];
    final groupName = ref.read(currentProfileProvider)?.currentGroupName;
    final activeGroup = _visibleGroup(currentGroups, groupName);
    final selected = ref.read(selectedMapProvider);
    Map<String, Object?> groupRow(Group group) => {
      'name': group.name,
      'type': group.type.name,
      'now': groups.getGroup(group.name)?.getCurrentSelectedName(selected[group.name] ?? ''),
      'all': [
        for (final node in group.all)
          {
            'name': node.name,
            'proto': node.type,
            'isGroup': GroupType.values.any((type) => type.name == node.type),
            'delay': ref.read(
              delayProvider(
                proxyName: node.name,
                testUrl: group.testUrl,
                groupName: group.name,
              ),
            ),
            'testing':
                ref.read(
                  delayTestPhaseProvider(
                    proxyName: node.name,
                    testUrl: group.testUrl,
                    groupName: group.name,
                  ),
                ) !=
                null,
          },
      ],
    };
    final visibleNames = currentGroups.map((group) => group.name).toSet();
    final allActivity = activity && activityTab == null;
    final needLive = activity && (allActivity || activityTab == 'live');
    final needHistory = activity && (allActivity || activityTab == 'history');
    final connections = needLive || needHistory
        ? ref.read(requestsProvider)
        : null;
    final exit = ref.read(outboundIpProbeProvider).entryOf(skyRoutedOutbound);
    final dnsOverrides = ref.read(profileOverridesProvider(profileId));
    return {
      'actions': _actions,
      'version': globalState.packageInfo.version,
      'coreStatus': coreStatus.name,
      'safeMode': ref.read(safeModeProvider),
      'running': runTime != null,
      'startedAt': _startedAt,
      'mode': patch.mode.name,
      'sysProxy': network.systemProxy,
      'tun': patch.tun.enable,
      'mixedPort': patch.mixedPort,
      'dnsMode':
          !dnsOverrides.dnsOverrideKeys.contains(DnsOverrideKey.enhancedMode)
          ? 'inherit'
          : switch (dnsOverrides.dns.enhancedMode) {
              DnsMode.fakeIp => 'fake-ip',
              DnsMode.redirHost => 'redir-host',
              final mode => mode.name,
            },
      'ipv6': ipv6ForcedByTunnel || ipv6,
      'ipv6ForcedByTunnel': ipv6ForcedByTunnel,
      'hideIp': app.hideIp,
      'openLogs': app.openLogs,
      'up': traffic?.up ?? 0,
      'down': traffic?.down ?? 0,
      'totalUp': total.up,
      'totalDown': total.down,
      'memMb': coreStatus == CoreStatus.connected ? _memoryMb : null,
      'exitIp': runTime == null ? null : exit.value?.ip,
      'exitPhase': exit.phase.name,
      'exitNode': runTime == null ? null : exit.value?.exitNode,
      'groupName': activeGroup?.name,
      'favorites':
          _favorites[(profileId, activeGroup?.name)]?.toList() ??
          const <String>[],
      'groups': [
        for (final group in currentGroups) groupRow(group),
      ],
      'hiddenGroups': [
        for (final group in groups)
          if (!visibleNames.contains(group.name)) groupRow(group),
      ],
      'activeProfileId': profileId?.toString(),
      'profiles': [
        if (profiles || page == 'tunnel')
          for (final profile in ref.read(profilesProvider))
            _profileRow(profile),
      ],
      'rules': profiles ? _rules(profileId) : const [],
      'profileRuleTargets': profiles
          ? _profileRuleTargets(profileId).toList()
          : const [],
      'conns': [
        if (needLive)
          for (final item in connections!.active.reversed) _connectionRow(item),
      ],
      'history': [
        if (needHistory)
          for (final item in connections!.history.reversed)
            _connectionRow(item),
      ],
      'dnsList': [
        if (activity && (allActivity || activityTab == 'dns'))
          for (final item in ref.read(dnsQueriesProvider).list.reversed)
            {
              'time': item.time.showTime,
              'domain': item.domain,
              'qtype': item.type,
              'answer': item.summary,
              'server': _publicAddress(item.upstream),
              'ms': item.delay,
            },
      ],
      'logs': [
        if (activity && (allActivity || includeActivityLogs) ||
            page == 'settings' && includeSettingsLogs)
          for (final item in ref.read(logsProvider).list)
            {
              'time': item.dateTime,
              'lv': item.logLevel.name == 'warning'
                  ? 'warn'
                  : item.logLevel.name,
              'msg': publicLogMessage(item.payload),
            },
      ],
      'tunnel': _tunnelSnapshot(network.networkTunnel, profileId, coreStatus),
    };
  }

  Map<String, Object?> _profileRow(Profile profile) {
    final subscription = profile.subscriptionInfo;
    return {
      'id': profile.id.toString(),
      'name': profile.realLabel,
      'type': profile.type.name,
      'url': _publicAddress(profile.url),
      'ageEncrypted': profile.ageSecretKey.isNotEmpty,
      'used': (subscription?.upload ?? 0) + (subscription?.download ?? 0),
      'total': subscription?.total ?? 0,
      'expire': subscription?.expireDate
          ?.toLocal()
          .toIso8601String()
          .split('T')
          .first,
      'updated': profile.lastUpdateDate
          ?.toLocal()
          .toIso8601String()
          .split('T')
          .first,
      'updating': ref.read(updatingKeysProvider).contains(profile.updatingKey),
    };
  }

  List<Map<String, Object?>> _rules(int? profileId) {
    final global = ref.read(globalRulesProvider).value ?? [];
    final disabled = profileId == null
        ? const <int>[]
        : ref.read(profileDisabledRuleIdsProvider(profileId)).value ?? [];
    final profile = profileId == null
        ? const <Rule>[]
        : ref.read(profileRulesProvider(profileId)).value ?? [];
    final current = ref.read(currentProfileProvider);
    final isCustom = current?.type == ProfileType.custom;
    return [
      for (final rule in profile)
        _ruleRow(rule, 'profile', profileId, enabled: true),
      if (current != null &&
          !isCustom &&
          current.id == profileId &&
          (current.id, current.lastUpdateDate) == _ruleFile)
        ..._importedRules,
      for (final rule in global)
        _ruleRow(
          rule,
          'global',
          null,
          enabled: !isCustom && !disabled.contains(rule.id),
          canToggle: profileId != null && !isCustom,
        ),
      for (final provider in ref.read(providersProvider))
        if (provider.type.toLowerCase() == 'rule')
          {
            'id': provider.name,
            'scope': 'sets',
            'type': 'RULE-SET',
            'payload': provider.name,
            'target': '',
            'enabled': true,
            'locked': true,
            'count': provider.count,
          },
    ];
  }

  Map<String, Object?> _ruleRow(
    Rule rule,
    String scope,
    int? profileId, {
    required bool enabled,
    bool canToggle = false,
  }) => {
    'id': rule.id.toString(),
    'scope': scope,
    'profileId': profileId?.toString(),
    'type': rule.ruleAction.value,
    'payload': rule.ruleProvider ?? rule.content ?? '',
    'target': rule.ruleTarget ?? rule.subRule ?? '',
    'enabled': enabled,
    'canToggle': canToggle,
  };

  Map<String, Object?> _connectionRow(TrackerInfo item) {
    final metadata = item.metadata;
    final node = item.chains.firstOrNull ?? '';
    return {
      'id': item.id,
      'app': metadata.process,
      'host': item.title,
      'net': metadata.network.toUpperCase(),
      'rule': item.ruleText,
      'chain': item.chains.lastOrNull ?? '',
      'node': node,
      'kind': switch (node) {
        'DIRECT' => 'direct',
        'REJECT' || 'REJECT-DROP' => 'reject',
        '__HOME_ROUTER_WG__' => 'wg',
        _ => 'proxy',
      },
      'down': item.download,
      'up': item.upload,
      'downRate': item.downloadSpeed,
      'upRate': item.uploadSpeed,
      'age': item.isActive
          ? '${DateTime.now().difference(item.start).inSeconds}s'
          : item.endedAt!.showTime,
      'src': '${metadata.sourceIP}:${metadata.sourcePort}',
    };
  }

  Map<String, Object?> _tunnelSnapshot(
    NetworkTunnelSettings settings,
    int? profileId,
    CoreStatus coreStatus,
  ) {
    final status =
        coreStatus == CoreStatus.connected &&
            settings.appliesTo(profileId) &&
            settings == _polledTunnel &&
            identical(_polledTunnelCore, ref.read(coreHandlerProvider))
        ? _tunnelStatus
        : const <String, Object?>{};
    return {
      'config': settings.configured
          ? {
              'localIp': settings.ip,
              'primaryDirectory': {
                'address': '${settings.host}:${settings.port}',
              },
              'fallbackDirectories': [
                for (final directory in settings.fallbacks)
                  {'address': '${directory.host}:${directory.port}'},
              ],
            }
          : null,
      'enabled': settings.enabled,
      'routes': settings.extension,
      'profileId': settings.profileId?.toString(),
      'nic': settings.interfaceName,
      'interfaces': _interfaces.value ?? const <String>[],
      'status': status,
      'peer': status['home'],
      'lastReply': status['lastReply'],
    };
  }

  @visibleForTesting
  static String publicLogMessage(String message) =>
      message.replaceAllMapped(_logUrl, (match) => _publicAddress(match[0]!));

  static String _publicAddress(String value) {
    final url = Uri.tryParse(value);
    if (url == null || !url.hasAuthority || url.host.isEmpty) {
      return value.contains('://') ? '…' : value;
    }
    return Uri(
      scheme: url.scheme,
      host: url.host,
      port: url.hasPort ? url.port : null,
    ).toString();
  }

  Future<Object?> dispatch(String action, Map<String, dynamic> args) async {
    final setup = ref.read(setupActionProvider.notifier);
    final core = ref.read(coreHandlerProvider);
    final profiles = ref.read(profilesActionProvider.notifier);
    final proxies = ref.read(proxiesActionProvider.notifier);
    final coreAction = ref.read(coreActionProvider.notifier);
    switch (action) {
      case 'refresh':
        await _refresh(args['page'] as String);
      case 'power':
        return ref
            .read(commonActionProvider.notifier)
            .setRunning(args['enabled'] as bool);
      case 'mode':
        setup.changeMode(Mode.values.byName(args['mode'] as String));
      case 'takeover':
        _takeover(args['key'] as String, args['enabled'] as bool);
      case 'refreshExit':
        if (!ref.read(safeModeProvider) &&
            ref.read(isStartProvider) &&
            !ref.read(suspendProvider)) {
          ref.read(outboundIpProbeProvider.notifier).refresh([
            skyRoutedOutbound,
          ]);
        }
      case 'selectGroup':
        proxies.updateCurrentGroupName(_group(args).name);
        await _refreshFavorites();
      case 'favoriteNode':
        final group = _group(args);
        final node = _node(group, args);
        final id = _activeProfileId();
        await preferences.toggleProxyFavorite(id, group.name, node.name);
        _favorites[(id, group.name)] = await preferences.proxyFavorites(
          id,
          group.name,
        );
      case 'selectNode':
        final group = _group(args);
        final node = _node(group, args);
        if (group.type != GroupType.Selector) {
          throw StateError('This proxy group selects its node automatically.');
        }
        final name = node.name;
        await proxies.changeProxy(groupName: group.name, proxyName: name);
        if (context.mounted) {
          proxies.updateGroupsDebounce();
        }
      case 'testGroup':
        await proxies.delayTestPageGroup(_group(args).name, matchSearch: false);
      case 'testNode':
        final group = _group(args);
        await proxies.proxyDelayTest(
          _node(group, args),
          group.testUrl,
          group.name,
        );
      case 'profileSelect':
        ref.read(currentProfileIdProvider.notifier).value = _profile(args).id;
      case 'profileUpdate':
        final profile = _profile(args);
        if (profile.type != ProfileType.url) {
          throw StateError('Only subscriptions can be refreshed.');
        }
        await profiles.updateProfile(profile, showLoading: true);
      case 'profileUpdateAll':
        await profiles.updateProfiles();
      case 'profileDelete':
        await profiles.deleteProfile(_profile(args).id);
      case 'profilePreview':
        final profile = _profile(args);
        final yaml = await ref
            .read(setupActionProvider.notifier)
            .getProfileWithId(profile.id);
        return {
          'id': profile.id.toString(),
          'name': profile.realLabel,
          'yaml': yaml,
        };
      case 'profileImportFile':
        return profiles.addProfileFormFile();
      case 'profileImportUrl':
        final url = args['url'] as String;
        final parsed = Uri.tryParse(url);
        if (parsed == null ||
            !(parsed.scheme == 'https' || parsed.scheme == 'http') ||
            parsed.host.isEmpty) {
          throw const FormatException(
            'Enter an HTTP or HTTPS subscription URL.',
          );
        }
        return profiles.addProfileFromLink(url, label: args['name'] as String?);
      case 'ruleAdd' || 'ruleToggle' || 'ruleDelete' || 'ruleMove':
        await _changeRule(action, args);
      case 'closeConn':
        final id = args['id'] as String;
        if (ref.read(requestsProvider)[id]?.isActive != true) {
          throw StateError('The connection is already closed.');
        }
        await coreAction.closeConnection(id);
      case 'closeAll':
        await coreAction.closeConnections();
      case 'tunnelStatus':
        await _refreshTunnel();
      case 'tunnelInterfaces':
        await _refreshInterfaces();
      case 'tunnelRefresh':
        await _refreshInterfaces();
        if (!context.mounted) return null;
        if (!await core.refreshNetworkTunnel()) {
          throw StateError('The tunnel is not running.');
        }
        if (context.mounted) await _refreshTunnel();
      case 'tunnelImport':
        final settings = parseNetworkTunnelImport(
          args['json'] as String,
          _activeProfileId(),
        );
        _updateTunnel((_) => settings);
      case 'tunnelToggle':
        _updateTunnel(
          (value) => value.copyWith(enabled: args['enabled'] as bool),
        );
      case 'tunnelDependency':
        _updateTunnel(
          (value) => value.copyWith(extension: args['enabled'] as bool),
        );
      case 'tunnelBind':
        final id = args['id'] == null ? null : _profile(args).id;
        _updateTunnel((value) => value.copyWith(profileId: id));
      case 'tunnelNic':
        final name = args['name'] as String;
        final interfaces = await _refreshInterfaces();
        if (!context.mounted) return null;
        if (name.isNotEmpty && interfaces?.contains(name) != true) {
          throw StateError('Network interface unavailable.');
        }
        _updateTunnel((value) => value.copyWith(interfaceName: name));
      case 'settings':
        _settings(args['key'] as String, args['value']);
      case 'flushDns':
        await core.clearDnsCache();
      case 'runGc':
        await coreAction.forceGc();
      case 'updateGeo':
        final resources = ref.read(geoResourceActionProvider.notifier);
        await Future.wait([
          for (final resource in GeoResource.values)
            resources.updateGeoResource(resource),
        ]);
      case 'openBackup':
        await pushNestedPage<void>(
          context,
          const BackupAndRestore(localOnly: true),
        );
      case 'openAbout':
        await pushNestedPage<void>(context, const AboutView());
      case 'checkUpdate':
        await dialogs.openUrl(customWindowsBuilds);
      default:
        throw ArgumentError.value(action, 'action');
    }
    return null;
  }

  Future<void> _refresh(String page) async {
    if (page == 'activity') {
      await _connections.read(
        ref,
        reader: null,
        mounted: () => context.mounted,
      );
    } else if (page == 'proxies') {
      await _refreshFavorites();
    } else if (page == 'routing' &&
        ref.read(coreStatusProvider) == CoreStatus.connected) {
      await _refreshImportedRules();
    } else if (page == 'overview' || page == 'tunnel') {
      await _refreshTunnel();
    } else if (page == 'settings' &&
        ref.read(coreStatusProvider) == CoreStatus.connected) {
      await _refreshIpv6();
      if (!context.mounted) return;
      final memory = await ref.read(coreHandlerProvider).getMemoryStats();
      _memoryMb = memory.rss / (1024 * 1024);
    }
  }

  Future<List<String>?> _refreshInterfaces() =>
      _interfaces.refresh(mounted: () => context.mounted);

  Future<void> _refreshIpv6() async {
    if (ref.read(runTimeProvider) == null ||
        ref
            .read(patchClashConfigProvider)
            .generalOverrideKeys
            .contains(GeneralOverrideKey.ipv6)) {
      return;
    }
    final profileId = ref.read(currentProfileIdProvider);
    final path = await appPath.configFilePath;
    final stat = await File(path).stat();
    if (stat.type != FileSystemEntityType.file) return;
    final key = (profileId, stat.modified, stat.size);
    if (_ipv6File == key) return;
    final ipv6 = await compute(_readRunningIpv6, path);
    if (!context.mounted || ref.read(currentProfileIdProvider) != profileId) {
      return;
    }
    _ipv6File = key;
    _runningIpv6 = ipv6;
  }

  Future<void> _refreshFavorites() async {
    final profile = ref.read(currentProfileProvider);
    final groups = ref.read(currentGroupsStateProvider).value;
    final group = _visibleGroup(groups, profile?.currentGroupName);
    if (profile == null || group == null) return;
    final key = (profile.id, group.name);
    if (!_favorites.containsKey(key)) {
      final names = await preferences.proxyFavorites(profile.id, group.name);
      _favorites.putIfAbsent(key, () => names);
    }
  }

  Future<void> _refreshImportedRules() async {
    final profile = ref.read(currentProfileProvider);
    if (profile == null || profile.type == ProfileType.custom) return;
    final key = (profile.id, profile.lastUpdateDate);
    if (key == _ruleFile) return;
    final request = ++_ruleRequest;
    final config = await ref.read(coreHandlerProvider).readConfig(profile.id);
    if (!context.mounted || request != _ruleRequest) return;
    final current = ref.read(currentProfileProvider);
    if (current == null ||
        current.type == ProfileType.custom ||
        (current.id, current.lastUpdateDate) != key) {
      return;
    }
    final rules = config['rules'] as List? ?? const [];
    _importedRules = [
      for (final (index, line) in rules.whereType<String>().indexed)
        {
          ..._ruleRow(
            Rule.parse(line, id: index),
            'profile',
            profile.id,
            enabled: true,
          ),
          'id': 'imported-$index',
          'locked': true,
          'imported': true,
        },
    ];
    _ruleFile = key;
  }

  Future<void> _refreshTunnel() async {
    final poll = ++_tunnelPoll;
    final settings = ref.read(networkSettingProvider).networkTunnel;
    final profileId = ref.read(currentProfileIdProvider);
    if (ref.read(coreStatusProvider) != CoreStatus.connected ||
        !settings.appliesTo(profileId)) {
      _tunnelStatus = const {};
      return;
    }
    final core = ref.read(coreHandlerProvider);
    final status = await core.getNetworkTunnelStatus();
    if (!context.mounted ||
        poll != _tunnelPoll ||
        profileId != ref.read(currentProfileIdProvider) ||
        ref.read(coreStatusProvider) != CoreStatus.connected ||
        !identical(core, ref.read(coreHandlerProvider)) ||
        settings != ref.read(networkSettingProvider).networkTunnel) {
      return;
    }
    _polledTunnel = settings;
    _polledTunnelCore = core;
    _tunnelStatus = {
      for (final key in ['running', 'home', 'physical', 'received', 'sent'])
        if (status.containsKey(key)) key: status[key],
      if (status['directoryIndex'] case final int index)
        if (index >= 0 && index <= settings.fallbacks.length)
          'directoryIndex': index,
      if (status['errorCode'] == 'directoryLookupFailed' ||
          status['errorCode'] == 'interfaceBindFailed')
        'errorCode': status['errorCode'],
      for (final key in ['lastQuery', 'lastReply'])
        if (status[key] case final num timestamp) key: timestamp * 1000,
    };
  }

  void _takeover(String key, bool enabled) {
    switch (key) {
      case 'sysProxy':
        ref
            .read(networkSettingProvider.notifier)
            .update((value) => value.copyWith(systemProxy: enabled));
      case 'tun':
        ref
            .read(patchClashConfigProvider.notifier)
            .update((value) => value.copyWith.tun(enable: enabled));
      default:
        throw ArgumentError.value(key, 'key');
    }
  }

  void _settings(String key, Object? value) {
    final patch = ref.read(patchClashConfigProvider.notifier);
    switch (key) {
      case 'mixedPort':
        final port = value as int;
        if (port < 1 || port > 65535) {
          throw const FormatException('Enter a port between 1 and 65535.');
        }
        patch.update((state) => state.copyWith(mixedPort: port));
      case 'ipv6':
        final tunnel = ref.read(networkSettingProvider).networkTunnel;
        if (_usesTunnel(ref.read(currentProfileIdProvider), tunnel) &&
            tunnel.ipv6.isNotEmpty) {
          throw StateError('IPv6 is required by this WireGuard configuration.');
        }
        patch.update(
          (state) => state.copyWith(
            ipv6: value as bool,
            generalOverrideKeys: {
              ...state.generalOverrideKeys,
              GeneralOverrideKey.ipv6,
            },
          ),
        );
      case 'dnsMode':
        final mode = switch (value) {
          'inherit' => null,
          'normal' => DnsMode.normal,
          'fake-ip' => DnsMode.fakeIp,
          'redir-host' => DnsMode.redirHost,
          'hosts' => DnsMode.hosts,
          _ => throw ArgumentError.value(value, 'value'),
        };
        Set<DnsOverrideKey> keys(Set<DnsOverrideKey> old) => mode == null
            ? ({...old}..remove(DnsOverrideKey.enhancedMode))
            : {...old, DnsOverrideKey.enhancedMode};
        final profile = ref.read(currentProfileProvider);
        if (profile != null && profile.type == ProfileType.custom) {
          final before = profile.overrides;
          final after = before.copyWith(
            dns: mode == null
                ? before.dns
                : before.dns.copyWith(enhancedMode: mode),
            dnsOverrideKeys: keys(before.dnsOverrideKeys),
          );
          if (after == before) return;
          ref
              .read(profilesProvider.notifier)
              .updateProfile(profile.id, (p) => p.copyWith(overrides: after));
          ref
              .read(setupActionProvider.notifier)
              .autoApplyProfile(targetProfileId: profile.id);
        } else {
          patch.update(
            (state) => state.copyWith(
              dns: mode == null
                  ? state.dns
                  : state.dns.copyWith(enhancedMode: mode),
              dnsOverrideKeys: keys(state.dnsOverrideKeys),
            ),
          );
        }
      case 'hideIp':
        ref
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(hideIp: value as bool));
      case 'openLogs':
        ref
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(openLogs: value as bool));
      default:
        throw ArgumentError.value(key, 'key');
    }
  }

  void _updateTunnel(
    NetworkTunnelSettings Function(NetworkTunnelSettings) update,
  ) {
    ref
        .read(networkSettingProvider.notifier)
        .update(
          (state) => state.copyWith(networkTunnel: update(state.networkTunnel)),
        );
  }

  int _activeProfileId() =>
      ref.read(currentProfileIdProvider) ??
      (throw StateError('Select a profile first.'));

  Profile _profile(Map<String, dynamic> args) =>
      ref.read(profilesProvider).getProfile(int.parse(args['id'] as String)) ??
      (throw StateError('Profile unavailable.'));

  Group _group(Map<String, dynamic> args) =>
      ref.read(groupsProvider).getGroup(args['group'] as String) ??
      (throw StateError('Proxy group unavailable.'));

  Proxy _node(Group group, Map<String, dynamic> args) =>
      group.all.firstWhere((node) => node.name == args['node']);

  Future<void> _changeRule(String action, Map<String, dynamic> args) async {
    final scope = args['scope'];
    final selectedProfile = int.tryParse(args['profileId'] as String? ?? '');
    final profileScoped = scope == 'profile' || action == 'ruleToggle';
    void checkProfile() {
      if (profileScoped &&
          (selectedProfile == null ||
              ref.read(currentProfileIdProvider) != selectedProfile)) {
        throw StateError('The active profile changed.');
      }
      if (action == 'ruleToggle' &&
          ref.read(currentProfileProvider)?.type == ProfileType.custom) {
        throw StateError('Global rules do not apply to custom profiles.');
      }
    }

    checkProfile();
    final profileId = scope == 'profile' ? selectedProfile : null;
    final (Future<List<Rule>> future, RuleListMixin notifier) = switch (scope) {
      'global' => (
        ref.read(globalRulesProvider.future),
        ref.read(globalRulesProvider.notifier),
      ),
      'profile' => (
        ref.read(profileRulesProvider(profileId!).future),
        ref.read(profileRulesProvider(profileId).notifier),
      ),
      _ => throw ArgumentError.value(scope, 'scope'),
    };
    await future;
    if (!context.mounted) return;
    checkProfile();
    final rules = notifier.value;
    if (action == 'ruleAdd') {
      final type = _ruleDraftTypes.firstWhere(
        (item) => item.value == args['type'],
      );
      final payload = (args['payload'] as String).trim();
      final target = (args['target'] as String).trim();
      if (payload.isEmpty || payload.contains(_ruleSeparators)) {
        throw const FormatException('Enter a valid rule payload.');
      }
      if (type == RuleAction.IP_CIDR) {
        final fields = payload.split('/');
        final address = InternetAddress.tryParse(fields.first);
        final bits = fields.length == 2 ? int.tryParse(fields.last) : null;
        if (address == null ||
            bits == null ||
            bits < 0 ||
            bits > address.rawAddress.length * 8) {
          throw const FormatException('Enter a valid IP prefix.');
        }
      }
      if (!_builtInTargets.contains(target)) {
        if (scope != 'profile' ||
            !_profileRuleTargets(profileId).contains(target) ||
            !await ref.read(setupActionProvider.notifier).inputsApplied()) {
          throw StateError('The target is unavailable in the active profile.');
        }
        if (!context.mounted) return;
        checkProfile();
        if (!_profileRuleTargets(profileId).contains(target)) {
          throw StateError('The target is unavailable in the active profile.');
        }
      }
      notifier.put(
        Rule(
          id: snowflake.id,
          profileId: profileId,
          ruleAction: type,
          content: payload,
          ruleTarget: target,
        ),
      );
    } else {
      final id = int.parse(args['id'] as String);
      final index = rules.indexWhere((rule) => rule.id == id);
      if (index < 0) throw StateError('Rule unavailable.');
      switch (action) {
        case 'ruleDelete':
          notifier.delAll([id]);
        case 'ruleMove':
          final direction = args['direction'] as int;
          final next = index + direction;
          if (direction.abs() != 1 || next < 0 || next >= rules.length) {
            return;
          }
          notifier.order(index, next);
        case 'ruleToggle':
          if (scope != 'global') {
            throw StateError('Only global rules can be excluded.');
          }
          final exclusions = profileDisabledRuleIdsProvider(selectedProfile!);
          final disabled = await ref.read(exclusions.future);
          if (!context.mounted) return;
          checkProfile();
          final controller = ref.read(exclusions.notifier);
          if (disabled.contains(id)) {
            controller.del(id);
          } else {
            controller.put(id);
          }
      }
    }
    if (scope == 'profile' || action == 'ruleToggle') {
      ref.read(setupActionProvider.notifier).applyProfileDebounce();
    }
  }
}
