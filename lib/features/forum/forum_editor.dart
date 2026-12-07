import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

export 'post_entry.dart' show checkPostAccess;

import '../../shared/data/forum_models.dart';
import '../../shared/widgets/content_widgets.dart';
import 'forum_drafts.dart';
import 'site_post_repository.dart';
import '../../shared/data/catalog.dart';
import '../../shared/data/platform_actions.dart';
import 'forum_write_repository.dart';
import 'javbus_forum_parser.dart';
import '../profile/profile_repository.dart';
import '../profile/profile_widgets.dart';

Future<String?> showReplyEditor(
  BuildContext context, {
  required String postId,
  String? parent,
  String? replyTo,
  String? draftKey,
}) async {
  final container = ProviderScope.containerOf(context);
  if (!postId.startsWith('javbus:post:')) {
    inform(context, '原目标暂不可用，草稿仍保留');
    return null;
  }
  {
    final draft = draftKey == null
        ? null
        : await container.read(forumDraftsProvider).readDraft(draftKey);
    if (!context.mounted) return null;
    final result = await showRemoteReplyEditor(
      context,
      target: ForumWriteTarget(
        postId: postId,
        kind: draft?.operation == null
            ? (parent == null ? ForumWriteKind.reply : ForumWriteKind.comment)
            : ForumWriteKind.values.byName(draft!.operation!),
        page: draft?.pageUrl == null
            ? JavbusForumParser.threadUri(postId)
            : Uri.parse(draft!.pageUrl!),
        pid: parent,
        replyTo: replyTo,
      ),
      draftKey: draftKey,
    );
    if (context.mounted && result != null) {
      inform(context, result.moderated ? '已提交，等待网站审核' : '已发布到网站');
    }
    return result?.pid;
  }
}

Future<ForumSubmitResult?> showRemoteReplyEditor(
  BuildContext context, {
  required ForumWriteTarget target,
  String? draftKey,
  ForumWriteForm? preparedForm,
}) => showModalBottomSheet<ForumSubmitResult>(
  context: context,
  useRootNavigator: true,
  useSafeArea: true,
  isScrollControlled: true,
  constraints: const BoxConstraints(maxWidth: 680),
  isDismissible: false,
  enableDrag: false,
  builder: (context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight:
            (MediaQuery.sizeOf(context).height -
                MediaQuery.viewInsetsOf(context).bottom -
                MediaQuery.paddingOf(context).top) *
            .94,
      ),
      child: ForumEditor(
        draftKey: draftKey,
        target: target,
        preparedForm: preparedForm,
      ),
    ),
  ),
);

class ForumEditor extends ConsumerStatefulWidget {
  const ForumEditor({
    super.key,
    this.draftKey,
    required this.target,
    this.preparedForm,
  });
  final String? draftKey;
  final ForumWriteTarget target;
  final ForumWriteForm? preparedForm;
  @override
  ConsumerState<ForumEditor> createState() => _ForumEditorState();
}

