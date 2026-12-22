import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/network_tunnel.dart';
import 'package:fl_clash/views/network_tunnel_status.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'card.dart';

class NetworkTunnelTile extends ConsumerStatefulWidget {
  const NetworkTunnelTile({super.key});

  @override
  ConsumerState<NetworkTunnelTile> createState() => _NetworkTunnelTileState();
}

class _NetworkTunnelTileState
    extends NetworkTunnelStatusState<NetworkTunnelTile> {
  bool _polling = false;

  @override
  Future<void> poll(PollGuard isCurrent) async {
    if (_polling) return;
    _polling = true;
    try {
      await super.poll(isCurrent);
    } finally {
      _polling = false;
    }
  }

  void _openSettings() {
    if (ref.read(isMobileViewProvider)) {
      BaseNavigator.push<void>(context, const NetworkTunnelView());
      return;
    }
    ref.read(currentPageLabelProvider.notifier).toPage(PageLabel.networkTunnel);
  }

  void _change(bool enabled) {
    if (!ref.read(networkSettingProvider).networkTunnel.configured) {
      _openSettings();
      return;
    }
    ref
        .read(networkSettingProvider.notifier)
        .update((state) => state.copyWith.networkTunnel(enabled: enabled));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final density = DashboardDensityScope.of(context);
    final compact = density.isCompact;
    final settings = ref.watch(
      networkSettingProvider.select((state) => state.networkTunnel),
    );
    final state = statusLabel(settings, summary: true);
    final endpoint = status['home'] as String?;
    final subtitle = endpoint != null && endpoint.isNotEmpty
        ? '$state · $endpoint'
        : state;
    return DashboardCard(
      padding: EdgeInsets.zero,
      child: DashboardSwitchRow(
        glyph: AppGlyphs.networkTunnel,
        title: l.networkTunnel,
        subtitle: subtitle,
        value: settings.configured && settings.enabled,
        onChanged: _change,
        iconSize: compact ? 36 : 40,
        padding: compact
            ? const EdgeInsets.fromLTRB(10, 0, 12, 0)
            : const EdgeInsets.fromLTRB(12, 0, 16, 0),
        radius: dashboardCardRadius(density),
        color: Colors.transparent,
        onTap: _openSettings,
      ),
    );
  }
}
