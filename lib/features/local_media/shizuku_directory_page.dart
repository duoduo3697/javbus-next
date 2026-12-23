import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/pull_refresh.dart';
import 'local_media_repository.dart';

class ShizukuDirectoryPage extends ConsumerStatefulWidget {
  const ShizukuDirectoryPage({super.key});
  @override
  ConsumerState<ShizukuDirectoryPage> createState() =>
      _ShizukuDirectoryPageState();
}

class _ShizukuDirectoryPageState extends ConsumerState<ShizukuDirectoryPage> {
  late final platform = ref.read(localMediaPlatformProvider);
  String? storage, path, error;
  bool busy = false, running = false, authorized = false;
  int? next;
  final folders = <({String name, String path})>[];
  final scroll = ScrollController();
  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is PlatformException
              ? e.message ?? '无法连接 Shizuku，请重试'
              : '目录读取未完成，请重试',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _check() => _run(() async {
    final state = await platform.shizukuStatus();
    if (!mounted) return;
    setState(() {
      running = state.running;
      authorized = state.authorized;
      storage = state.storage;
    });
    if (state.authorized) await _read(path ?? '${state.storage}/Android/data');
  });
  Future<void> _connect() => _run(() async {
    await platform.requestShizuku();
    final state = await platform.shizukuStatus();
    if (!mounted) return;
    setState(() {
      running = state.running;
      authorized = state.authorized;
      storage = state.storage;
    });
    if (!state.authorized) {
      throw PlatformException(code: 'denied', message: '未获得 Shizuku 授权，请重试');
    }
    await _read(path ?? '${state.storage}/Android/data');
  });
  Future<void> _read(String target, {bool more = false}) async {
    final result = await platform.shizukuFolders(
      target,
      offset: more ? next! : 0,
    );
    if (!mounted) return;
    if (more && result.next != null && result.next! <= next!) {
      throw StateError('目录分页未推进');
    }
    setState(() {
      path = target;
      if (!more) folders.clear();
      final seen = folders.map((f) => f.path).toSet();
      folders.addAll(result.folders.where((f) => seen.add(f.path)));
      next = result.next;
    });
    if (!more && scroll.hasClients) scroll.jumpTo(0);
  }

  bool get selectable =>
      path != null &&
      storage != null &&
      !{
        storage,
        '$storage/Android',
        '$storage/Android/data',
        '$storage/Android/obb',
      }.contains(path);
  Future<void> _select() => _run(() async {
    final directory = await platform.authorizeShizukuDirectory(path!);
    if (mounted) Navigator.pop(context, directory);
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Shizuku 目录')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: PullRefresh(
          onRefresh: _check,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            controller: scroll,
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                '只读访问选定目录，视频保留原位置。需要先启动 Shizuku 并允许 JNext 访问；设备重启后需重新启动服务。',
              ),
              const SizedBox(height: 16),
              Text(
                authorized
                    ? 'Shizuku 已授权'
                    : running
                    ? 'Shizuku 已运行，等待授权'
                    : '尚未连接 Shizuku，请确认服务已启动后下拉重新检查',
              ),
              if (busy)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: ListProgress.linear(),
                ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(error!),
                ),
              if (!authorized) ...[
                const SizedBox(height: 16),
                FButton(
                  onPress: busy ? null : _connect,
                  child: const Text('连接并授权'),
                ),
                const SizedBox(height: 12),
                FButton(
                  variant: .outline,
                  onPress: busy ? null : () => _run(platform.openShizuku),
                  child: const Text('打开 Shizuku'),
                ),
              ] else ...[
                const SizedBox(height: 16),
                FButton(
                  variant: .outline,
                  onPress: busy
                      ? null
                      : () => _run(
                          () => _read(
                            '$storage/Android/data/com.xunlei.downloadprovider/files/ThunderDownload',
                          ),
                        ),
                  child: const Text('前往迅雷下载目录'),
                ),
                const SizedBox(height: 16),
                if (path != null) Text(path!),
                if (path != null && path != storage)
                  ListTile(
                    leading: const Icon(FLucideIcons.folderUp),
                    title: const Text('上一级'),
                    onTap: busy
                        ? null
                        : () => _run(
                            () => _read(
                              path!.substring(0, path!.lastIndexOf('/')),
                            ),
                          ),
                  ),
                for (final folder in folders)
                  ListTile(
                    leading: const Icon(FLucideIcons.folder),
                    title: Text(folder.name),
                    onTap: busy ? null : () => _run(() => _read(folder.path)),
                  ),
                if (path != null && folders.isEmpty && !busy && error == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text('没有子目录，可以使用当前目录。'),
                  ),
                if (next != null)
                  FButton(
                    variant: .outline,
                    onPress: busy
                        ? null
                        : () => _run(() => _read(path!, more: true)),
                    child: const Text('加载更多目录'),
                  ),
                const SizedBox(height: 16),
                FButton(
                  onPress: busy || !selectable ? null : _select,
                  child: const Text('使用此目录'),
                ),
                if (!selectable)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text('请选择一个具体目录。'),
                  ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
