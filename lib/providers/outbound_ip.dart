import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/models/models.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'core.dart';
import 'route_state.dart';
import 'routed_probe.dart';

part 'generated/outbound_ip.g.dart';

/// Sky only asks for the exit of a running routed session.
const skyRoutedOutbound = '\u0000sky-routed';

/// Keyed by the outbound a lookup pins: a node name, `DIRECT`, or
/// [routedOutbound] for whatever the rules pick right now.
@Riverpod(keepAlive: true)
class OutboundIpProbe extends _$OutboundIpProbe
    with RoutedProbe<String, IpInfo> {
  @override
  RoutedProbeState<String, IpInfo> build() => buildProbe();

  @override
  Future<Map<String, ProbeAnswer<IpInfo>>> probe(
    String target,
    RouteState route,
  ) async {
    if (target == skyRoutedOutbound && !route.proxied) return {};
    final separator = target.isEmpty ? -1 : target.indexOf('\u0000', 1);
    final groupName = separator < 0 ? '' : target.substring(0, separator);
    final name = separator < 0 ? target : target.substring(separator + 1);
    final proxyName = target == skyRoutedOutbound
        ? routedOutbound
        : target == routedOutbound && !route.proxied
        ? directOutbound
        : name;
    final result = await lookupOutboundIp(
      ref.read(coreHandlerProvider),
      proxyName,
      groupName: groupName,
      routeActive: target == skyRoutedOutbound
          ? () => ref.mounted && ref.read(routeTrackerProvider).proxied
          : null,
    );
    final value = parseOutboundIp(result);
    final exit = result.chains.firstOrNull;
    return {
      target: ProbeAnswer(
        value: target == skyRoutedOutbound
            ? value?.copyWith(exitNode: exit)
            : value,
        coreEpoch: result.coreEpoch,
        routeVersion: result.routeVersion,
        hits: result.hits,
        timedOut: result.error == probeErrorTimeout,
      ),
      // A node leaves through the same address whatever it is asked for.
      if (value != null &&
          exit != null &&
          result.chains.length > 1 &&
          result.nodeHits.isNotEmpty)
        '${result.chains[1]}\u0000$exit': ProbeAnswer(
          value: value,
          coreEpoch: result.coreEpoch,
          routeVersion: result.routeVersion,
          hits: result.nodeHits,
        ),
    };
  }
}
