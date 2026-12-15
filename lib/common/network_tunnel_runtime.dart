import 'dart:convert';

import 'package:fl_clash/common/constant.dart';
import 'package:rust_api/rust_api.dart' as native;

final networkTunnelRuntime = NetworkTunnelRuntime();

class NetworkTunnelRuntime {
  Future<void> configure(Map<String, dynamic> config) async {
    if (safeModeBuild) return;
    await native.configureNetworkTunnel(configJson: jsonEncode(config));
  }

  Future<Map<String, dynamic>> status() async {
    if (safeModeBuild) return const {'running': false};
    final result = await native.networkTunnelStatus();
    return Map<String, dynamic>.from(jsonDecode(result) as Map);
  }

  Future<bool> refresh() async {
    if (safeModeBuild) return false;
    return native.refreshNetworkTunnel();
  }

  Future<bool> networkChanged() async {
    if (safeModeBuild) return false;
    return native.networkTunnelNetworkChanged();
  }

  Future<void> stop() async {
    if (safeModeBuild) return;
    await native.stopNetworkTunnel();
  }
}
