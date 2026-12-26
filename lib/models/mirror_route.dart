import 'package:flutter/foundation.dart';

/// 一条加速线路的静态定义。
///
/// [prefix] 为 null 表示官方直连（基准线路）；其余均把完整 GitHub URL
/// 直接拼接在前缀之后，例如：
/// https://gh-proxy.com/https://github.com/owner/repo/releases/download/v1/a.zip
@immutable
class MirrorRoute {
  const MirrorRoute({
    required this.id,
    required this.name,
    required this.prefix,
    this.region = '未知',
    this.builtIn = true,
    this.note = '',
  });

  final String id;
  final String name;
  final String? prefix;
  final String region;
  final bool builtIn;
  final String note;

  bool get isDirect => prefix == null || prefix!.isEmpty;

  /// 把任意官方 GitHub / GitHub API 地址改写为经本线路加速的地址。
  /// 输入必须是以 https://github.com 或 https://api.github.com 开头的官方 URL。
  String rewrite(String officialUrl) {
    if (isDirect) return officialUrl;
    final trimmed = prefix!.trim().replaceAll(RegExp(r'/+$'), '');
    return '$trimmed/$officialUrl';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'prefix': prefix,
        'region': region,
        'builtIn': builtIn,
        'note': note,
      };

  factory MirrorRoute.fromJson(Map<String, dynamic> json) => MirrorRoute(
        id: json['id'] as String,
        name: json['name'] as String,
        prefix: json['prefix'] as String?,
        region: json['region'] as String? ?? '自定义',
        builtIn: json['builtIn'] as bool? ?? false,
        note: json['note'] as String? ?? '',
      );
}

/// 2026-12 公开实测可用的公共线路池。
/// 公共线路随时可能关停或限流，因此应用启动后必须动态测速，不硬编码信任任何一条。
const List<MirrorRoute> kBuiltInMirrors = [
  MirrorRoute(
    id: 'direct',
    name: '官方直连',
    prefix: null,
    region: '基准',
    note: '不经过第三方，安全性最高；国内访问可能超时',
  ),
  MirrorRoute(
    id: 'gh-proxy',
    name: 'GH-Proxy 主站',
    prefix: 'https://gh-proxy.com',
    region: '全球 Anycast',
    note: '支持 Release / API / Archive，通常首选',
  ),
  MirrorRoute(
    id: 'gh-proxy-org',
    name: 'GH-Proxy 备用域名',
    prefix: 'https://gh-proxy.org',
    region: '全球 Anycast',
    note: '同服务备用域名，主域名异常时切换',
  ),
  MirrorRoute(
    id: 'imciel',
    name: 'imciel 镜像',
    prefix: 'https://ghproxy.imciel.com',
    region: '公共节点',
    note: '2026-12 实测四项全通',
  ),
  MirrorRoute(
    id: 'fastgit',
    name: 'FastGit',
    prefix: 'https://fastgit.cc',
    region: '公共节点',
    note: '2026-12 实测四项全通',
  ),
  MirrorRoute(
    id: 'tvv',
    name: 'TVV 镜像',
    prefix: 'https://tvv.tw',
    region: '公共节点',
    note: '2026-12 实测四项全通',
  ),
  MirrorRoute(
    id: 'kdns',
    name: 'KDNS 镜像',
    prefix: 'https://xsadwsd.kdns.fr',
    region: '欧洲',
    note: '2026-12 实测 Release 下载较快',
  ),
  MirrorRoute(
    id: 'ednovas',
    name: 'Ednovas 镜像',
    prefix: 'https://github.ednovas.xyz',
    region: '公共节点',
    note: '2026-12 实测可用，延迟偏高',
  ),
];

/// 单条线路的探测结果与健康评分。
@immutable
class MirrorProbe {
  const MirrorProbe({
    required this.route,
    required this.status,
    this.latencyMs,
    this.throughputBytesPerSec,
    this.error,
    this.probedAt,
    this.score = 0,
  });

  final MirrorRoute route;
  final bool status;
  final int? latencyMs;
  final double? throughputBytesPerSec;
  final String? error;
  final DateTime? probedAt;
  final double score;

  String get speedText {
    final speed = throughputBytesPerSec;
    if (speed == null || speed <= 0) return '—';
    if (speed >= 1024 * 1024) return '${(speed / 1024 / 1024).toStringAsFixed(1)} MB/s';
    return '${(speed / 1024).toStringAsFixed(0)} KB/s';
  }

  String get latencyText => latencyMs == null ? '—' : '$latencyMs ms';
}
