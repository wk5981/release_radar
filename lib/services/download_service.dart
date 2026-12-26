import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/download_task.dart';
import '../models/mirror_route.dart';
import '../models/release_info.dart';
import 'mirror_service.dart';
import 'settings_service.dart';

@immutable
class DownloadResult {
  const DownloadResult({
    required this.status,
    this.path = '',
    this.routeName = '',
    this.verified = false,
    this.error,
  });

  final DownloadStatus status;
  final String path;
  final String routeName;
  final bool verified;
  final String? error;
}

/// 支持断点续传、多线路自动故障切换与 SHA-256 校验的下载服务。
///
/// Web 端无法直接写本地磁盘，改为把经加速改写的直链交给浏览器下载管理器，
/// 由浏览器原生支持断点续传，避免大文件撑爆页面内存。
class DownloadService {
  DownloadService({
    required this.mirrorService,
    required this.settings,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final MirrorService mirrorService;
  final SettingsService settings;
  final http.Client _client;
  final Map<String, bool> _cancelFlags = {};

  void cancel(String taskId) => _cancelFlags[taskId] = true;
  void clearCancel(String taskId) => _cancelFlags.remove(taskId);

  Future<Directory> resolveSaveDirectory() async {
    final custom = settings.saveDir;
    if (custom.isNotEmpty && !kIsWeb) {
      final dir = Directory(custom);
      if (await dir.exists()) return dir;
      await dir.create(recursive: true);
      return dir;
    }
    if (!kIsWeb) {
      final downloads = await getDownloadsDirectory();
      if (downloads != null) return downloads;
      return getApplicationDocumentsDirectory();
    }
    // Web 端仅用于占位，不会真正写入
    return Directory.current;
  }

  Future<DownloadResult> start({
    required DownloadTask task,
    required MirrorRoute preferredRoute,
    void Function(DownloadTask updated)? onProgress,
  }) async {
    _cancelFlags[task.id] = false;
    final asset = task.asset;

    if (kIsWeb) {
      return _openInBrowser(asset, preferredRoute);
    }

    final dir = await resolveSaveDirectory();
    final fileName = _safeFileName(asset.name);
    final target = File('${dir.path}${Platform.pathSeparator}$fileName');
    final part = File('${target.path}.part');
    var received = await part.exists() ? await part.length() : 0;
    // 已经完整下载过则直接复用
    if (await target.exists() && asset.size > 0 && await target.length() == asset.size) {
      final verified = await _verify(target, asset);
      return DownloadResult(
        status: DownloadStatus.done,
        path: target.path,
        routeName: '本地已存在',
        verified: verified,
      );
    }

    final routes = mirrorService.failoverSequence(preferredRoute);
    var lastError = '未知错误';

    for (final route in routes) {
      if (_cancelFlags[task.id] == true) {
        return DownloadResult(status: DownloadStatus.paused, path: part.path, routeName: route.name);
      }
      try {
        final request = http.Request('GET', Uri.parse(route.rewrite(asset.downloadUrl)));
        request.headers['User-Agent'] = 'ReleaseRadar/0.1 (Flutter)';
        if (received > 0 && asset.size <= 0) {
          // 未知总大小时无法安全续传
          received = 0;
        }
        if (received > 0) {
          request.headers['Range'] = 'bytes=$received-';
        }

        final response = await _client
            .send(request)
            .timeout(const Duration(seconds: 20));

        if (response.statusCode != 200 && response.statusCode != 206) {
          lastError = '${route.name}: HTTP ${response.statusCode}';
          mirrorService.reportFailure(route.id);
          continue;
        }

        var append = response.statusCode == 206 && received > 0;
        if (response.statusCode == 200 && received > 0) {
          // 线路不支持 Range，从头覆盖
          received = 0;
          append = false;
        }
        final totalFromHeader = int.tryParse(
              response.headers['content-range']?.split('/').last ??
                  response.headers['content-length'] ??
                  '',
            ) ??
            asset.size;
        final expectedTotal = append ? totalFromHeader : received + totalFromHeader;

        final sink = append
            ? part.openWrite(mode: FileMode.append)
            : part.openWrite(mode: FileMode.write);
        final sw = Stopwatch()..start();
        var windowStart = received;
        var windowTime = sw.elapsedMilliseconds;

        await for (final chunk in response.stream) {
          if (_cancelFlags[task.id] == true) {
            await sink.close();
            return DownloadResult(
              status: DownloadStatus.paused,
              path: part.path,
              routeName: route.name,
              error: '已暂停，可继续断点续传',
            );
          }
          sink.add(chunk);
          received += chunk.length;
          final now = sw.elapsedMilliseconds;
          final deltaMs = now - windowTime;
          if (deltaMs >= 300) {
            final speed = (received - windowStart) / (deltaMs / 1000.0);
            windowStart = received;
            windowTime = now;
            onProgress?.call(task.copyWith(
              status: DownloadStatus.downloading,
              receivedBytes: received,
              totalBytes: expectedTotal,
              routeName: route.name,
              speedBytesPerSec: speed,
            ));
          }
        }
        await sink.close();

        if (expectedTotal > 0 && received < expectedTotal) {
          lastError = '${route.name}: 传输中断（$received/$expectedTotal），将切换线路续传';
          continue;
        }

        await part.rename(target.path);
        final verified = await _verify(target, asset);
        return DownloadResult(
          status: DownloadStatus.done,
          path: target.path,
          routeName: route.name,
          verified: verified,
        );
      } catch (e) {
        lastError = '${route.name}: ${MirrorService.shortError(e)}';
        mirrorService.reportFailure(route.id);
        // 保留 .part 文件，下一条线路继续 Range 续传
      }
    }

    return DownloadResult(
      status: DownloadStatus.failed,
      path: part.path,
      error: lastError,
    );
  }

  Future<DownloadResult> _openInBrowser(ReleaseAsset asset, MirrorRoute route) async {
    final url = Uri.parse(route.rewrite(asset.downloadUrl));
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
      return DownloadResult(
        status: DownloadStatus.openedInBrowser,
        routeName: route.name,
      );
    }
    return DownloadResult(
      status: DownloadStatus.failed,
      error: '无法唤起浏览器下载，请手动复制链接：${route.rewrite(asset.downloadUrl)}',
    );
  }

  Future<bool> _verify(File file, ReleaseAsset asset) async {
    final expected = asset.expectedSha256;
    if (expected == null || expected.isEmpty) return false;
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase() == expected.toLowerCase();
  }

  static String _safeFileName(String name) {
    var cleaned = name.replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1f]'), '_').trim();
    if (cleaned.isEmpty) cleaned = 'release_asset';
    return cleaned;
  }

  void dispose() => _client.close();
}
