import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

enum ForumWriteKind { reply, comment, append }

class ForumWriteTarget {
  const ForumWriteTarget({
    required this.postId,
    required this.kind,
    required this.page,
    this.pid,
    this.replyTo,
    this.label,
  });
  final String postId;
  final ForumWriteKind kind;
  final Uri page;
  final String? pid, replyTo;
  final String? label;
  String draftKey(String owner) =>
      '$owner:$postId:${kind.name}:${pid ?? ''}:${replyTo ?? ''}';
  Map<String, Object?> toJson() => {
    'postId': postId,
    'kind': kind.name,
    'page': page.toString(),
    'pid': pid,
    'replyTo': replyTo,
    'label': label,
  };
  factory ForumWriteTarget.fromJson(Map<String, dynamic> v) => ForumWriteTarget(
    postId: v['postId'] as String,
    kind: ForumWriteKind.values.byName(v['kind'] as String),
    page: Uri.parse(v['page'] as String),
    pid: v['pid'] as String?,
    replyTo: v['replyTo'] as String?,
    label: v['label'] as String?,
  );
}

/// Dynamic form fields and captcha bytes are memory-only and single use.
class ForumWriteForm {
  ForumWriteForm({
    required this.owner,
    required this.target,
    required this.page,
    required this.action,
    required this.fields,
    this.captchaScript,
    this.captcha,
    this.question,
    this.questionField,
    this.maxLength,
    this.minLength = 1,
  });
  final String owner;
  final ForumWriteTarget target;
  final Uri page, action;
  final Map<String, String> fields;
  final Uri? captchaScript;
  final Uint8List? captcha;
  final String? question, questionField;
  final int? maxLength;
  final int minLength;
  bool used = false;
  int? sessionRevision;
  ForumWriteForm withCaptcha(Uint8List data) => ForumWriteForm(
    owner: owner,
    target: target,
    page: page,
    action: action,
    fields: fields,
    captchaScript: captchaScript,
    captcha: data,
    question: question,
    questionField: questionField,
    maxLength: maxLength,
    minLength: minLength,
  )..sessionRevision = sessionRevision;
}

/// A recovery receipt contains only the user's own text and stable read targets.
/// No formhash, captcha, cookies or notification tokens are persisted.
class ForumPendingSubmission {
  const ForumPendingSubmission({
    required this.owner,
    required this.target,
    required this.message,
    required this.lookup,
    required this.beforeIds,
    required this.beforeMatches,
    required this.draftKey,
  });
  final String owner, message, draftKey;
  final ForumWriteTarget target;
  final Uri lookup;
  final List<String> beforeIds;
  final int beforeMatches;
  Map<String, Object?> toJson() => {
    'owner': owner,
    'target': target.toJson(),
    'message': message,
    'lookup': lookup.toString(),
    'beforeIds': beforeIds,
    'beforeMatches': beforeMatches,
    'draftKey': draftKey,
  };
  factory ForumPendingSubmission.fromJson(Map<String, dynamic> v) =>
      ForumPendingSubmission(
        owner: v['owner'] as String,
        target: ForumWriteTarget.fromJson(
          Map<String, dynamic>.from(v['target'] as Map),
        ),
        message: v['message'] as String,
        lookup: Uri.parse(v['lookup'] as String),
        beforeIds: (v['beforeIds'] as List).cast<String>(),
        beforeMatches: v['beforeMatches'] as int,
        draftKey: v['draftKey'] as String,
      );
}

class ForumSubmitResult {
  const ForumSubmitResult({
    this.pid,
    this.page,
    this.moderated = false,
    this.draftCleared = true,
  });
  final String? pid;
  final Uri? page;
  final bool moderated, draftCleared;
}

class ForumWriteFailure implements Exception {
  const ForumWriteFailure(this.message, {this.uncertain = false});
  final String message;
  final bool uncertain;
  @override
  String toString() => message;
}

abstract interface class ForumWriteRepository {
  Future<ForumWriteForm> prepare(ForumWriteTarget target);
  Future<ForumSubmitResult> submit(
    ForumWriteForm form,
    String text, {
    required String draftKey,
    String captcha = '',
    String answer = '',
  });
  Future<ForumPendingSubmission?> pending(String draftKey);
  Future<ForumSubmitResult?> reconcile(ForumPendingSubmission submission);
  Future<void> discardPending(ForumPendingSubmission submission);
}

final forumWriteRepositoryProvider = Provider<ForumWriteRepository?>(
  (ref) => null,
);
