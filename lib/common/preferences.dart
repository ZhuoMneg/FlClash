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

  Future<void> saveSkyUiAppearance(SkyUiAppearance appearance) async {
    try {
      final store = await _store.value;
      await store?.setString(_skyUiAppearanceKey, jsonEncode(appearance));
    } catch (error) {
      commonPrint.log(
        'saveSkyUiAppearance error $error',
        logLevel: LogLevel.warning,
      );
    }
  }

  Future<int> getVersion() async {
    final preferences = await _store.value;
    return preferences?.getInt('version') ?? 0;
  }

  Future<void> setVersion(int version) async {
    final preferences = await _store.value;
    await preferences?.setInt('version', version);
  }

  Future<Set<String>> proxyFavorites(int profileId, String group) async {
    final store = await _store.value;
    return {...?store?.getStringList('proxyFavorites/$profileId/$group')};
  }

  Future<void> toggleProxyFavorite(
    int profileId,
    String group,
    String name,
  ) async {
    final store = await _store.value;
    if (store == null) throw StateError('Preferences unavailable');
    final key = 'proxyFavorites/$profileId/$group';
    final names = {...?store.getStringList(key)};
    if (!names.remove(name)) names.add(name);
    if (!await store.setStringList(key, names.toList())) {
      throw StateError('Failed to save favorites');
    }
  }

  Future<int> getUpgradeVersion() async {
    final preferences = await _store.value;
    return preferences?.getInt('upgradeVersion') ?? 0;
  }

  Future<void> setUpgradeVersion(int version) async {
    final preferences = await _store.value;
    await preferences?.setInt('upgradeVersion', version);
  }

  Future<void> saveShareState(SharedState shareState) async {
    final preferences = await _store.value;
    await preferences?.setString('sharedState', json.encode(shareState));
  }

  /// The md5 of the config.yaml the Core last accepted, which is also what
  /// the Android service applies when it starts without Flutter.
  Future<String?> getAppliedConfigMd5() async {
    final preferences = await _store.value;
    return preferences?.getString(appliedConfigMd5Key);
  }

  Future<void> saveAppliedConfigMd5(String? md5) async {
    final preferences = await _store.value;
    if (md5 == null) {
      await preferences?.remove(appliedConfigMd5Key);
    } else {
      await preferences?.setString(appliedConfigMd5Key, md5);
    }
  }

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

  Future<void> clearClashConfig() async {
    try {
      final preferences = await _store.value;
      await preferences?.remove(clashConfigKey);
      return;
    } catch (e) {
      commonPrint.log(
        'clearClashConfig error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return;
    }
  }

  Future<Config?> getConfig() async {
    final configMap = await getConfigMap();
    if (configMap == null) {
      return null;
    }
    return Config.fromJson(configMap);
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

  Future<void> clearSystemDnsRecord() async {
    final sharedPreferencesIns = await _store.value;
    await sharedPreferencesIns?.remove(systemDnsRecordKey);
  }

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

  Future<void> saveBootRecord(BootRecord record) async {
    final sharedPreferencesIns = await _store.value;
    await sharedPreferencesIns?.setString(bootRecordKey, json.encode(record));
  }

  Future<void> clearPreferences() async {
    final sharedPreferencesIns = await _store.value;
    await sharedPreferencesIns?.clear();
  }
}

final preferences = Preferences();
