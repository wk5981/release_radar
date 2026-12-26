import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/download_task.dart';
import '../models/release_info.dart';
import '../services/download_service.dart';
import '../services/github_service.dart';
import '../services/mirror_service.dart';
import '../services/platform_info.dart';
import '../services/settings_service.dart';

const _examples = [
  'ollama/ollama',
  'flutter/flutter',
  'Comfy-Org/ComfyUI',
  'clash-verge-rev/clash-verge-rev',
];

class HomePage extends StatefulWidget {
  const HomePage({
    Key? key,
    required this.target,
    required this.settings,
    required this.mirrors,
    required this.github,
    required this.downloads,
  }) : super(key: key);

  final TargetInfo target;
  final SettingsService settings;
  final MirrorService mirrors;
  final GitHubService github;
  final DownloadService downloads;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _controller = TextEditingController(text: 'ollama/ollama');
  final _tasks = <String, DownloadTask>{};

  ReleaseResult? _result;
  bool _loading = false;
  String? _error;
  String _probeStatus = '';
  bool _probing = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search([String? input]) async {
    final text = (input ?? _controller.text).trim();
    final slug = RepoSlug.parse(text);
    if (slug == null) {
      _show('请输入 owner/repo 或完整的 GitHub 仓库地址');
      return;
    }
    _controller.text = slug.fullName;
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
      _result = null;
    });
    try {
      final result = await widget.github.fetchReleases(slug);
      await widget.settings.addRecentRepo(slug.fullName);
      if (!mounted) return;
      setState(() => _result = result);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _startDownload(RepoSlug slug, ReleaseAsset asset) async {
    final task = DownloadTask(
      id: '${slug.fullName}#${asset.id}',
      slug: slug,
      asset: asset,
      createdAt: DateTime.now(),
    );
    setState(() {
      _tasks[task.id] = task;
      _probing = true;
      _probeStatus = '正在测速选择最快线路…';
    });

    var preferred = widget.mirrors.rankedDownloadRoutes().first;
    if (widget.settings.autoProbe) {
      final probes = await widget.mirrors.probeDownloadRoutes(
        asset.downloadUrl,
        onProbe: (p) {
          if (mounted && p.status) {
            setState(() => _probeStatus =
                '已测 ${p.route.name}: ${p.speedText} / ${p.latencyText}');
          }
        },
      );
      final fastest = probes.where((p) => p.status).toList();
      if (fastest.isNotEmpty) preferred = fastest.first.route;
      if (!mounted) return;
      setState(() => _probing = false);
    } else {
      if (!mounted) return;
      setState(() => _probing = false);
    }

    widget.downloads.clearCancel(task.id);
    final result = await widget.downloads.start(
      task: task,
      preferredRoute: preferred,
      onProgress: (updated) {
        if (mounted) setState(() => _tasks[task.id] = updated);
      },
    );

    if (!mounted) return;
    final finished = task.copyWith(
      status: result.status,
      receivedBytes: task.asset.size,
      totalBytes: task.asset.size,
      routeName: result.routeName,
      savePath: result.path,
      error: result.error,
      clearError: result.error == null,
      verified: result.verified,
    );
    setState(() => _tasks[task.id] = finished);

    switch (result.status) {
      case DownloadStatus.downloading:
        break;
      case DownloadStatus.done:
        _show(result.verified
            ? '下载完成且 SHA-256 校验通过：${result.path}'
            : '下载完成：${result.path}（可自行核对哈希）');
        break;
      case DownloadStatus.openedInBrowser:
        _show('已通过「${result.routeName}」唤起浏览器下载（支持浏览器原生断点续传）');
        break;
      case DownloadStatus.paused:
        _show('已暂停，未完成部分已保留，可继续断点续传');
        break;
      case DownloadStatus.failed:
        _show('下载失败：${result.error}', isError: true);
        break;
      case DownloadStatus.queued:
        break;
    }
  }

  Future<void> _resume(DownloadTask task) => _startDownload(task.slug, task.asset);

  Future<void> _copyLink(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    _show('加速链接已复制：$url');
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      _show('无法打开链接：$url', isError: true);
    }
  }

  void _show(String text, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(text),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
      ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 40),
            children: [
              Row(children: [
                Icon(Icons.radar, color: theme.colorScheme.primary, size: 28),
                const SizedBox(width: 10),
                Text('Release Radar', style: theme.textTheme.headlineSmall),
                const Spacer(),
                Chip(
                  avatar: const Icon(Icons.devices, size: 16),
                  label: Text(widget.target.label),
                ),
              ]),
              const SizedBox(height: 6),
              Text(
                '快捷查找 GitHub Release 并自动调度公共加速线路下载',
                style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 20),
              _buildSearchBar(theme),
              const SizedBox(height: 12),
              _buildExamples(),
              if (kIsWeb) ...[const SizedBox(height: 12), _buildWebNotice(theme)],
              const SizedBox(height: 16),
              if (_probing) const LinearProgressIndicator(),
              if (_probing && _probeStatus.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(_probeStatus, style: theme.textTheme.bodySmall),
                ),
              if (_loading) ...[
                const SizedBox(height: 40),
                const Center(child: CircularProgressIndicator()),
              ],
              if (_error != null) ...[
                const SizedBox(height: 16),
                Card(
                  color: theme.colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(_error!, style: TextStyle(color: theme.colorScheme.onErrorContainer)),
                  ),
                ),
              ],
              if (_result != null) ...[
                const SizedBox(height: 16),
                _buildResultBanner(theme, _result!),
                const SizedBox(height: 12),
                ..._buildReleaseCards(theme, _result!),
              ],
              if (_tasks.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text('下载任务', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                ..._tasks.values.map((t) => _buildTaskCard(theme, t)),
              ],
              const SizedBox(height: 24),
              _buildSafetyNotice(theme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchBar(ThemeData theme) => Row(
        children: [
          Expanded(
            child: TextField(
              controller: _controller,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                labelText: 'GitHub 仓库',
                hintText: 'owner/repo 或 https://github.com/owner/repo',
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.clear),
                  onPressed: () => _controller.clear(),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          ElevatedButton.icon(
            onPressed: _loading ? null : () => _search(),
            icon: const Icon(Icons.cloud_download_outlined),
            label: const Text('获取 Release'),
            style: ElevatedButton.styleFrom(
              minimumSize: const Size(0, 56),
              padding: const EdgeInsets.symmetric(horizontal: 18),
            ),
          ),
        ],
      );

  Widget _buildExamples() => Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          ..._examples.map((e) => ActionChip(
                label: Text(e, style: const TextStyle(fontSize: 12)),
                onPressed: () => _search(e),
              )),
          ...widget.settings.recentRepos
              .where((r) => !_examples.contains(r))
              .map((r) => ChoiceChip(
                    label: Text(r, style: const TextStyle(fontSize: 12)),
                    selected: false,
                    onSelected: (_) => _search(r),
                  )),
        ],
      );

  Widget _buildWebNotice(ThemeData theme) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: theme.colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            const Icon(Icons.info_outline, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Web 端受浏览器沙箱限制，不直接落盘：点击下载将唤起加速后的直链，由浏览器下载管理器接管（支持断点续传）。',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      );

  Widget _buildResultBanner(ThemeData theme, ReleaseResult result) {
    final quota = result.rateLimitRemaining == null
        ? ''
        : ' · API 剩余配额 ${result.rateLimitRemaining}';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceVariant.withOpacity(0.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.check_circle_outline, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${result.releases.length} 个版本 · 来源：${result.sourceRoute}$quota',
              style: theme.textTheme.bodySmall,
            ),
          ),
          if (result.fromCache)
            TextButton(
              onPressed: () => _search(),
              child: const Text('强制刷新'),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildReleaseCards(ThemeData theme, ReleaseResult result) {
    final releases = widget.settings.includePrerelease
        ? result.releases
        : result.releases.where((r) => !r.isPrerelease).toList();
    if (releases.isEmpty) {
      return [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(result.notice ?? '没有找到正式发布的 Release（可在设置中开启预版本）'),
          ),
        ),
      ];
    }
    final slug = RepoSlug.parse(_controller.text)!;
    return [
      if (result.notice != null)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Text(result.notice!),
          ),
        ),
      ...releases.asMap().entries.map((entry) {
        final release = entry.value;
        final sorted = release.sortedAssetsFor(widget.target.kind, widget.target.arch);
        return Card(
          key: ValueKey(release.id),
          child: ExpansionTile(
            initiallyExpanded: entry.key == 0,
            title: Row(
              children: [
                Flexible(
                  child: Text(
                    release.name.isNotEmpty ? release.name : release.tagName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (release.isPrerelease) ...[
                  const SizedBox(width: 8),
                  const Chip(label: Text('预发布'), visualDensity: VisualDensity.compact),
                ],
              ],
            ),
            subtitle: Text(
              '${release.tagName} · ${release.author} · ${release.assets.length} 个附件'
              '${release.publishedAt == null ? '' : ' · ${_formatDate(release.publishedAt!)}'}',
              style: theme.textTheme.bodySmall,
            ),
            children: [
              if (release.body.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      release.body.trim(),
                      maxLines: 6,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ),
                ),
              if (sorted.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('该版本没有可下载附件'),
                ),
              ...sorted.map((asset) {
                final score = release.platformScore(asset, widget.target.kind, widget.target.arch);
                return _buildAssetTile(theme, slug, asset, recommended: score >= 50);
              }),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => _openUrl(release.htmlUrl),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('在 GitHub 打开发布页'),
                ),
              ),
            ],
          ),
        );
      }),
    ];
  }

  Widget _buildAssetTile(
      ThemeData theme, RepoSlug slug, ReleaseAsset asset, {required bool recommended}) {
    final task = _tasks['${slug.fullName}#${asset.id}'];
    final busy = task != null &&
        (task.status == DownloadStatus.downloading || task.status == DownloadStatus.queued);
    return ListTile(
      dense: true,
      leading: Icon(
        recommended ? Icons.star_rounded : Icons.description_outlined,
        color: recommended ? Colors.amber : null,
        size: 20,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              asset.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
          if (recommended)
            const Padding(
              padding: EdgeInsets.only(left: 6),
              child: Chip(
                label: Text('推荐', style: TextStyle(fontSize: 10)),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
              ),
            ),
          if (asset.expectedSha256 != null)
            const Padding(
              padding: EdgeInsets.only(left: 4),
              child: Tooltip(
                message: 'GitHub 提供 SHA-256，下载后自动校验',
                child: Icon(Icons.verified_user_outlined, size: 14),
              ),
            ),
        ],
      ),
      subtitle: Text(
        '${asset.sizeText} · ${asset.downloadCount} 次下载',
        style: theme.textTheme.bodySmall,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: '复制加速链接',
            icon: const Icon(Icons.link, size: 18),
            onPressed: () {
              final routes = widget.mirrors.rankedDownloadRoutes();
              final route = routes.firstWhere(
                (r) => !r.isDirect,
                orElse: () => routes.first,
              );
              _copyLink(route.rewrite(asset.downloadUrl));
            },
          ),
          OutlinedButton(
            onPressed: busy ? null : () => _startDownload(slug, asset),
            child: Text(busy ? '下载中' : '加速下载'),
          ),
        ],
      ),
    );
  }

  Widget _buildTaskCard(ThemeData theme, DownloadTask task) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      task.asset.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Text(_statusLabel(task.status), style: theme.textTheme.bodySmall),
                ],
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(value: task.totalBytes > 0 ? task.progress : null),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${_formatBytes(task.receivedBytes)} / ${_formatBytes(task.totalBytes)}'
                      '${task.speedBytesPerSec > 0 ? ' · ${_formatBytes(task.speedBytesPerSec.toInt())}/s' : ''}'
                      '${task.routeName.isNotEmpty ? ' · ${task.routeName}' : ''}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  if (task.status == DownloadStatus.downloading)
                    IconButton(
                      tooltip: '暂停',
                      icon: const Icon(Icons.pause_circle_outline),
                      onPressed: () {
                        widget.downloads.cancel(task.id);
                        setState(() => _tasks[task.id] =
                            task.copyWith(status: DownloadStatus.paused));
                      },
                    ),
                  if (task.status == DownloadStatus.paused ||
                      task.status == DownloadStatus.failed)
                    IconButton(
                      tooltip: '继续 / 重试',
                      icon: const Icon(Icons.play_circle_outline),
                      onPressed: () => _resume(task),
                    ),
                ],
              ),
              if (task.error != null)
                Text(task.error!, style: TextStyle(color: theme.colorScheme.error, fontSize: 12)),
              if (task.savePath.isNotEmpty && task.status == DownloadStatus.done)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        task.savePath,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    if (task.verified)
                      const Icon(Icons.verified, size: 16, color: Colors.green),
                  ],
                ),
            ],
          ),
        ),
      );

  Widget _buildSafetyNotice(ThemeData theme) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: theme.dividerColor),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.security_outlined, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '安全提示：公共加速线路属于第三方服务，可看到传输内容且随时可能失效。'
                '请仅用于公开 Release 的非敏感文件；对安装包务必核对官方 SHA-256。'
                '私有仓库请在设置中配置 Token，且仅使用「官方直连」或自托管代理。',
                style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      );

  static String _statusLabel(DownloadStatus status) {
    switch (status) {
      case DownloadStatus.queued:
        return '排队中';
      case DownloadStatus.downloading:
        return '下载中';
      case DownloadStatus.paused:
        return '已暂停';
      case DownloadStatus.done:
        return '已完成';
      case DownloadStatus.failed:
        return '失败';
      case DownloadStatus.openedInBrowser:
        return '已唤起浏览器';
    }
  }

  static String _formatDate(DateTime date) {
    final local = date.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    var v = bytes.toDouble();
    var i = 0;
    while (v >= 1024 && i < units.length - 1) {
      v /= 1024;
      i++;
    }
    return '${v.toStringAsFixed(i == 0 ? 0 : 1)} ${units[i]}';
  }
}
