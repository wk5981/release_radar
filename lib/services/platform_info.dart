import 'package:flutter/foundation.dart';

import '../models/release_info.dart';

import 'architecture_io.dart' if (dart.library.html) 'architecture_web.dart';

@immutable
class TargetInfo {
  const TargetInfo({required this.kind, required this.arch, required this.label});

  final TargetPlatformKind kind;
  final String arch;
  final String label;
}

Future<TargetInfo> detectTargetInfo() async {
  final arch = await detectCpuArch();
  if (kIsWeb) {
    return const TargetInfo(
      kind: TargetPlatformKind.web,
      arch: '',
      label: 'Web 浏览器',
    );
  }
  switch (defaultTargetPlatform) {
    case TargetPlatform.windows:
      return TargetInfo(
        kind: TargetPlatformKind.windows,
        arch: arch,
        label: 'Windows $arch',
      );
    case TargetPlatform.macOS:
      return TargetInfo(
        kind: TargetPlatformKind.macos,
        arch: arch,
        label: 'macOS $arch',
      );
    case TargetPlatform.android:
      return TargetInfo(
        kind: TargetPlatformKind.android,
        arch: arch,
        label: 'Android $arch',
      );
    case TargetPlatform.iOS:
      return TargetInfo(kind: TargetPlatformKind.other, arch: arch, label: 'iOS');
    case TargetPlatform.linux:
      return TargetInfo(kind: TargetPlatformKind.other, arch: arch, label: 'Linux $arch');
    default:
      return TargetInfo(kind: TargetPlatformKind.other, arch: arch, label: arch);
  }
}
