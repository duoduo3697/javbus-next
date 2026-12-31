import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/platform_actions.dart';

const releaseApi =
    'https://api.github.com/repos/duoduo3697/javbus-next/releases/latest';

class AppRelease {
  const AppRelease(this.name, this.notes, this.url, this.size, {this.sha256});
  final String name, notes;
  final Uri url;
  final int size;
  final String? sha256;
}

abstract final class ReleaseParser {
  static bool assetUri(Uri u, {bool redirect = false}) =>
      u.scheme == 'https' &&
      u.port == 443 &&
      u.userInfo.isEmpty &&
      u.fragment.isEmpty &&
      (redirect
          ? {
              'github.com',
              'release-assets.githubusercontent.com',
              'objects.githubusercontent.com',
            }.contains(u.host)
          : u.host == 'github.com' &&
                u.path.startsWith(
                  '/duoduo3697/javbus-next/releases/download/',
                ));
  static int? compareVersion(String? tag, String installed) {
    final pattern = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?$');
    final remote = tag == null ? null : pattern.firstMatch(tag),
        local = pattern.firstMatch(installed);
    if (remote == null || local == null) return null;
    for (var i = 1; i <= 3; i++) {
      final compared = int.parse(remote[i]!).compareTo(int.parse(local[i]!));
      if (compared != 0) return compared;
    }
    return remote[4] == null
        ? 0
        : int.parse(remote[4]!).compareTo(int.parse(local[4] ?? '0'));
  }

  static AppRelease parse(Map<String, dynamic> json) {
    if (json['draft'] == true || json['prerelease'] == true) {
      throw const CatalogFailure('尚无正式版本');
    }
    final assets = (json['assets'] as List? ?? []).whereType<Map>();
    final compatible = assets.where(
      (e) =>
          e['name'] is String &&
          (e['name'] as String).toLowerCase().endsWith('.apk') &&
          !RegExp(
            r'armeabi|x86',
            caseSensitive: false,
          ).hasMatch(e['name'] as String),
    );
    final apk =
        compatible
            .where(
              (e) => RegExp(
                r'arm64',
                caseSensitive: false,
              ).hasMatch(e['name'] as String),
            )
            .firstOrNull ??
        compatible
            .where(
              (e) => RegExp(
                r'universal',
                caseSensitive: false,
              ).hasMatch(e['name'] as String),
            )
            .firstOrNull;
    if (apk == null) throw const CatalogFailure('此版本没有适用的 Android 安装包');
    final url = Uri.tryParse(apk['browser_download_url'] as String? ?? '');
    final size = apk['size'];
    if (url == null ||
        !assetUri(url) ||
        size is! int ||
        size <= 0 ||
        size > 512 * 1024 * 1024) {
      throw const CatalogFailure('发布安装包信息不完整');
    }
    final digest = apk['digest'] as String?;
    if (digest != null &&
        !RegExp(r'^sha256:[a-fA-F0-9]{64}$').hasMatch(digest)) {
      throw const CatalogFailure('发布校验信息异常');
    }
    return AppRelease(
      json['name'] as String? ?? json['tag_name'] as String? ?? '新版本',
      json['body'] as String? ?? '',
      url,
      size,
      sha256: digest?.substring(7),
    );
  }
}

class UpdateState {
  const UpdateState({
    this.release,
    this.busy = false,
    this.received = 0,
    this.complete = false,
    this.message,
    this.checked = false,
    this.upToDate = false,
    this.iosNotes,
  });
  final AppRelease? release;
  final bool busy, complete, checked, upToDate;
  final String? iosNotes;
  final int received;
  final String? message;
}

final updateHttpFactoryProvider = Provider<Dio Function()>(
  (ref) =>
      () => Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 25),
          followRedirects: false,
          validateStatus: (s) => s != null && s < 500,
        ),
      ),
);
final appUpdateProvider = NotifierProvider<AppUpdateController, UpdateState>(
  AppUpdateController.new,
);

