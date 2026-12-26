import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:release_radar/models/mirror_route.dart';
import 'package:release_radar/models/release_info.dart';
import 'package:release_radar/services/github_service.dart';
import 'package:release_radar/services/mirror_service.dart';
import 'package:release_radar/services/settings_service.dart';

/// 用内存实现模拟 HTTP 层，避免测试依赖真实网络。
class FakeHttpClient extends http.BaseClient {
  FakeHttpClient(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request) handler;
  final List<http.BaseRequest> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    return handler(request);
  }
}

http.StreamedResponse _jsonResponse(int status, String body, [Map<String, String> headers = const {}]) {
  return http.StreamedResponse(
    Stream.value(utf8.encode(body)),
    status,
    headers: {'content-type': 'application/json', ...headers},
  );
}

void main() {
  group('MirrorRoute URL 改写', () {
    const direct = MirrorRoute(id: 'direct', name: '直连', prefix: null);
    const proxy = MirrorRoute(
        id: 'p', name: '代理', prefix: 'https://gh-proxy.com/');
    const assetUrl =
        'https://github.com/ollama/ollama/releases/download/v0.1.0/ollama.exe';

    test('直连保持原地址', () {
      expect(direct.rewrite(assetUrl), assetUrl);
      expect(direct.isDirect, isTrue);
    });

    test('代理拼接完整官方 URL 并去掉多余斜杠', () {
      expect(proxy.rewrite(assetUrl), 'https://gh-proxy.com/$assetUrl');
    });
  });

  group('RepoSlug 解析', () {
    test('支持 owner/repo 与完整链接', () {
      expect(RepoSlug.parse('ollama/ollama')?.fullName, 'ollama/ollama');
      expect(
        RepoSlug.parse('https://github.com/flutter/flutter.git')?.fullName,
        'flutter/flutter',
      );
      expect(
        RepoSlug.parse('flutter', defaultOwner: 'flutter')?.fullName,
        'flutter/flutter',
      );
      expect(RepoSlug.parse('   '), isNull);
    });
  });

  group('Release 资产平台匹配', () {
    const release = ReleaseInfo(
      id: 1,
      tagName: 'v1.0.0',
      name: 'v1.0.0',
      body: '',
      publishedAt: null,
      isPrerelease: false,
      isDraft: false,
      htmlUrl: '',
      author: 'test',
      assets: [
        ReleaseAsset(
            id: 10,
            name: 'App-1.0.0-win-x64-setup.exe',
            downloadUrl: 'https://github.com/a/b/releases/download/v1/a.exe',
            size: 100,
            downloadCount: 50,
            contentType: ''),
        ReleaseAsset(
            id: 11,
            name: 'App-1.0.0-win-arm64-setup.exe',
            downloadUrl: 'https://github.com/a/b/releases/download/v1/b.exe',
            size: 100,
            downloadCount: 60,
            contentType: ''),
        ReleaseAsset(
            id: 12,
            name: 'checksums.txt',
            downloadUrl: 'https://github.com/a/b/releases/download/v1/c.txt',
            size: 100,
            downloadCount: 999,
            contentType: ''),
        ReleaseAsset(
            id: 13,
            name: 'App-1.0.0-macos-arm64.dmg',
            downloadUrl: 'https://github.com/a/b/releases/download/v1/d.dmg',
            size: 100,
            downloadCount: 10,
            contentType: ''),
      ],
    );

    test('Windows x64 优先匹配 x64 安装包并排除校验文件', () {
      final sorted = release.sortedAssetsFor(TargetPlatformKind.windows, 'x64');
      expect(sorted.first.name, 'App-1.0.0-win-x64-setup.exe');
      expect(sorted.last.name, 'checksums.txt');
      expect(release.platformScore(sorted.last, TargetPlatformKind.windows, 'x64'), -100);
    });

    test('macOS arm64 优先匹配 macOS dmg', () {
      final sorted = release.sortedAssetsFor(TargetPlatformKind.macos, 'arm64');
      expect(sorted.first.name, 'App-1.0.0-macos-arm64.dmg');
    });
  });

  group('GitHubService 线路与凭据安全', () {
    test('公共代理不可用时自动切换下一条线路，且 Token 不发往公共代理', () async {
      final client = FakeHttpClient((request) async {
        final url = request.url.toString();
        if (url.startsWith('https://api.github.com/')) {
          return _jsonResponse(403, '{"message":"rate limit"}', {
            'x-ratelimit-remaining': '0',
          });
        }
        if (url.contains('gh-proxy.com')) {
          return _jsonResponse(200, '[]');
        }
        return _jsonResponse(500, '{}');
      });

      SharedPreferences.setMockInitialValues({
        'github_token': 'ghp_test_secret',
      });
      final settings = await SettingsService.create();
      final mirrors = MirrorService(client: client, settings: settings);
      final github = GitHubService(
          mirrorService: mirrors, settings: settings, client: client);

      final result = await github.fetchReleases(const RepoSlug('a', 'b'));
      expect(result.sourceRoute, 'GH-Proxy 主站');
      expect(result.releases, isEmpty);

      final proxyRequest = client.requests.firstWhere(
        (r) => r.url.toString().contains('gh-proxy.com'),
      );
      expect(proxyRequest.headers['Authorization'], isNull);
      expect(
        client.requests
            .firstWhere((r) => r.url.host == 'api.github.com')
            .headers['Authorization'],
        'Bearer ghp_test_secret',
      );
    });
  });
}
