import 'dart:ffi';
import 'dart:io';

/// 原生平台（Windows / macOS / Linux / Android / iOS）的 CPU 架构探测。
Future<String> detectCpuArch() async {
  try {
    if (Platform.isWindows) {
      final env = Platform.environment['PROCESSOR_ARCHITECTURE']?.toLowerCase() ?? '';
      if (env.contains('arm64') || env.contains('aarch64')) return 'arm64';
      if (env.contains('amd64') || env.contains('x86_64')) return 'x64';
      return sizeOf<IntPtr>() == 8 ? 'x64' : 'x86';
    }
    if (Platform.isMacOS || Platform.isIOS) {
      // 兼顾 Rosetta 2：即使 Dart 进程是 x64，也优先读取硬件是否支持 arm64。
      if (Platform.isMacOS) {
        final result = await Process.run('sysctl', ['-n', 'hw.optional.arm64']);
        if (result.exitCode == 0 && result.stdout.toString().trim() == '1') {
          return 'arm64';
        }
      }
      return sizeOf<IntPtr>() == 8 ? 'x64' : 'arm64';
    }
    final result = await Process.run('uname', ['-m']);
    if (result.exitCode == 0) {
      final value = result.stdout.toString().trim().toLowerCase();
      if (value.isNotEmpty) return value;
    }
  } catch (_) {
    // Android 等受限环境可能不允许执行外部命令，退回到指针宽度判断
  }
  return sizeOf<IntPtr>() == 8 ? 'x64' : 'arm32';
}
