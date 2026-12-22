part of 'config.dart';

@Freezed(toStringOverride: false)
abstract class NetworkTunnelDirectory with _$NetworkTunnelDirectory {
  const factory NetworkTunnelDirectory({
    required String host,
    @Default(27034) int port,
    required String pin,
    @Default('') String token,
  }) = _NetworkTunnelDirectory;

  factory NetworkTunnelDirectory.fromJson(Map<String, dynamic> json) =>
      switch (json['port']) {
        null || int() => _$NetworkTunnelDirectoryFromJson(json),
        _ => throw const FormatException('Invalid tunnel directory port'),
      };
}

@Freezed(toStringOverride: false)
abstract class NetworkTunnelSettings with _$NetworkTunnelSettings {
  const NetworkTunnelSettings._();

  @JsonSerializable(explicitToJson: true)
  const factory NetworkTunnelSettings({
    @Default(true) bool enabled,
    @Default(true) bool extension,
    @Default('') String host,
    @Default(27034) int port,
    @Default('') String pin,
    @Default('') String token,
    @Default('') String privateKey,
    @Default('') String publicKey,
    @Default('') String ip,
    @Default('') String ipv6,
    @Default('') String dns,
    @Default('') @JsonKey(name: 'interface') String interfaceName,
    int? profileId,
    @Default(<NetworkTunnelDirectory>[]) List<NetworkTunnelDirectory> fallbacks,
  }) = _NetworkTunnelSettings;

  bool get configured =>
      host.isNotEmpty && token.isNotEmpty && privateKey.isNotEmpty;

  bool appliesTo(int? id) => configured && profileId != null && profileId == id;

  @override
  String toString() =>
      'NetworkTunnelSettings(configured: $configured, enabled: $enabled, extension: $extension)';

  factory NetworkTunnelSettings.fromJson(Map<String, dynamic> json) =>
      _$NetworkTunnelSettingsFromJson(json);
}