class _ForumEditorState extends ConsumerState<ForumEditor> {
  final body = TextEditingController();
  final captcha = TextEditingController(), answer = TextEditingController();
  ForumWriteForm? remoteForm;
  late ForumWriteForm? initialPrepared = widget.preparedForm;
  ForumPendingSubmission? pendingSubmission;
  Object? formError;
  bool draftLoaded = false;
  bool pendingChecked = false;
  late final repository = ref.read(forumDraftsProvider);
  late final owner =
      ref.read(profileProvider).asData?.value.owner ?? 'javbus:guest';
  late final keyName = widget.draftKey ?? widget.target.draftKey(owner);
  Timer? timer;
  bool loading = true, busy = false, finished = false;
  String status = '草稿自动保存在本机';
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _uploadImage() async {
    final target = widget.target;
    if (target.kind != ForumWriteKind.reply || busy) return;
    setState(() => busy = true);
    try {
      final bytes = await ref.read(platformActionsProvider).pickImage();
      if (bytes == null || !mounted) return;
      if (ref.read(profileProvider).asData?.value.owner != owner) {
        throw const CatalogFailure('账号状态已变化，请返回重新进入');
      }
      final repo = ref.read(sitePostProvider)!;
      final uri = Uri.parse('https://www.javbus.com/forum/forum.php').replace(
        queryParameters: {
          'mod': 'post',
          'action': 'reply',
          'tid': target.postId.split(':').last,
        },
      );
      final form = await repo.prepareReplyUpload(uri),
          link = await repo.upload(form, bytes);
      if (!mounted || ref.read(profileProvider).asData?.value.owner != owner) {
        return;
      }
      body.text = '${body.text}\n[img]$link[/img]\n';
      if (await _save() && context.mounted) setState(() => status = '图片已上传');
    } catch (e) {
      if (mounted) {
        setState(
          () => status = e is CatalogFailure ? e.message : '图片上传失败，正文已保留',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        loading = true;
        formError = null;
      });
    }
    try {
      if (!draftLoaded) {
        final draft = await repository.readDraft(keyName);
        if (!mounted) return;
        body.text = draft.body;
        draftLoaded = true;
        body.addListener(_changed);
      }
      {
        final writer = ref.read(forumWriteRepositoryProvider)!;
        pendingSubmission = await writer.pending(keyName);
        if (pendingSubmission == null) {
          remoteForm = initialPrepared ?? await writer.prepare(widget.target);
          initialPrepared = null;
          captcha.clear();
          answer.clear();
        }
      }
      if (!mounted) return;
      setState(() {
        loading = false;
        if (pendingSubmission != null) {
          status = '上次提交结果尚未确认，请先核对，草稿已保留';
        } else {
          status = '草稿自动保存在本机';
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          if (!draftLoaded) {
            status = '草稿读取失败，请重试';
          } else {
            loading = false;
            remoteForm = null;
            formError = e;
            status = e is ForumWriteFailure ? e.message : '站点表单未能加载，草稿已保留';
          }
        });
      }
    }
  }

  ForumDraft get draft => ForumDraft(
    postId: widget.target.postId,
    parent: widget.target.pid,
    replyTo: widget.target.replyTo,
    body: body.text,
    operation: widget.target.kind.name,
    pageUrl: JavbusForumParser.threadUri(
      widget.target.postId,
      page:
          int.tryParse(widget.target.page.queryParameters['page'] ?? '1') ?? 1,
    ).toString(),
  );
  void _changed() {
    timer?.cancel();
    timer = Timer(const Duration(milliseconds: 400), _save);
  }

  Future<bool> _save() async {
    try {
      await repository.saveDraft(keyName, draft);
      if (mounted) setState(() => status = '草稿已保存在本机');
      return true;
    } catch (_) {
      if (mounted) setState(() => status = '草稿未保存，请重试');
      return false;
    }
  }

  Future<void> _close() async {
    if (busy) return;
    timer?.cancel();
    try {
      if (draftLoaded) await repository.saveDraft(keyName, draft);
    } catch (_) {
      if (mounted) setState(() => status = '草稿保存失败，请重试后关闭');
      return;
    }
    finished = true;
    if (mounted) Navigator.pop(context);
  }

