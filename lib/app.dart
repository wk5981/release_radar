import 'package:flutter/material.dart';

import 'models/release_info.dart';
import 'services/download_service.dart';
import 'services/github_service.dart';
import 'services/mirror_service.dart';
import 'services/platform_info.dart';
import 'services/settings_service.dart';
import 'ui/home_page.dart';
import 'ui/mirrors_page.dart';
import 'ui/settings_page.dart';

class ReleaseRadarApp extends StatefulWidget {
  const ReleaseRadarApp({
    Key? key,
    required this.settings,
    required this.mirrors,
    required this.github,
    required this.downloads,
  }) : super(key: key);

  final SettingsService settings;
  final MirrorService mirrors;
  final GitHubService github;
  final DownloadService downloads;

  @override
  State<ReleaseRadarApp> createState() => _ReleaseRadarAppState();
}

class _ReleaseRadarAppState extends State<ReleaseRadarApp> {
  int _index = 0;
  late Future<TargetInfo> _targetInfo;

  @override
  void initState() {
    super.initState();
    _targetInfo = detectTargetInfo();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<TargetInfo>(
      future: _targetInfo,
      builder: (context, snapshot) {
        final target = snapshot.data ??
            const TargetInfo(
              kind: TargetPlatformKind.other,
              arch: '',
              label: '检测中',
            );
        return MaterialApp(
          title: 'Release Radar',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF2563EB),
              brightness: Brightness.light,
            ),
            cardTheme: CardTheme(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: Colors.grey.shade300),
              ),
            ),
          ),
          darkTheme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF60A5FA),
              brightness: Brightness.dark,
            ),
            cardTheme: CardTheme(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: Colors.grey.shade700),
              ),
            ),
          ),
          home: _Shell(
            index: _index,
            onIndexChanged: (i) => setState(() => _index = i),
            target: target,
            settings: widget.settings,
            mirrors: widget.mirrors,
            github: widget.github,
            downloads: widget.downloads,
          ),
        );
      },
    );
  }
}

class _Shell extends StatelessWidget {
  const _Shell({
    required this.index,
    required this.onIndexChanged,
    required this.target,
    required this.settings,
    required this.mirrors,
    required this.github,
    required this.downloads,
  });

  final int index;
  final ValueChanged<int> onIndexChanged;
  final TargetInfo target;
  final SettingsService settings;
  final MirrorService mirrors;
  final GitHubService github;
  final DownloadService downloads;

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomePage(
        target: target,
        settings: settings,
        mirrors: mirrors,
        github: github,
        downloads: downloads,
      ),
      MirrorsPage(mirrors: mirrors, settings: settings),
      SettingsPage(settings: settings),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        if (wide) {
          return Scaffold(
            body: Row(
              children: [
                NavigationRail(
                  selectedIndex: index,
                  onDestinationSelected: onIndexChanged,
                  labelType: NavigationRailLabelType.all,
                  leading: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Icon(Icons.radar, size: 32),
                  ),
                  destinations: const [
                    NavigationRailDestination(
                        icon: Icon(Icons.cloud_download_outlined), label: Text('Release 获取')),
                    NavigationRailDestination(
                        icon: Icon(Icons.route_outlined), label: Text('加速线路')),
                    NavigationRailDestination(
                        icon: Icon(Icons.settings_outlined), label: Text('设置')),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(child: pages[index]),
              ],
            ),
          );
        }
        return Scaffold(
          body: pages[index],
          bottomNavigationBar: NavigationBar(
            selectedIndex: index,
            onDestinationSelected: onIndexChanged,
            destinations: const [
              NavigationDestination(
                  icon: Icon(Icons.cloud_download_outlined), label: 'Release 获取'),
              NavigationDestination(icon: Icon(Icons.route_outlined), label: '加速线路'),
              NavigationDestination(icon: Icon(Icons.settings_outlined), label: '设置'),
            ],
          ),
        );
      },
    );
  }
}
