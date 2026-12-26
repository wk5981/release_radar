import 'package:flutter/foundation.dart';

@immutable
class ReleaseAsset {
  const ReleaseAsset({
    required this.id,
    required this.name,
    required this.downloadUrl,
    required this.size,
    required this.downloadCount,
    required this.contentType,
    this.digest,
    this.state = 'uploaded',
  });

  final int id;
  final String name;
  final String downloadUrl;
  final int size;
  final int downloadCount;
  final String contentType;
  /// GitHub API 的 sha256 摘要字段，形如 "sha256:abcdef..."（可能为空）。
  final String? digest;
  final String state;

  String get sizeText {
    if (size <= 0) return '—';
    const units = ['B', 'KB', 'MB', 'GB'];
    var value = size.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(value >= 100 || unit == 0 ? 0 : 1)} ${units[unit]}';
  }

  String? get expectedSha256 {
    if (digest == null) return null;
    final lower = digest!.toLowerCase();
    if (lower.startsWith('sha256:')) return lower.substring(7);
    return null;
  }

  factory ReleaseAsset.fromJson(Map<String, dynamic> json) => ReleaseAsset(
        id: (json['id'] as num?)?.toInt() ?? 0,
        name: json['name'] as String? ?? '',
        downloadUrl: json['browser_download_url'] as String? ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
        downloadCount: (json['download_count'] as num?)?.toInt() ?? 0,
        contentType: json['content_type'] as String? ?? '',
        digest: json['digest'] as String?,
        state: json['state'] as String? ?? 'uploaded',
      );
}

@immutable
class ReleaseInfo {
  const ReleaseInfo({
    required this.id,
    required this.tagName,
    required this.name,
    required this.body,
    required this.publishedAt,
    required this.isPrerelease,
    required this.isDraft,
    required this.htmlUrl,
    required this.assets,
    required this.author,
  });

  final int id;
  final String tagName;
  final String name;
  final String body;
  final DateTime? publishedAt;
  final bool isPrerelease;
  final bool isDraft;
  final String htmlUrl;
  final List<ReleaseAsset> assets;
  final String author;

  /// 按当前运行平台对资产做匹配评分，分数越高越可能是该设备的安装包。
  int platformScore(ReleaseAsset asset, TargetPlatformKind target, String arch) {
    final lower = asset.name.toLowerCase();
    var score = 0;

    // 排除明显不是安装包的辅助文件
    const noise = [
      'checksum',
      'sha256',
      'sha512',
      'md5',
      'sbom',
      'sig',
      '.asc',
      '.pem',
      '.txt',
      'source code',
    ];
    for (final token in noise) {
      if (lower.contains(token)) return -100;
    }

    switch (target) {
      case TargetPlatformKind.windows:
        if (lower.contains('win') ||
            lower.contains('windows') ||
            lower.contains('.exe') ||
            lower.contains('.msi')) score += 60;
        if (lower.endsWith('.exe') || lower.endsWith('.msi')) score += 20;
        if (lower.contains('setup') || lower.contains('installer')) score += 10;
        if (lower.contains('portable')) score -= 5;
        break;
      case TargetPlatformKind.macos:
        if (lower.contains('macos') || lower.contains('mac-os') || lower.contains('.dmg')) {
          score += 60;
        }
        if (lower.endsWith('.dmg') || lower.endsWith('.pkg')) score += 20;
        if (lower.contains('universal')) score += 10;
        break;
      case TargetPlatformKind.android:
        if (lower.endsWith('.apk') || lower.contains('android')) score += 70;
        if (lower.contains('arm64') || lower.contains('universal')) score += 10;
        break;
      case TargetPlatformKind.web:
        // Web 端浏览器无法直接运行原生安装包，仅按体积与通用包排序
        if (lower.endsWith('.zip') || lower.endsWith('.tar.gz')) score += 20;
        break;
      case TargetPlatformKind.other:
        if (lower.endsWith('.tar.gz') || lower.endsWith('.tar.xz') || lower.endsWith('.zip')) {
          score += 30;
        }
        break;
    }

    final normalizedArch = arch.toLowerCase();
    if (normalizedArch.isNotEmpty) {
      final archAliases = <String>[
        if (normalizedArch == 'x64' || normalizedArch == 'x86_64' || normalizedArch == 'amd64')
          ...['x64', 'x86_64', 'amd64', 'win64']
        else if (normalizedArch == 'arm64' || normalizedArch == 'aarch64')
          ...['arm64', 'aarch64']
        else
          normalizedArch,
      ];
      for (final alias in archAliases) {
        if (lower.contains(alias)) {
          score += 25;
          break;
        }
      }
      // 明确标注了其他架构的减分
      if (normalizedArch == 'arm64' &&
          (lower.contains('x64') || lower.contains('amd64') || lower.contains('x86_64'))) {
        score -= 30;
      }
      if ((normalizedArch == 'x64' || normalizedArch == 'amd64') &&
          (lower.contains('arm64') || lower.contains('aarch64'))) {
        score -= 30;
      }
    }

    // 同等条件下优先下载量高的资产
    if (score > 0 && asset.downloadCount > 1000) score += 5;
    return score;
  }

  /// 返回按当前设备匹配度降序排列的资产。
  List<ReleaseAsset> sortedAssetsFor(TargetPlatformKind target, String arch) {
    final copy = List<ReleaseAsset>.from(assets);
    copy.sort((a, b) {
      final sa = platformScore(a, target, arch);
      final sb = platformScore(b, target, arch);
      if (sa != sb) return sb.compareTo(sa);
      return b.downloadCount.compareTo(a.downloadCount);
    });
    return copy;
  }

  factory ReleaseInfo.fromJson(Map<String, dynamic> json) => ReleaseInfo(
        id: (json['id'] as num?)?.toInt() ?? 0,
        tagName: json['tag_name'] as String? ?? '',
        name: json['name'] as String? ?? '',
        body: json['body'] as String? ?? '',
        publishedAt: json['published_at'] != null
            ? DateTime.tryParse(json['published_at'] as String)
            : null,
        isPrerelease: json['prerelease'] as bool? ?? false,
        isDraft: json['draft'] as bool? ?? false,
        htmlUrl: json['html_url'] as String? ?? '',
        assets: ((json['assets'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(ReleaseAsset.fromJson)
            .toList(),
        author: (json['author'] as Map<String, dynamic>?)?['login'] as String? ?? '',
      );
}

enum TargetPlatformKind { windows, macos, android, web, other }

/// 仓库标识解析结果。
@immutable
class RepoSlug {
  const RepoSlug(this.owner, this.name);

  final String owner;
  final String name;

  String get fullName => '$owner/$name';

  /// 支持输入 "owner/repo"、完整 GitHub 地址或仅仓库名（配合默认 owner 使用）。
  static RepoSlug? parse(String input, {String? defaultOwner}) {
    var text = input.trim();
    if (text.isEmpty) return null;
    text = text.replaceFirst(RegExp(r'^https?://(www\.)?github\.com/'), '');
    text = text.replaceFirst(RegExp(r'\.git$'), '');
    text = text.replaceFirst(RegExp(r'/+$'), '');
    final parts = text.split('/').where((p) => p.isNotEmpty).toList();
    if (parts.length >= 2) {
      return RepoSlug(parts[0], parts[1]);
    }
    if (parts.length == 1 && defaultOwner != null && defaultOwner.isNotEmpty) {
      return RepoSlug(defaultOwner, parts[0]);
    }
    return null;
  }
}
