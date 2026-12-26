import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'services/download_service.dart';
import 'services/github_service.dart';
import 'services/mirror_service.dart';
import 'services/settings_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 桌面端保持合理的最小窗口尺寸；移动端允许自由旋转
  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS)) {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  final settings = await SettingsService.create();
  final mirrors = MirrorService(settings: settings);
  final github = GitHubService(mirrorService: mirrors, settings: settings);
  final downloads = DownloadService(mirrorService: mirrors, settings: settings);

  runApp(ReleaseRadarApp(
    settings: settings,
    mirrors: mirrors,
    github: github,
    downloads: downloads,
  ));
}
