import 'dart:async';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../models/mirror_route.dart';
import 'settings_service.dart';

/// 轻量探测目标：约几百字节的公开 API，足以判断某条线路是否可用。
const kApiProbeUrl = 'https://api.github.com/rate_limit';

/// 下载测速时请求的字节数（256 KB），兼顾代表性与流量开销。
const kProbeBytes = 256 * 1024;

/// 加速线路调度器：并发测速、评分排序、故障冷却、自动切换。
class MirrorService {
  MirrorService({http.Client? client, required SettingsService settings})
      : _client = client ?? http.Client(),
        _settings = settings;

  final http.Client _client;
  final SettingsService _settings;
  final Map<String, MirrorProbe> _apiProbes = {};
  final Map<String, MirrorProbe> _downloadProbes = {};
  final Map<String, DateTime> _cooldownUntil = {};

  List<MirrorRoute> get routes => <MirrorRoute>[
        ...kBuiltInMirrors,
        ..._settings.customMirrors,
      ];

  MirrorProbe? apiProbe(String id) => _apiProbes[id];
  MirrorProbe? downloadProbe(String id) => _downloadProbes[id];

  bool isCoolingDown(String id) {
    final until = _cooldownUntil[id];
    return until != null && until.isAfter(DateTime.now());
  }

  DateTime? cooldownEnd(String id) => _cooldownUntil[id];

  void reportFailure(String id, {Duration cooldown = const Duration(minutes: 5)}) {
    _cooldownUntil[id] = DateTime.now().add(cooldown);
    _apiProbes.remove(id);
    _downloadProbes.remove(id);
  }

  void clearCooldown(String id) => _cooldownUntil.remove(id);

  /// 返回按健康度排序的 API 通道线路，优先直连（若直连可用且用户未强制代理）。
  List<MirrorRoute> rankedApiRoutes() {
    final list = List<MirrorRoute>.from(routes);
    list.sort((a, b) => _scoreFor(_apiProbes[a.id], a).compareTo(_scoreFor(_apiProbes[b.id], b)) * -1);
    return list;
  }

  /// 返回按吞吐排序的文件下载线路。
  List<MirrorRoute> rankedDownloadRoutes() {
    final list = List<MirrorRoute>.from(routes);
    list.sort((a, b) => _scoreFor(_downloadProbes[a.id], a).compareTo(_scoreFor(_downloadProbes[b.id], b)) * -1);
    return list;
  }

  double _scoreFor(MirrorProbe? probe, MirrorRoute route) {
    if (isCoolingDown(route.id)) return -1;
    if (probe == null) return route.isDirect ? 40 : 10;
    if (!probe.status) return 0;
    final speed = probe.throughputBytesPerSec ?? 0;
    final latency = probe.latencyMs ?? 9999;
    // 吞吐对数归一化 + 延迟倒数，兼顾速度与安全偏好
    final speedScore = speed > 0 ? math.log(speed / 1024 + 1) * 18 : 30;
    final latencyScore = 4000.0 / (latency + 400);
    final directBonus = route.isDirect ? 12 : 0;
    return speedScore + latencyScore + directBonus;
  }

  /// 并发探测所有线路的 API 通道（不消耗 GitHub API 主配额，/rate_limit 单独计数）。
  Future<List<MirrorProbe>> probeApiRoutes({
    void Function(MirrorProbe probe)? onProbe,
  }) async {
    final futures = routes.map((route) async {
      final probe = await _probeApi(route);
      _apiProbes[route.id] = probe;
      onProbe?.call(probe);
      return probe;
    }).toList();
    return Future.wait(futures);
  }