  Future<void> _submit() async {
    if (busy || owner != ref.read(profileProvider).asData?.value.owner) return;
    if (remoteForm == null && pendingSubmission == null) {
      await _load();
      return;
    }
    timer?.cancel();
    setState(() => busy = true);
    try {
      final writer = ref.read(forumWriteRepositoryProvider)!;
      await repository.saveDraft(keyName, draft);
      ForumSubmitResult? result;
      if (pendingSubmission != null) {
        result = await writer.reconcile(pendingSubmission!);
        if (result == null) {
          pendingChecked = true;
          if (mounted) {
            setState(() => status = '尚未确认提交结果，请先查看帖子；本页不会重复提交，草稿仍保留');
          }
          return;
        }
      } else {
        result = await writer.submit(
          remoteForm!,
          body.text,
          draftKey: keyName,
          captcha: captcha.text,
          answer: answer.text,
        );
      }
      finished = true;
      if (mounted) Navigator.pop(context, result);
    } catch (e) {
      final writer = ref.read(forumWriteRepositoryProvider)!;
      try {
        pendingSubmission = await writer.pending(keyName);
      } catch (_) {
        /* Keep the draft. */
      }
      if (remoteForm?.used == true) remoteForm = null;
      if (mounted) {
        setState(() {
          formError = e;
          status = e is ForumWriteFailure ? e.message : '提交未完成，草稿已保留';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _retryAfterCheck() async {
    final pending = pendingSubmission;
    if (pending == null || !pendingChecked || busy) return;
    if (!await confirm(
      context,
      '确认没有发布？',
      '尚未核对到站内结果，网站也可能仍在处理或审核。请先查看帖子，只有确认未发布后才重新编辑，避免重复内容。',
    )) {
      return;
    }
    setState(() => busy = true);
    try {
      await ref.read(forumWriteRepositoryProvider)!.discardPending(pending);
      pendingSubmission = null;
      pendingChecked = false;
      await _load();
    } catch (_) {
      if (mounted) setState(() => status = '提交记录未能更新，草稿已保留，请重试');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    if (!finished && draftLoaded) {
      unawaited(repository.saveDraft(keyName, draft).catchError((Object _) {}));
    }
    body.dispose();
    captcha.dispose();
    answer.dispose();
    super.dispose();
  }

  String get _publishLabel => busy
      ? (pendingSubmission == null ? '正在提交…' : '正在核对…')
      : pendingSubmission != null
      ? '核对提交结果'
      : remoteForm == null
      ? '重新加载提交表单'
      : switch (widget.target.kind) {
          ForumWriteKind.reply => '发布回复',
          ForumWriteKind.comment => '发布回复',
          ForumWriteKind.append => '发布追评',
        };

  List<Widget> _statusWidgets() => [
    if (status != '草稿自动保存在本机' && status != '草稿已保存在本机')
      Row(
        children: [
          Expanded(
            child: Text(
              status,
              style: TextStyle(
                fontSize: 11,
                color:
                    formError != null ||
                        status.contains('失败') ||
                        status.contains('未保存')
                    ? context.theme.colors.error
                    : context.theme.colors.mutedForeground,
              ),
            ),
          ),
          if (status.contains('失败') || status.contains('未保存'))
            TextButton(onPressed: busy ? null : _save, child: const Text('重试')),
        ],
      ),
    if (pendingSubmission != null && pendingChecked)
      TextButton(
        onPressed: busy ? null : _retryAfterCheck,
        child: const Text('确认未发布，重新编辑'),
      ),
  ];

  Widget _publishButton() => FButton(
    mainAxisSize: MainAxisSize.min,
    onPress: busy || loading ? null : _submit,
    child: Flexible(
      child: Text(
        _publishLabel,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 14),
      ),
    ),
  );

  Widget _footer({bool compact = false}) {
    final statusWidgets = _statusWidgets();
    return compact
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                IconButton(
                  tooltip: '关闭编辑',
                  onPressed: busy ? null : _close,
                  icon: const Icon(FLucideIcons.x),
                ),
                if (widget.target.kind == ForumWriteKind.reply)
                  IconButton(
                    tooltip: '选择图片上传',
                    onPressed: busy ? null : _uploadImage,
                    icon: const Icon(FLucideIcons.imagePlus, size: 21),
                  ),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: _publishButton(),
                  ),
                ),
              ],
            ),
          )
        : Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ...statusWidgets,
                if (statusWidgets.isNotEmpty) const SizedBox(height: 8),
                Row(
                  children: [
                    if (widget.target.kind == ForumWriteKind.reply)
                      IconButton(
                        tooltip: '选择图片上传',
                        onPressed: busy ? null : _uploadImage,
                        icon: const Icon(FLucideIcons.imagePlus, size: 21),
                      ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: _publishButton(),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
  }

  @override
  Widget build(BuildContext context) =>
      ref.watch(profileProvider).asData?.value.owner != owner
      ? SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('账号状态已变化，请关闭编辑器后重试'),
              ),
              TextButton(
                onPressed: busy ? null : _close,
                child: const Text('关闭编辑'),
              ),
            ],
          ),
        )
      : PopScope(
          canPop: finished,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _close();
          },
          child: SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxHeight < 280;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!compact)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                switch (widget.target.kind) {
                                  ForumWriteKind.reply => '写回复',
                                  ForumWriteKind.comment => '回复评论',
                                  ForumWriteKind.append => '写追评',
                                },
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: '关闭编辑',
                              onPressed: busy ? null : _close,
                              icon: const Icon(
                                FLucideIcons.x,
                                semanticLabel: '关闭编辑',
                              ),
                            ),
                          ],
                        ),
                      ),
                    Flexible(
                      fit: FlexFit.loose,
                      child: loading
                          ? SizedBox(
                              height: 120,
                              child: Center(
                                child: status.contains('失败')
                                    ? StatusView(
                                        message: status,
                                        action: '重试',
                                        onAction: _load,
                                      )
                                    : const CircularProgressIndicator(),
                              ),
                            )
                          : LayoutBuilder(
                              builder: (context, inputConstraints) =>
                                  SingleChildScrollView(
                                    padding: compact
                                        ? const EdgeInsets.fromLTRB(
                                            12,
                                            4,
                                            12,
                                            4,
                                          )
                                        : EdgeInsets.fromLTRB(20, 8, 20, 0),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (!compact)
                                          Text(
                                            '${widget.target.replyTo != null ? '回复 ${widget.target.replyTo}' : (widget.target.label ?? '当前主题')} · 发布到网站',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: context
                                                  .theme
                                                  .colors
                                                  .mutedForeground,
                                            ),
                                          ),
                                        if (!compact)
                                          const SizedBox(height: 12),
                                        FTextField(
                                          style: .delta(
                                            constraints: BoxConstraints(
                                              maxHeight: compact
                                                  ? math.max(
                                                      48,
                                                      inputConstraints
                                                              .maxHeight -
                                                          12,
                                                    )
                                                  : double.infinity,
                                            ),
                                          ),
                                          key: const ValueKey('reply-input'),
                                          control: .managed(controller: body),
                                          hint: '写下你的想法…',
                                          autofocus: pendingSubmission == null,
                                          minLines: 1,
                                          maxLines: compact ? 3 : 6,
                                          enabled:
                                              !busy &&
                                              pendingSubmission == null,
                                          textInputAction:
                                              TextInputAction.newline,
                                        ),
                                        if (compact) ..._statusWidgets(),
                                        SizedBox(height: compact ? 4 : 8),
                                        if (remoteForm?.captcha != null) ...[
                                          const SizedBox(height: 16),
                                          Image.memory(
                                            remoteForm!.captcha!,
                                            height: 60,
                                            excludeFromSemantics: true,
                                          ),
                                          FTextField(
                                            label: const Text('验证码'),
                                            control: .managed(
                                              controller: captcha,
                                            ),
                                            enabled: !busy,
                                          ),
                                          TextButton(
                                            onPressed: busy
                                                ? null
                                                : () {
                                                    captcha.clear();
                                                    _load();
                                                  },
                                            child: const Text('换一张验证码'),
                                          ),
                                        ],
                                        if (remoteForm?.question != null) ...[
                                          const SizedBox(height: 16),
                                          Text(remoteForm!.question!),
                                          FTextField(
                                            label: const Text('验证问答'),
                                            control: .managed(
                                              controller: answer,
                                            ),
                                            enabled: !busy,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                            ),
                    ),
                    _footer(compact: compact),
                  ],
                );
              },
            ),
          ),
        );
}
