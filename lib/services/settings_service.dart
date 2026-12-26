import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/mirror_route.dart';

const _kCustomMirrors = 'custom_mirrors';
const _kToken = 'github_token';
const _kAutoProbe = 'auto_probe';
const _kSaveDir = 'save_dir';
const _kIncludePrerelease = 'include_prerelease';
const _kRecentRepos = 'recent_repos';
const _kCachePrefix = 'release_cache_';

/// 本地设置与 Release 元数据缓存（Web 端同样基于 SharedPreferences）。
class SettingsService extends ChangeNotifier {
  SettingsService(this._prefs);

  final SharedPreferences _prefs;

  static Future<SettingsService> create() async {
    final prefs = await SharedPreferences.getInstance();
    return SettingsService(prefs);
  }

  List<MirrorRoute> get customMirrors {
    final raw = _prefs.getStringList(_kCustomMirrors) ?? const [];
    return raw
        .map((s) {
          try {
            return MirrorRoute.fromJson(jsonDecode(s) as Map<String, dynamic>);
          } catch (_) {
            return null;
          }
        })
        .whereType<MirrorRoute>()
        .toList();
  }

  Future<void> addCustomMirror(MirrorRoute route) async {
    final list = [...customMirrors, route];
    await _persistMirrors(list);
  }

  Future<void> removeCustomMirror(String id) async {
    final list = customMirrors.where((r) => r.id != id).toList();
    await _persistMirrors(list);
  }

  Future<void> _persistMirrors(List<MirrorRoute> routes) async {
    await _prefs.setStringList(
      _kCustomMirrors,
      routes.map((r) => jsonEncode(r.toJson())).toList(),
    );
    notifyListeners();
  }

  /// GitHub PAT：仅保存在本机，用于把未认证 60 次/小时提升到 5000 次/小时。
  String get token => _prefs.getString(_kToken) ?? '';
  Future<void> setToken(String value) async {
    await _prefs.setString(_kToken, value.trim());
    notifyListeners();
  }

  bool get autoProbe => _prefs.getBool(_kAutoProbe) ?? true;
  Future<void> setAutoProbe(bool value) async {
    await _prefs.setBool(_kAutoProbe, value);
    notifyListeners();
  }

  bool get includePrerelease => _prefs.getBool(_kIncludePrerelease) ?? false;
  Future<void> setIncludePrerelease(bool value) async {
    await _prefs.setBool(_kIncludePrerelease, value);
    notifyListeners();
  }

  String get saveDir => _prefs.getString(_kSaveDir) ?? '';
  Future<void> setSaveDir(String value) async {
    await _prefs.setString(_kSaveDir, value);
    notifyListeners();
  }

  List<String> get recentRepos => _prefs.getStringList(_kRecentRepos) ?? const [];
  Future<void> addRecentRepo(String slug) async {
    final updated = [slug, ...recentRepos.where((s) => s != slug)].take(8).toList();
    await _prefs.setStringList(_kRecentRepos, updated);
    notifyListeners();
  }

  /// 缓存 Release 列表，降低 API 配额消耗；默认 5 分钟有效。
  Future<void> cacheReleases(String slug, String jsonBody) async {
    final payload = jsonEncode({
      'at': DateTime.now().millisecondsSinceEpoch,
      'body': jsonBody,
    });
    await _prefs.setString('$_kCachePrefix$slug', payload);
  }

  String? readCachedReleases(String slug, {Duration ttl = const Duration(minutes: 5)}) {
    final raw = _prefs.getString('$_kCachePrefix$slug');
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final at = (decoded['at'] as num).toInt();
      if (DateTime.now().millisecondsSinceEpoch - at > ttl.inMilliseconds) return null;
      return decoded['body'] as String?;
    } catch (_) {
      return null;
    }
  }
}
