import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/models/config.dart';

const networkTunnelImportMaxBytes = 65536;

Object? decodeNetworkTunnelJson(String text) {
  if (text.length > networkTunnelImportMaxBytes ||
      utf8.encode(text).length > networkTunnelImportMaxBytes) {
    throw const FormatException('Invalid tunnel config');
  }
  try {
    return jsonDecode(text);
  } on FormatException catch (error) {
    throw FormatException(error.message);
  }
}

NetworkTunnelSettings parseNetworkTunnelImport(String text, int profileId) {
  return decodeNetworkTunnelSettings(
    decodeNetworkTunnelJson(text),
  ).copyWith(profileId: profileId, enabled: true, extension: true);
}

NetworkTunnelSettings decodeNetworkTunnelSettings(
  Object? data, {
  bool allowEmpty = false,
}) {
  if (data is! Map<String, Object?> ||
      data['enabled'] is! bool? ||
      data['extension'] is! bool? ||
      data['port'] is! int? ||
      data['profileId'] is! int? ||
      const [
        'host',
        'pin',
        'token',
        'privateKey',
        'publicKey',
        'ip',
        'ipv6',
        'dns',
        'interface',
      ].any((key) => data[key] is! String?)) {
    throw const FormatException('Invalid tunnel config');
  }
  final fallbacks = data['fallbacks'];
  if (fallbacks != null &&
      (fallbacks is! List<Object?> ||
          !fallbacks.every(
            (directory) =>
                directory is Map<String, Object?> &&
                directory['host'] is String &&
                directory['pin'] is String &&
                directory['port'] is int? &&
                directory['token'] is String?,
          ))) {
    throw const FormatException('Invalid tunnel config');
  }
  final value = NetworkTunnelSettings.fromJson(data);
  if (allowEmpty && isNetworkTunnelEmpty(value)) return value;
  if (!isValidNetworkTunnelSettings(value)) {
    throw const FormatException('Invalid tunnel config');
  }
  return value;
}

bool isNetworkTunnelEmpty(NetworkTunnelSettings value) =>
    value.host.isEmpty &&
    value.port == const NetworkTunnelSettings().port &&
    value.pin.isEmpty &&
    value.token.isEmpty &&
    value.privateKey.isEmpty &&
    value.publicKey.isEmpty &&
    value.ip.isEmpty &&
    value.ipv6.isEmpty &&
    value.dns.isEmpty &&
    value.interfaceName.isEmpty &&
    value.profileId == null &&
    value.fallbacks.isEmpty;

bool isValidNetworkTunnelSettings(NetworkTunnelSettings value) {
  bool address(String text, InternetAddressType type) {
    final ip = InternetAddress.tryParse(text);
    if (ip == null || ip.type != type || ip.isLoopback || ip.isMulticast) {
      return false;
    }
    final bytes = ip.rawAddress;
    if (type == InternetAddressType.IPv6 &&
        bytes.take(10).every((byte) => byte == 0) &&
        bytes[10] == 255 &&
        bytes[11] == 255) {
      return address(bytes.skip(12).join('.'), InternetAddressType.IPv4);
    }
    if (type == InternetAddressType.IPv4) {
      return !ip.isLinkLocal &&
          bytes.any((byte) => byte != 0) &&
          !bytes.every((byte) => byte == 255);
    }
    return !(bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) &&
        bytes.any((byte) => byte != 0);
  }

  bool publicHost(String text) {
    if (!address(text, InternetAddressType.IPv4)) return false;
    final bytes = InternetAddress(text).rawAddress;
    return bytes[0] != 0 &&
        bytes[0] != 10 &&
        !(bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) &&
        !(bytes[0] == 192 && bytes[1] == 168) &&
        !(bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127) &&
        !(bytes[0] == 198 && (bytes[1] == 18 || bytes[1] == 19));
  }

  final pinPattern = RegExp(r'^[a-fA-F0-9]{64}$');
  final lineBreak = RegExp(r'[\r\n]');
  final keyPattern = RegExp(r'^[A-Za-z0-9+/]{43}=$');
  bool key(String text) => keyPattern.hasMatch(text.replaceAll(lineBreak, ''));

  bool directory(String host, int port, String pin) =>
      publicHost(host) &&
      port >= 1 &&
      port <= 65535 &&
      pinPattern.hasMatch(pin);

  bool token(String text, int length) =>
      length >= 40 && length <= 512 && !text.contains(lineBreak);

  return directory(value.host, value.port, value.pin) &&
      token(value.token, utf8.encode(value.token).length) &&
      value.fallbacks.length <= 4 &&
      value.fallbacks.every(
        (fallback) =>
            directory(fallback.host, fallback.port, fallback.pin) &&
            (fallback.token.isEmpty ||
                token(fallback.token, fallback.token.runes.length)),
      ) &&
      key(value.privateKey) &&
      key(value.publicKey) &&
      address(value.ip, InternetAddressType.IPv4) &&
      address(value.dns, InternetAddressType.IPv4) &&
      (value.ipv6.isEmpty || address(value.ipv6, InternetAddressType.IPv6));
}
