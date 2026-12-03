import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/boot_record.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/system_dns.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SkyUiAppearance {
  const SkyUiAppearance({
    this.theme = 'light',
    this.accent = 'blue',
    this.dockBlur = false,
    this.compact = false,
  });

  factory SkyUiAppearance.fromJson(Map<String, Object?> json) {
    return SkyUiAppearance(
      theme: switch (json['theme']) {
        final String theme
            when const {'light', 'dark', 'black'}.contains(theme) =>
          theme,
        _ => 'light',
      },
      accent: switch (json['accent']) {
        final String accent
            when const {
              'blue',
              'indigo',
              'emerald',
              'amber',
              'rose',
              'teal',
            }.contains(accent) =>
          accent,
        _ => 'blue',
      },
      dockBlur: json['dockBlur'] == true,
      compact: json['compact'] == true,
    );
  }

  final String theme;
  final String accent;
  final bool dockBlur;
  final bool compact;

  SkyUiAppearance copyWith({
    String? theme,
    String? accent,
    bool? dockBlur,
    bool? compact,
  }) {
    return SkyUiAppearance(
      theme: theme ?? this.theme,
      accent: accent ?? this.accent,
      dockBlur: dockBlur ?? this.dockBlur,
      compact: compact ?? this.compact,
    );
  }

  Map<String, Object?> toJson() => {
    'theme': theme,
    'accent': accent,
    'dockBlur': dockBlur,
    'compact': compact,
  };
}

class Preferences {
  static const _skyUiAppearanceKey = 'skyUiAppearance';
  static Preferences? _instance;
  var _store = ResolveOnce(_open);

  Future<bool> get isInit async => await _store.value != null;

  Preferences._internal();

  static Future<SharedPreferences?> _open() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  Future<SharedPreferences> _requireStore() async {
    final store = await _store.value;
    if (store == null) throw StateError('Preferences unavailable');
    return store;
  }

  Future<void> _write(
    String key,
    Future<bool> Function(SharedPreferences store) commit,
  ) async {
    final store = await _requireStore();
    if (!await commit(store)) {
      throw StateError('Preferences write failed: $key');
    }
  }

  Future<int> _readVersion(String key) async {
    final value = (await _requireStore()).get(key);
    if (value == null) return 0;
    if (value is int) return value;
    throw FormatException('Invalid preferences type for $key: ${value.runtimeType}');
  }

  @visibleForTesting
  Future<void> rebind() async {
    _store = ResolveOnce(_open);
    await _store.value;
  }

  factory Preferences() {
    _instance ??= Preferences._internal();
    return _instance!;
  }

  Future<SkyUiAppearance> getSkyUiAppearance() async {
    final store = await _store.value;
    final raw = store?.get(_skyUiAppearanceKey);
    if (raw is String) {
      try {
        final data = jsonDecode(raw);
        if (data is Map<String, Object?>) {
          return SkyUiAppearance.fromJson(data);
        }
      } on FormatException {
        return const SkyUiAppearance();
      }
    }
    return const SkyUiAppearance();
  }

  Future<void> saveSkyUiAppearance(SkyUiAppearance appearance) => _write(
    _skyUiAppearanceKey,
    (store) => store.setString(_skyUiAppearanceKey, jsonEncode(appearance)),
  );

  Future<int> getVersion() => _readVersion('version');

  Future<void> setVersion(int version) =>
      _write('version', (store) => store.setInt('version', version));

  Future<Set<String>> proxyFavorites(int profileId, String group) async {
    final store = await _store.value;
    final raw = store?.get('proxyFavorites/$profileId/$group');
    return raw is List ? raw.whereType<String>().toSet() : <String>{};
  }

  Future<void> toggleProxyFavorite(
    int profileId,
    String group,
    String name,
  ) async {
    final store = await _requireStore();
    final key = 'proxyFavorites/$profileId/$group';
    final raw = store.get(key);
    if (raw != null && (raw is! List || raw.any((item) => item is! String))) {
      throw const FormatException('Invalid proxy favorites');
    }
    final names = raw is List ? raw.whereType<String>().toSet() : <String>{};
    if (!names.remove(name)) names.add(name);
    if (!await store.setStringList(key, names.toList())) {
      throw StateError('Failed to save favorites');
    }
  }

  Future<int> getUpgradeVersion() => _readVersion('upgradeVersion');

  Future<void> setUpgradeVersion(int version) => _write(
    'upgradeVersion',
    (store) => store.setInt('upgradeVersion', version),
  );

  Future<void> saveShareState(SharedState shareState) => _write(
    'sharedState',
    (store) => store.setString('sharedState', json.encode(shareState)),
  );

  /// The md5 of the config.yaml the Core last accepted, which is also what
  /// the Android service applies when it starts without Flutter.
  Future<String?> getAppliedConfigMd5() async {
    final preferences = await _store.value;
    final raw = preferences?.get(appliedConfigMd5Key);
    return raw is String ? raw : null;
  }

  Future<void> saveAppliedConfigMd5(String? md5) => _write(
    appliedConfigMd5Key,
    (store) => md5 == null
        ? store.remove(appliedConfigMd5Key)
        : store.setString(appliedConfigMd5Key, md5),
  );

  Future<Map<String, Object?>?> getConfigMap() async {
    try {
      final preferences = await _store.value;
      final configString = preferences?.getString(configKey);
      if (configString == null) return null;
      final Map<String, Object?>? configMap = json.decode(configString);
      return configMap;
    } catch (e) {
      commonPrint.log(
        'getConfigMap error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<Map<String, Object?>?> getClashConfigMap() async {
    try {
      final preferences = await _store.value;
      final clashConfigString = preferences?.getString(clashConfigKey);
      if (clashConfigString == null) return null;
      return json.decode(clashConfigString);
    } catch (e) {
      commonPrint.log(
        'getClashConfigMap error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<void> clearClashConfig() =>
      _write(clashConfigKey, (store) => store.remove(clashConfigKey));

  Future<Config?> getConfig() async {
    try {
      final configMap = await getConfigMap();
      return configMap == null ? null : Config.fromJson(configMap);
    } catch (error) {
      commonPrint.log('Invalid Config: ${error.runtimeType}', logLevel: LogLevel.warning);
      return null;
    }
  }

  Future<bool> saveConfig(Config config) async {
    final preferences = await _store.value;
    return preferences?.setString(configKey, json.encode(config)) ?? false;
  }

  Future<SystemDnsRecord?> getSystemDnsRecord() async {
    try {
      final sharedPreferencesIns = await _store.value;
      final raw = sharedPreferencesIns?.getString(systemDnsRecordKey);
      if (raw == null) {
        return null;
      }
      return SystemDnsRecord.fromJson(json.decode(raw));
    } catch (e) {
      commonPrint.log(
        'getSystemDnsRecord error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<void> clearSystemDnsRecord() =>
      _write(systemDnsRecordKey, (store) => store.remove(systemDnsRecordKey));

  Future<BootRecord?> getBootRecord() async {
    try {
      final sharedPreferencesIns = await _store.value;
      final raw = sharedPreferencesIns?.getString(bootRecordKey);
      if (raw == null) {
        return null;
      }
      return BootRecord.fromJson(json.decode(raw));
    } catch (e) {
      commonPrint.log(
        'getBootRecord error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<void> saveBootRecord(BootRecord record) => _write(
    bootRecordKey,
    (store) => store.setString(bootRecordKey, json.encode(record)),
  );

  Future<void> clearPreferences() => _write('clear', (store) => store.clear());
}

final preferences = Preferences();