  Future<MirrorProbe> _probeApi(MirrorRoute route) async {
    final sw = Stopwatch()..start();
    try {
      final url = route.rewrite(kApiProbeUrl);
      final response = await _client
          .get(Uri.parse(url), headers: const {'Accept': 'application/vnd.github+json'})
          .timeout(const Duration(seconds: 6));
      sw.stop();
      final ok = response.statusCode >= 200 && response.statusCode < 400;
      if (!ok) {
        return MirrorProbe(
          route: route,
          status: false,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${response.statusCode}',
          probedAt: DateTime.now(),
        );
      }
      return MirrorProbe(
        route: route,
        status: true,
        latencyMs: sw.elapsedMilliseconds,
        probedAt: DateTime.now(),
        score: 4000.0 / (sw.elapsedMilliseconds + 400) + (route.isDirect ? 12 : 0),
      );
    } catch (e) {
      sw.stop();
      return MirrorProbe(
        route: route,
        status: false,
        latencyMs: sw.elapsedMilliseconds,
        error: shortError(e),
        probedAt: DateTime.now(),
      );
    }
  }

  /// 针对具体资产并发测速，选出最快的下载线路。
  /// 使用 HTTP Range 仅拉取前 256 KB，避免浪费流量。
  Future<List<MirrorProbe>> probeDownloadRoutes(
    String officialAssetUrl, {
    void Function(MirrorProbe probe)? onProbe,
  }) async {
    final candidates = routes.where((r) => !isCoolingDown(r.id)).toList();
    final futures = candidates.map((route) async {
      final probe = await _probeDownload(route, officialAssetUrl);
      _downloadProbes[route.id] = probe;
      onProbe?.call(probe);
      return probe;
    }).toList();
    final results = await Future.wait(futures);
    results.sort((a, b) => b.score.compareTo(a.score));
    return results;
  }

  Future<MirrorProbe> _probeDownload(MirrorRoute route, String officialUrl) async {
    final sw = Stopwatch()..start();
    final url = route.rewrite(officialUrl);
    try {
      final request = http.Request('GET', Uri.parse(url));
      request.headers['Range'] = 'bytes=0-${kProbeBytes - 1}';
      final streamed = await _client.send(request).timeout(const Duration(seconds: 8));
      if (streamed.statusCode >= 400 && streamed.statusCode != 416) {
        sw.stop();
        return MirrorProbe(
          route: route,
          status: false,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${streamed.statusCode}',
          probedAt: DateTime.now(),
        );
      }
      // 用 completes 等待流结束，同时统计实际收到的字节数
      final bytes = await streamed.stream.fold<int>(0, (sum, chunk) => sum + chunk.length);
      sw.stop();
      final seconds = math.max(sw.elapsedMilliseconds / 1000.0, 0.01);
      final throughput = bytes / seconds;
      final score = _scoreFor(
        MirrorProbe(
          route: route,
          status: true,
          latencyMs: sw.elapsedMilliseconds,
          throughputBytesPerSec: throughput,
          probedAt: DateTime.now(),
        ),
        route,
      );
      return MirrorProbe(
        route: route,
        status: true,
        latencyMs: sw.elapsedMilliseconds,
        throughputBytesPerSec: throughput,
        probedAt: DateTime.now(),
        score: score,
      );
    } catch (e) {
      sw.stop();
      return MirrorProbe(
        route: route,
        status: false,
        latencyMs: sw.elapsedMilliseconds,
        error: shortError(e),
        probedAt: DateTime.now(),
      );
    }
  }

  /// 下载过程中的故障切换顺序：当前线路之后按评分依次尝试。
  List<MirrorRoute> failoverSequence([MirrorRoute? preferred]) {
    final ordered = rankedDownloadRoutes();
    if (preferred == null) return ordered;
    return <MirrorRoute>[
      preferred,
      ...ordered.where((r) => r.id != preferred.id),
    ];
  }

  static String shortError(Object e) {
    final text = e.toString().replaceAll(RegExp(r'^[^:]+:\s*'), '');
    return text.length > 60 ? '${text.substring(0, 60)}…' : text;
  }

  void dispose() => _client.close();
}
