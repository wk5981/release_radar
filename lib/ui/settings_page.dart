import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/settings_service.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({Key? key, required this.settings}) : super(key: key);

  final SettingsService settings;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _token;
  late final TextEditingController _saveDir;

  @override
  void initState() {
    super.initState();
    _token = TextEditingController(text: widget.settings.token);
    _saveDir = TextEditingController(text: widget.settings.saveDir);
  }

  @override
  void dispose() {
    _token.dispose();
    _saveDir.dispose();
    super.dispose();
  }

  void _show(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedBuilder(
      animation: widget.settings,
      builder: (context, _) => SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 40),
              children: [
                Row(
                  children: [
                    Icon(Icons.settings_outlined, color: theme.colorScheme.primary, size: 28),
                    const SizedBox(width: 10),
                    Text('设置', style: theme.textTheme.headlineSmall),
                  ],
                ),
                const SizedBox(height: 20),
                Text('GitHub 访问', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _token,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'Personal Access Token（可选）',
                            hintText: 'ghp_xxx，仅授予 public_repo 只读权限即可',
                            helperText: '仅保存在本机；为避免泄露，Token 只随「官方直连」发送，不会传给公共代理',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: OutlinedButton(
                            onPressed: () async {
                              await widget.settings.setToken(_token.text);
                              _show(_token.text.trim().isEmpty ? '已清除 Token' : 'Token 已保存');
                            },
                            child: const Text('保存 Token'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text('下载与线路策略', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Card(
                  child: Column(
                    children: [
                      SwitchListTile(
                        title: const Text('下载前自动并发测速'),
                        subtitle: const Text('针对目标资产拉取 256 KB 样本，选出最快线路；关闭则按上次评分直接下载'),
                        value: widget.settings.autoProbe,
                        onChanged: widget.settings.setAutoProbe,
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: const Text('显示预发布版本'),
                        subtitle: const Text('包含 prerelease / alpha / beta 版本'),
                        value: widget.settings.includePrerelease,
                        onChanged: widget.settings.setIncludePrerelease,
                      ),
                      if (!kIsWeb) ...[
                        const Divider(height: 1),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              TextField(
                                controller: _saveDir,
                                decoration: const InputDecoration(
                                  labelText: '下载保存目录（留空则使用系统「下载」目录）',
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Align(
                                alignment: Alignment.centerRight,
                                child: OutlinedButton(
                                  onPressed: () async {
                                    await widget.settings.setSaveDir(_saveDir.text.trim());
                                    _show('保存目录已更新');
                                  },
                                  child: const Text('保存目录'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text('平台能力说明', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      '• Windows / macOS / Android：支持断点续传、自动故障切换、SHA-256 校验与本地落盘。\n'
                      '• Web：浏览器不允许自由写盘，改为把加速直链交给浏览器下载管理器，由浏览器接管续传。\n'
                      '• 未认证 GitHub API 限额为 60 次/小时/IP；启用 5 分钟本地缓存与可选 Token 可显著缓解限流。\n'
                      '• 公共加速线路仅适用于公开资源，请勿通过第三方代理下载敏感或私有文件。',
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.6),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
