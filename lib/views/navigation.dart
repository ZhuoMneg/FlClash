import 'package:fl_clash/common/app_ports.dart';
import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/ui/icons/app_glyphs.dart';
import 'package:fl_clash/views/network_tunnel.dart';
import 'package:fl_clash/views/profiles/edit.dart';
import 'package:fl_clash/views/views.dart';
import 'package:flutter/widgets.dart' show BuildContext;

class Navigation implements NavigationPort {
  static Navigation? _instance;

  final bool isWindows;

  @override
  List<NavigationItem> getItems({
    bool openLogs = false,
    bool hasProxies = false,
    bool capturing = false,
    bool trafficStatistics = false,
  }) {
    final requests = NavigationItem(
      glyph: AppGlyphs.requests,
      label: PageLabel.requests,
      builder: (_) => const RequestsView(),
      modes: capturing
          ? [NavigationItemMode.desktop, NavigationItemMode.mobile]
          : [NavigationItemMode.desktop, NavigationItemMode.moreFull],
    );
    return [
      NavigationItem(
        glyph: AppGlyphs.dashboard,
        label: PageLabel.dashboard,
        builder: (_) => const DashboardView(),
      ),
      if (!isWindows && capturing) requests,
      NavigationItem(
        glyph: AppGlyphs.proxies,
        label: PageLabel.proxies,
        builder: (_) => const ProxiesView(),
        modes: hasProxies
            ? [NavigationItemMode.mobile, NavigationItemMode.desktop]
            : [],
      ),
      if (isWindows) requests,
      NavigationItem(
        glyph: AppGlyphs.profiles,
        label: PageLabel.profiles,
        builder: (_) => const ProfilesView(),
      ),
      if (!isWindows && !capturing) requests,
      NavigationItem(
        glyph: AppGlyphs.resources,
        label: PageLabel.resources,
        builder: (_) => const ResourcesView(),
        modes: [NavigationItemMode.more],
      ),
      NavigationItem(
        glyph: AppGlyphs.logs,
        label: PageLabel.logs,
        builder: (_) => const LogsView(),
        modes: [
          if (openLogs && !isWindows) NavigationItemMode.desktop,
          if (openLogs) NavigationItemMode.more,
        ],
      ),
      NavigationItem(
        glyph: AppGlyphs.dataUsage,
        label: PageLabel.usage,
        builder: (_) => const UsageView(),
        modes: [
          if (trafficStatistics && !isWindows) NavigationItemMode.desktop,
          NavigationItemMode.more,
        ],
      ),
      if (isWindows)
        NavigationItem(
          glyph: AppGlyphs.networkTunnel,
          label: PageLabel.networkTunnel,
          builder: (_) => const NetworkTunnelView(),
          modes: [NavigationItemMode.desktop],
        ),
      NavigationItem(
        glyph: AppGlyphs.tools,
        label: PageLabel.tools,
        builder: (_) => const ToolsView(),
        modes: [NavigationItemMode.desktop, NavigationItemMode.mobile],
      ),
    ];
  }

  @override
  Future<void> editProfile(BuildContext context, Profile profile) =>
      showEditProfile(context, profile);

  const Navigation.forPlatform({required this.isWindows});

  factory Navigation() {
    _instance ??= Navigation.forPlatform(isWindows: system.isWindows);
    return _instance!;
  }
}

final navigation = Navigation();