class AppUpdateController extends Notifier<UpdateState>
    with WidgetsBindingObserver {
  late final Dio dio;
  CancelToken? token;
  Completer<void>? idle;
  bool foreground = true;
  String? directory;
  @override
  UpdateState build() {
    dio = ref.read(updateHttpFactoryProvider)();
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() {
      token?.cancel();
      dio.close(force: true);
      WidgetsBinding.instance.removeObserver(this);
    });
    return const UpdateState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (!foreground) pause();
  }

  Future<void> check() async {
    if (state.busy) return;
    state = const UpdateState(busy: true);
    try {
      final r = await dio.get<Object?>(
        releaseApi,
        options: Options(headers: {'Accept': 'application/vnd.github+json'}),
      );
      if (r.statusCode == 404) {
        throw const CatalogFailure('发布源暂不可用：尚无可公开读取的正式版本');
      }
      if (r.statusCode != 200 || r.data is! Map) {
        throw const CatalogFailure('暂时无法读取发布信息，请稍后重试');
      }
      final info = await ref.read(platformActionsProvider).systemInfo();
      final releaseMetadata = Map<String, dynamic>.from(r.data as Map);
      final compared = ReleaseParser.compareVersion(
        releaseMetadata['tag_name'] as String?,
        info['version'] ?? '',
      );
      if (compared == null) throw const CatalogFailure('发布版本号无法确认，暂不提供安装包');
      if (compared <= 0) {
        state = const UpdateState(checked: true, upToDate: true);
        return;
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        state = UpdateState(
          checked: true,
          iosNotes: releaseMetadata['body'] as String?,
          message: '发现新版本 ${releaseMetadata['tag_name']}',
        );
        return;
      }
      final release = ReleaseParser.parse(
        Map<String, dynamic>.from(r.data as Map),
      );
      directory = await ref.read(platformActionsProvider).updateDirectory();
      var offset = 0;
      final metadata = File('$directory/update.json'),
          part = File('$directory/update.apk');
      if (await metadata.exists() && await part.exists()) {
        try {
          final saved = jsonDecode(await metadata.readAsString());
          if (saved['url'] == release.url.toString() &&
              saved['size'] == release.size &&
              saved['sha256'] == release.sha256) {
            offset = await part.length();
          }
        } catch (_) {}
      }
      if (offset > release.size) offset = 0;
      state = UpdateState(
        checked: true,
        release: release,
        received: offset,
        message: '下载后会核验包名、签名和版本，再由系统安装',
      );
      if (offset == release.size) await _verify();
    } catch (e) {
      state = UpdateState(
        checked: true,
        message: e is CatalogFailure ? e.message : '检查更新失败，请重试',
      );
    }
  }

  Future<Response<ResponseBody>> _stream(
    Uri uri,
    Map<String, String> headers,
    CancelToken cancel,
  ) async {
    for (var i = 0; i < 6; i++) {
      if (!ReleaseParser.assetUri(uri, redirect: true)) {
        throw const CatalogFailure('安装包跳转地址异常');
      }
      final r = await dio.getUri<ResponseBody>(
        uri,
        options: Options(responseType: ResponseType.stream, headers: headers),
        cancelToken: cancel,
      );
      if ({301, 302, 303, 307, 308}.contains(r.statusCode)) {
        final value = r.headers.value('location');
        await r.data?.stream.drain<void>();
        if (value == null) throw const CatalogFailure('安装包跳转地址缺失');
        uri = uri.resolve(value);
        continue;
      }
      return r;
    }
    throw const CatalogFailure('安装包跳转次数过多');
  }

  Future<void> start() async {
    final release = state.release;
    if (release == null || state.busy || !foreground || state.complete) return;
    final cancel = CancelToken();
    token = cancel;
    idle = Completer<void>();
    state = UpdateState(
      checked: true,
      release: release,
      busy: true,
      received: state.received,
    );
    RandomAccessFile? file;
    try {
      directory ??= await ref.read(platformActionsProvider).updateDirectory();
      final target = File('$directory/update.apk'),
          meta = File('$directory/update.json');
      var offset = await target.exists() ? await target.length() : 0;
      String? etag;
      if (await meta.exists()) {
        try {
          final saved = jsonDecode(await meta.readAsString());
          if (saved['url'] != release.url.toString() ||
              saved['size'] != release.size ||
              saved['sha256'] != release.sha256) {
            offset = 0;
          } else {
            etag = saved['etag'] as String?;
          }
        } catch (_) {
          offset = 0;
        }
      } else {
        offset = 0;
      }
      if (offset >= release.size) offset = 0;
      final response = await _stream(release.url, {
        if (offset > 0) 'Range': 'bytes=$offset-',
        if (offset > 0 && etag != null) 'If-Range': etag,
      }, cancel);
      if (response.statusCode == 200) {
        offset = 0;
      } else if (response.statusCode == 206) {
        final range = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$')
            .firstMatch(response.headers.value('content-range') ?? '');
        if (range == null ||
            int.parse(range[1]!) != offset ||
            int.parse(range[3]!) != release.size ||
            int.parse(range[2]!) != release.size - 1) {
          throw const CatalogFailure('安装包续传范围不匹配，请重新检查更新');
        }
        final fresh = response.headers.value('etag');
        if (etag != null && fresh != null && etag != fresh) {
          throw const CatalogFailure('安装包已变更，请重新下载');
        }
      } else {
        await response.data?.stream.drain<void>();
        throw const CatalogFailure('安装包下载暂不可用，请稍后重试');
      }
      final length = int.tryParse(
        response.headers.value('content-length') ?? '',
      );
      if (length != null && length != release.size - offset) {
        throw const CatalogFailure('安装包长度与发布信息不一致');
      }
      await meta.writeAsString(
        jsonEncode({
          'url': release.url.toString(),
          'size': release.size,
          'sha256': release.sha256,
          'etag': response.headers.value('etag'),
        }),
        flush: true,
      );
      file = await target.open(
        mode: offset > 0 ? FileMode.append : FileMode.write,
      );
      var received = offset;
      final progress = Stopwatch();
      await for (final chunk in response.data!.stream) {
        if (cancel.isCancelled || !foreground) break;
        if (received + chunk.length > release.size) {
          throw const CatalogFailure('安装包超出预期大小');
        }
        await file.writeFrom(chunk);
        received += chunk.length;
        // Keep the exact file offset on every write. Publish the first and
        // last chunks immediately, and avoid rebuilding About per packet.
        if (progress.isRunning &&
            progress.elapsedMilliseconds < 100 &&
            received < release.size) {
          continue;
        }
        progress
          ..reset()
          ..start();
        state = UpdateState(
          checked: true,
          release: release,
          busy: true,
          received: received,
        );
      }
      await file.close();
      file = null;
      if (cancel.isCancelled || !foreground) {
        state = UpdateState(
          checked: true,
          release: release,
          received: received,
          message: '下载已暂停，返回前台后可继续',
        );
        return;
      }
      if (received != release.size) throw const CatalogFailure('下载尚未完整，可继续下载');
      await _verify();
    } catch (e) {
      final offset = directory == null
          ? 0
          : await File('$directory/update.apk').exists()
          ? await File('$directory/update.apk').length()
          : 0;
      state = UpdateState(
        checked: true,
        release: release,
        received: offset,
        message: cancel.isCancelled
            ? '下载已暂停，可在前台继续'
            : e is CatalogFailure
            ? e.message
            : '下载中断，可在前台继续',
      );
    } finally {
      try {
        await file?.close();
      } finally {
        if (identical(token, cancel)) token = null;
        idle?.complete();
        idle = null;
      }
    }
  }

  Future<void> stopForCacheClear() async {
    pause();
    await idle?.future;
    state = UpdateState(
      checked: state.checked,
      release: state.release,
      message: '下载缓存已清理，可重新下载',
    );
  }

  void pause() {
    token?.cancel('paused');
  }

  Future<void> _verify() async {
    final release = state.release!;
    try {
      await ref
          .read(platformActionsProvider)
          .verifyApk('$directory/update.apk', sha256: release.sha256);
      state = UpdateState(
        checked: true,
        release: release,
        received: release.size,
        complete: true,
        message: '安装包已核验，点击安装后由系统继续',
      );
    } catch (_) {
      state = UpdateState(
        checked: true,
        release: release,
        received: state.received,
        message: '安装包未通过核验：包名、签名或版本不匹配，未开放安装',
      );
    }
  }

  Future<bool> install() async {
    if (!state.complete || directory == null || !foreground) {
      throw const CatalogFailure('请先在前台完成下载和核验');
    }
    return ref
        .read(platformActionsProvider)
        .installApk('$directory/update.apk');
  }
}
