import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';
import '../../shared/data/platform_actions.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/content_widgets.dart';
import '../auth/captcha_field.dart';
import '../profile/profile_repository.dart';
import '../profile/profile_widgets.dart';
import '../profile/site_account.dart';
import 'forum_drafts.dart';
import 'site_post_repository.dart';

class SitePostComposer extends ConsumerStatefulWidget {
  const SitePostComposer({
    super.key,
    this.board = ForumBoard.discussion,
    this.prepared,
    this.draftId,
    this.draftPage,
    this.localKey,
  });
  final ForumBoard board;
  final SitePostForm? prepared;
  final String? draftId, localKey;
  final int? draftPage;
  @override
  ConsumerState<SitePostComposer> createState() => _SitePostComposerState();
}

class _SitePostComposerState extends ConsumerState<SitePostComposer>
    with FormCaptcha<SitePostComposer> {
  final title = TextEditingController(), body = TextEditingController();
  SitePostForm? form;
  late SitePostForm? initialPrepared = widget.prepared;

  String? category, status;
  bool busy = true, uncertain = false, done = false;
  Timer? timer;
  late final owner = ref.read(profileProvider).asData?.value.owner ?? 'guest';
  late final keyName =
      widget.localKey ??
      '$owner:${widget.board.id}:post:${widget.draftId ?? ''}';
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() => busy = true);
    try {
      final repo = ref.read(sitePostProvider)!;
      final f =
          initialPrepared ??
          (widget.draftId != null
              ? await repo.restore(widget.draftId!, pageHint: widget.draftPage)
              : await repo.prepare(widget.board));
      initialPrepared = null;

      final draft = await ref.read(forumDraftsProvider).readDraft(keyName);
      if (!mounted) return;
      setState(() {
        form = f;
        code.clear();
        codeFailed = false;
        captcha = null;
        title.text = draft.title.isNotEmpty ? draft.title : f.title;
        body.text = draft.body.isNotEmpty ? draft.body : f.body;
        category = draft.category ?? f.category;
        busy = false;
      });
      if (f.captchaScript != null) await changeCode(() => repo.captcha(f));
    } catch (e) {
      if (mounted) {
        setState(() {
          status = e is CatalogFailure ? e.message : '表单读取失败，请重试';
          busy = false;
        });
      }
    }
  }

  Future<bool> saveLocal() async {
    if (done || ref.read(profileProvider).asData?.value.owner != owner) {
      return false;
    }
    try {
      await ref
          .read(forumDraftsProvider)
          .saveDraft(
            keyName,
            ForumDraft(
              title: title.text,
              body: body.text,
              category: category,
              boardId: form?.board.id ?? widget.board.id,
              operation: 'topic',
              pageUrl: widget.draftId,
            ),
          );
      return true;
    } catch (_) {
      if (mounted) setState(() => status = '本地草稿未保存，请保持本页并重试');
      return false;
    }
  }

  void changed() {
    timer?.cancel();
    timer = Timer(const Duration(milliseconds: 500), saveLocal);
  }

  Future<void> image() async {
    if (form == null || busy) return;
    try {
      final bytes = await ref.read(platformActionsProvider).pickImage();
      if (bytes == null) return;
      if (!mounted) return;
      setState(() => busy = true);
      final link = await ref.read(sitePostProvider)!.upload(form!, bytes);
      if (!mounted) return;
      body.text = '${body.text}\n[img]$link[/img]\n';
      if (await saveLocal() && context.mounted) {
        setState(() => status = '图片已上传，发布前可继续编辑');
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => status = e is CatalogFailure ? e.message : '图片未上传，请检查后重试',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> submit({bool siteSave = false, bool delete = false}) async {
    if (busy || codeBlocked || form == null || uncertain) return;
    if (delete && !await confirm(context, '删除站内草稿？', '删除后无法从网站草稿箱恢复。')) return;
    setState(() => busy = true);
    if (!await saveLocal()) {
      if (mounted) setState(() => busy = false);
      return;
    }
    try {
      final target = await ref
          .read(sitePostProvider)!
          .submit(
            form!,
            title.text,
            body.text,
            category,
            save: siteSave,
            delete: delete,
            captcha: code.text,
          );
      done = true;
      try {
        await ref.read(forumDraftsProvider).saveDraft(keyName, null);
      } catch (_) {
        if (mounted) inform(context, '网站已接收，本地草稿尚未清理');
      }
      if (!mounted) return;
      inform(
        context,
        delete
            ? '站内草稿已删除'
            : siteSave
            ? '已保存到站内草稿箱'
            : target == null
            ? '网站已接收，等待审核'
            : '已发布到网站',
      );
      if (target != null && !siteSave && !delete) {
        context.go('/post/javbus:post:${target.queryParameters['tid']}');
      } else {
        context.pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          status = e is CatalogFailure ? e.message : '提交未完成，草稿已保留';
          uncertain = e is SiteMutationFailure && e.uncertain;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    title.dispose();
    body.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(profileProvider).asData?.value.owner != owner) {
      return const PageFrame(
        title: '发帖',
        child: Center(child: StatusView(message: '账号状态已变化，请返回重新进入')),
      );
    }
    return PopScope(
      canPop: done || (!busy && title.text.isEmpty && body.text.isEmpty),
      onPopInvokedWithResult: (popped, _) async {
        if (popped || busy) return;
        if (!await saveLocal()) return;
        if (mounted) {
          setState(() => done = true);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) context.pop();
          });
        }
      },
      child: PageFrame(
        title: widget.draftId == null ? '${widget.board.label} · 发帖' : '编辑站内草稿',
        actions: [
          TextButton(
            onPressed: busy
                ? null
                : () async {
                    if ((form == null || await saveLocal()) &&
                        context.mounted) {
                      context.push('/me/drafts');
                    }
                  },
            child: const Text('草稿箱'),
          ),
          if (form?.canDelete == true)
            IconButton(
              tooltip: '删除站内草稿',
              onPressed: busy ? null : () => submit(delete: true),
              icon: const Icon(Icons.delete_outline),
            ),
        ],
        child: AccountRequired(
          child: busy && form == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    if (form == null)
                      StatusView(
                        message: status ?? '网站未开放发帖权限',
                        action: '重试',
                        onAction: load,
                      )
                    else ...[
                      TextField(
                        controller: title,
                        readOnly: busy,
                        maxLength: 80,
                        onChanged: (_) => changed(),
                        decoration: const InputDecoration(labelText: '标题'),
                      ),
                      if (form!.categories.isNotEmpty)
                        AppSelectField<String>(
                          value: form!.categories.containsKey(category)
                              ? category
                              : null,
                          decoration: const InputDecoration(labelText: '分类'),
                          options: [
                            for (final e in form!.categories.entries)
                              (e.key, e.value),
                          ],
                          onChanged: busy
                              ? null
                              : (v) {
                                  setState(() => category = v);
                                  changed();
                                },
                        ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: body,
                        readOnly: busy,
                        minLines: 10,
                        maxLines: null,
                        onChanged: (_) => changed(),
                        decoration: const InputDecoration(
                          hintText: '分享你的内容',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: busy || form!.upload == null
                              ? null
                              : image,
                          icon: const Icon(Icons.add_photo_alternate_outlined),
                          label: const Text('选择图片上传'),
                        ),
                      ),
                      if (form!.captchaScript != null)
                        codeField(
                          busy || uncertain || form!.used,
                          () => ref.read(sitePostProvider)!.captcha(form!),
                        ),
                      const SizedBox(height: 12),
                      if (status != null)
                        Text(status!, style: const TextStyle(fontSize: 12)),
                      if (uncertain)
                        TextButton(
                          onPressed: busy
                              ? null
                              : () async {
                                  if (await confirm(
                                    context,
                                    '已核对未提交？',
                                    '请先查看我的主题和站内草稿。仅确认未提交后，再重新读取表单。',
                                  )) {
                                    await ref
                                        .read(sitePostProvider)!
                                        .acknowledgeUnsent();
                                    if (mounted) {
                                      setState(() {
                                        uncertain = false;
                                        form = null;
                                      });
                                      await load();
                                    }
                                  }
                                },
                          child: const Text('核对结果后重新编辑'),
                        ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed:
                            busy || codeBlocked || form!.used || uncertain
                            ? null
                            : () => submit(),
                        child: Text(busy ? '正在提交…' : '发布到网站'),
                      ),
                      if (form!.canSave)
                        OutlinedButton(
                          onPressed:
                              busy || codeBlocked || form!.used || uncertain
                              ? null
                              : () => submit(siteSave: true),
                          child: const Text('保存到站内草稿箱'),
                        ),
                      if (form!.used && !uncertain)
                        TextButton(
                          onPressed: busy ? null : load,
                          child: const Text('重新读取表单'),
                        ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}
