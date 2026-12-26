import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/mirror_route.dart';
import '../models/release_info.dart';
import 'mirror_service.dart';
import 'settings_service.dart';

class GitHubException implements Exception {
  const GitHubException(this.message, {this.statusCode, this.rateLimitReset});

  final String message;
  final int? statusCode;
  final DateTime? rateLimitReset;

  @override
  String toString() => message;
}

@immutable
class ReleaseResult {
  const ReleaseResult({
    required this.releases,
    required this.sourceRoute,
    required this.fromCache,
    this.rateLimitRemaining,
    this.rateLimitReset,
    this.notice,
  });

  final List<ReleaseInfo> releases;
  final String sourceRoute;
  final bool fromCache;
  final int? rateLimitRemaining;
  final DateTime? rateLimitReset;
  final String? notice;
}

/// GitHub Release 元数据服务。
///
/// 设计要点：
/// 1. API 通道与文件下载通道分离，元数据走轻量 JSON，可按线路健康度切换；
/// 2. 本地 5 分钟缓存 + 可选 PAT，缓解未认证 60 次/小时/IP 的限制；
/// 3. PAT 绝不随请求发给第三方公共代理，避免凭据泄露。
class GitHubService {
  GitHubService({
    required this.mirrorService,
    required this.settings,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final MirrorService mirrorService;
  final SettingsService settings;
  final http.Client _client;

  static String releasesApiUrl(RepoSlug slug, {int perPage = 30}) =>
      'https://api.github.com/repos/${slug.fullName}/releases?per_page=$perPage';

  static String latestTagPageUrl(RepoSlug slug) =>
      'https://github.com/${slug.fullName}/releases/latest';

  Future<ReleaseResult> fetchReleases(
    RepoSlug slug, {
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final cached = settings.readCachedReleases(slug.fullName);
      if (cached != null) {
        try {
          final parsed = _parseReleases(cached);
          return ReleaseResult(
            releases: parsed,
            sourceRoute: '本地缓存',
            fromCache: true,
          );
        } catch (_) {
          // 缓存损坏则继续联网
        }
      }
    }

    final routes = mirrorService.rankedApiRoutes();
    final errors = <String>[];
    final apiUrl = releasesApiUrl(slug);

    for (final route in routes) {
      if (mirrorService.isCoolingDown(route.id) && routes.length > 1) continue;
      try {
        final response = await _client
            .get(
              Uri.parse(route.rewrite(apiUrl)),
              headers: _headers(route, acceptJson: true),
            )
            .timeout(const Duration(seconds: 10));

        if (response.statusCode == 200) {
          await settings.cacheReleases(slug.fullName, response.body);
          final resetEpoch = int.tryParse(
              response.headers['x-ratelimit-reset'] ?? '');
          return ReleaseResult(
            releases: _parseReleases(response.body),
            sourceRoute: route.name,
            fromCache: false,
            rateLimitRemaining: int.tryParse(
                response.headers['x-ratelimit-remaining'] ?? ''),
            rateLimitReset: resetEpoch == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(resetEpoch * 1000),
          );
        }

        if (response.statusCode == 404) {
          throw const GitHubException('仓库不存在，或为私有仓库（需配置 Token 且仅走官方直连）');
        }
        final remaining = response.headers['x-ratelimit-remaining'];
        if ((response.statusCode == 403 || response.statusCode == 429) &&
            remaining == '0') {
          final resetEpoch = int.tryParse(response.headers['x-ratelimit-reset'] ?? '');
          final reset = resetEpoch == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(resetEpoch * 1000);
          mirrorService.reportFailure(route.id,
              cooldown: const Duration(minutes: 2));
          errors.add('${route.name}: API 配额已用尽'
              '${reset == null ? '' : '（约 ${_formatTime(reset)} 恢复）'}');
          continue;
        }
        errors.add('${route.name}: HTTP ${response.statusCode}');
      } catch (e) {
        if (e is GitHubException) rethrow;
        mirrorService.reportFailure(route.id);
        errors.add('${route.name}: ${MirrorService.shortError(e)}');
      }
    }

    // 零 API 配额的兜底：利用 github.com/releases/latest 的 302 获取最新版本号
    final fallbackTag = await _tryLatestRedirect(slug);
    if (fallbackTag != null) {
      return ReleaseResult(
        releases: const [],
        sourceRoute: '302 重定向兜底',
        fromCache: false,
        notice: 'API 暂不可用，但检测到最新版本 $fallbackTag。'
            '请打开发布页下载：https://github.com/${slug.fullName}/releases/tag/$fallbackTag',
      );
    }

    throw GitHubException('所有线路均不可用：\n${errors.take(4).join('\n')}');
  }

  /// 不消耗 GitHub REST API 配额，读取 /releases/latest 的 Location 头。
  Future<String?> _tryLatestRedirect(RepoSlug slug) async {
    final url = latestTagPageUrl(slug);
    for (final route in mirrorService.routes) {
      try {
        final request = http.Request('HEAD', Uri.parse(route.rewrite(url)));
        _headers(route).forEach((key, value) => request.headers[key] = value);
        final response = await _client
            .send(request)
            .timeout(const Duration(seconds: 6));
        final location = response.headers['location'];
        if (location != null) {
          final match = RegExp(r'/releases/tag/([^/?#]+)').firstMatch(location);
          if (match != null) return Uri.decodeComponent(match.group(1)!);
        }
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  Map<String, String> _headers(MirrorRoute route, {bool acceptJson = false}) {
    final headers = <String, String>{
      'User-Agent': 'ReleaseRadar/0.1 (Flutter)',
      if (acceptJson)
        'Accept': 'application/vnd.github+json, application/json',
      if (acceptJson) 'X-GitHub-Api-Version': '2022-11-28',
    };
    // 安全边界：个人访问令牌只发给官方 api.github.com，绝不透传给公共代理。
    final token = settings.token;
    if (route.isDirect && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  static List<ReleaseInfo> _parseReleases(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! List) {
      throw const GitHubException('GitHub 返回了非预期的响应格式');
    }
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(ReleaseInfo.fromJson)
        .where((r) => !r.isDraft)
        .toList();
  }

  static String _formatTime(DateTime time) {
    final local = time.toLocal();
    return '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }

  void dispose() => _client.close();
}
