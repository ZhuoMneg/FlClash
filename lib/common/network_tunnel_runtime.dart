import 'dart:convert';

import 'package:fl_clash/common/constant.dart';
import 'package:native/native.dart' as native;

class NetworkTunnelRuntime {
  Future<void> configure(Map<String, dynamic> config) async {
    if (developerBuild) return;
    await native.configureNetworkTunnel(configJson: jsonEncode(config));
  }

  Future<Map<String, dynamic>> status() async {
    if (developerBuild) return const {'running': false};
    final result = await native.networkTunnelStatus();
    return Map<String, dynamic>.from(jsonDecode(result) as Map);
  }

  Future<bool> refresh() async {
    if (developerBuild) return false;
    return native.refreshNetworkTunnel();
  }

  Future<bool> networkChanged() async {
    if (developerBuild) return false;
    return native.networkTunnelNetworkChanged();
  }

  Future<void> stop() async {
    if (developerBuild) return;
    await native.stopNetworkTunnel();
  }
}
