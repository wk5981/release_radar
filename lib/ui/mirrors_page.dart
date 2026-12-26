import 'package:flutter/material.dart';

import '../models/mirror_route.dart';
import '../services/mirror_service.dart';
import '../services/settings_service.dart';

class MirrorsPage extends StatefulWidget {
  const MirrorsPage({Key? key, required this.mirrors, required this.settings})
      : super(key: key);

  final MirrorService mirrors;
  final SettingsService settings;

  @override
  State<MirrorsPage> createState() => _MirrorsPageState();
}

class _MirrorsPageState extends State<MirrorsPage> {
  bool _probing = false;
  final _nameController = TextEditingController();
  final _prefixController = TextEditingController();
  final _noteController = TextEditingController();

  @override
  void dispose() {
    _nameController.dispose();
    _prefixController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _probe() async {
    setState(() => _probing = true);
    await widget.mirrors.probeApiRoutes();
    if (mounted) setState(() => _probing = false);
  }

  Future<void> _addCustom() async {
    final name = _nameController.text.trim();
    var prefix = _prefixController.text.trim().replaceAll(RegExp(r'/+$'), '');
    if (name.isEmpty || prefix.isEmpty) {
      _show('请填写线路名称与前缀地址');
      return;
    }
    if (!prefix.startsWith('https://') && !prefix.startsWith('http://')) {
      _show('前缀地址需以 https:// 开头');
      return;
    }
    final route = MirrorRoute(
      id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      prefix: prefix,
      region: '自建/自定义',
      builtIn: false,
      note: _noteController.text.trim(),
    );
    await widget.settings.addCustomMirror(route);
    if (!mounted) return;
    _nameController.clear();
    _prefixController.clear();
    _noteController.clear();
    FocusScope.of(context).unfocus();
    _show('已添加自定义线路：$name');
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
    final routes = widget.mirrors.routes;
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 40),
            children: [
              Row(
                children: [
                  Icon(Icons.route_outlined, color: theme.colorScheme.primary, size: 28),
                  const SizedBox(width: 10),
                  Text('公共加速线路', style: theme.textTheme.headlineSmall),
                  const Spacer(),
                  ElevatedButton.icon(
                    onPressed: _probing ? null : _probe,
                    icon: _probing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.speed),
                    label: Text(_probing ? '测速中' : '一键测速'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '公共线路由第三方维护，随时可能失效。点击下载时会针对目标资产并发测速，'
                '自动选出最快线路，并在传输中断时按评分顺序续传切换。',
                style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              ...routes.map((route) => _buildRouteCard(theme, route)),
              const SizedBox(height: 20),
              Text('添加自定义 / 自托管线路', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    children: [
                      TextField(
                        controller: _nameController,
                        decoration: const InputDecoration(
                          labelText: '线路名称',
                          hintText: '例如：我的 Cloudflare Worker',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _prefixController,
                        decoration: const InputDecoration(
                          labelText: '代理前缀',
                          hintText: 'https://your-proxy.example.com',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _noteController,
                        decoration: const InputDecoration(
                          labelText: '备注（可选）',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerRight,
                        child: OutlinedButton(
                          onPressed: _addCustom,
                          child: const Text('添加线路'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRouteCard(ThemeData theme, MirrorRoute route) {
    final probe = widget.mirrors.apiProbe(route.id);
    final cooling = widget.mirrors.isCoolingDown(route.id);
    final cooldownEnd = widget.mirrors.cooldownEnd(route.id);
    final remaining = cooldownEnd == null
        ? ''
        : ' · 冷却至 ${cooldownEnd.toLocal().hour.toString().padLeft(2, '0')}:'
            '${cooldownEnd.toLocal().minute.toString().padLeft(2, '0')}';
    return Card(
      child: ListTile(
        leading: Icon(
          route.isDirect
              ? Icons.public
              : (probe?.status == true ? Icons.check_circle : Icons.cloud_queue),
          color: route.isDirect
              ? theme.colorScheme.primary
              : (probe?.status == true ? Colors.green : null),
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(route.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(width: 6),
            if (route.isDirect)
              const Chip(label: Text('基准'), visualDensity: VisualDensity.compact),
            if (cooling)
              const Chip(
                label: Text('冷却中', style: TextStyle(fontSize: 11)),
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              route.prefix ?? 'https://github.com（不经第三方）',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
            Text(
              '${route.region}${route.note.isEmpty ? '' : ' · ${route.note}'}'
              '${probe == null ? '' : ' · 延迟 ${probe.latencyText}'}'
              '${probe?.error == null ? '' : ' · ${probe!.error}'}$remaining',
              maxLines: 2,
              style: theme.textTheme.bodySmall?.copyWith(
                  color: probe?.status == false ? theme.colorScheme.error : null),
            ),
          ],
        ),
        trailing: route.builtIn
            ? null
            : IconButton(
                tooltip: '删除线路',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  await widget.settings.removeCustomMirror(route.id);
                  widget.mirrors.clearCooldown(route.id);
                  if (mounted) _show('已删除：${route.name}');
                },
              ),
      ),
    );
  }
}
