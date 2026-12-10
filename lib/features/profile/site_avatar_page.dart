import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/platform_actions.dart';
import '../../shared/data/disk_cache.dart';
import '../forum/forum_images.dart';
import 'profile_repository.dart';
import 'profile_widgets.dart';
import 'site_account.dart';
import 'site_avatar_repository.dart';
import 'site_account_pages.dart';

class SiteAvatarPage extends ConsumerStatefulWidget {
  const SiteAvatarPage({super.key});
  @override
  ConsumerState<SiteAvatarPage> createState() => _SiteAvatarPageState();
}

class _SiteAvatarPageState extends ConsumerState<SiteAvatarPage> {
  AvatarUploadForm? form;
  Uint8List? image;
  String? error;
  bool loading = true, busy = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  late final owner = ref.read(profileProvider).asData?.value.owner;
  Future<void> load() async {
    setState(() => loading = true);
    try {
      final f = await prepareAvatar(ref.read(siteAccountProvider)!);
      if (mounted) {
        setState(() {
          form = f;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = e is CatalogFailure ? e.message : '头像表单读取失败');
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> pick() async {
    try {
      final bytes = await ref.read(platformActionsProvider).pickImage();
      if (mounted && bytes != null) setState(() => image = bytes);
    } catch (_) {
      if (mounted) inform(context, '无法读取图片，请选择不超过 16 MB 的图片');
    }
  }

  Future<void> save() async {
    if (image == null || form == null || busy) return;
    if (!await confirm(context, '更新头像？', '将使用当前预览替换网站头像。')) return;
    setState(() => busy = true);
    try {
      final variants = await ref
          .read(platformActionsProvider)
          .avatarVariants(image!);
      await sendAvatar(ref.read(siteAccountProvider)!, form!, variants);
      if (mounted) {
        final uid =
            ref.read(profileProvider).asData?.value.data['uid'] as String?;
        final avatar = uid == null
            ? null
            : ref.read(siteProfileProvider(uid)).asData?.value.avatar;
        if (avatar != null && owner != null) {
          await ref
              .read(diskCacheProvider)
              ?.removePrefix(
                privateImageKey(owner!, avatar.split('_avatar_').first),
              );
        }
        if (!mounted) return;
        if (uid != null) ref.invalidate(siteProfileProvider(uid));
        ref.invalidate(forumImageProvider);
        inform(context, '网站已接受头像，显示可能延迟');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = e is CatalogFailure ? e.message : '头像更新失败');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(profileProvider).asData?.value.owner != owner) {
      return const PageFrame(
        title: '头像',
        child: Center(child: Text('账号状态已变化，请返回重新进入')),
      );
    }
    return PageFrame(
      title: '修改头像',
      child: AccountRequired(
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  if (image != null)
                    Center(
                      child: ClipOval(
                        child: Image.memory(
                          image!,
                          width: 200,
                          height: 200,
                          fit: BoxFit.cover,
                          cacheWidth: 400,
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                  const Text('头像将居中裁剪'),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(error!),
                    ),
                  if (form == null || form!.used)
                    OutlinedButton(
                      onPressed: busy ? null : load,
                      child: const Text('重新读取头像表单'),
                    )
                  else ...[
                    TextButton.icon(
                      onPressed: busy ? null : pick,
                      icon: const Icon(FLucideIcons.image),
                      label: const Text('选择图片'),
                    ),
                    FButton(
                      onPress: busy || image == null ? null : save,
                      child: Text(busy ? '正在上传…' : '保存头像'),
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}
