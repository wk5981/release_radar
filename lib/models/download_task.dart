import 'package:flutter/foundation.dart';

import 'release_info.dart';

enum DownloadStatus { queued, downloading, paused, done, failed, openedInBrowser }

@immutable
class DownloadTask {
  const DownloadTask({
    required this.id,
    required this.slug,
    required this.asset,
    required this.createdAt,
    this.status = DownloadStatus.queued,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.routeName = '',
    this.savePath = '',
    this.error,
    this.speedBytesPerSec = 0,
    this.verified = false,
  });

  final String id;
  final RepoSlug slug;
  final ReleaseAsset asset;
  final DateTime createdAt;
  final DownloadStatus status;
  final int receivedBytes;
  final int totalBytes;
  final String routeName;
  final String savePath;
  final String? error;
  final double speedBytesPerSec;
  final bool verified;

  double get progress {
    if (totalBytes <= 0) return 0;
    return (receivedBytes / totalBytes).clamp(0.0, 1.0);
  }

  DownloadTask copyWith({
    DownloadStatus? status,
    int? receivedBytes,
    int? totalBytes,
    String? routeName,
    String? savePath,
    String? error,
    bool clearError = false,
    double? speedBytesPerSec,
    bool? verified,
  }) {
    return DownloadTask(
      id: id,
      slug: slug,
      asset: asset,
      createdAt: createdAt,
      status: status ?? this.status,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      routeName: routeName ?? this.routeName,
      savePath: savePath ?? this.savePath,
      error: clearError ? null : (error ?? this.error),
      speedBytesPerSec: speedBytesPerSec ?? this.speedBytesPerSec,
      verified: verified ?? this.verified,
    );
  }
}
