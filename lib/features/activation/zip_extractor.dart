import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';

const maxZipBytes = 32 * 1024 * 1024;
const maxExtractedBytes = 64 * 1024 * 1024;
const maxZipEntries = 256;

class ZipFailure implements Exception {
  const ZipFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Inspect headers before decoding; decoding a symlink can itself read content.
ZipDirectory _directory(InputFileStream input) {
  if (input.length == 0 || input.length > maxZipBytes) {
    throw const ZipFailure('ZIP 文件需在 32 MB 以内');
  }
  final directory = ZipDirectory();
  for (final header in directory.headers(input, verify: true)) {
    if (directory.fileHeaders.length >= maxZipEntries) {
      throw const ZipFailure('ZIP 内文件过多，最多支持 256 项');
    }
    directory.fileHeaders.add(header);
  }
  if (directory.filePosition < 0 || directory.fileHeaders.isEmpty) {
    throw const ZipFailure('ZIP 为空或文件已损坏');
  }
  if (directory.fileHeaders.length > maxZipEntries) {
    throw const ZipFailure('ZIP 内文件过多，最多支持 256 项');
  }
  var size = 0;
  final paths = <String, bool>{};
  for (final header in directory.fileHeaders) {
    final type = (header.externalFileAttributes >> 16) & 0xf000;
    if (type != 0 && type != 0x8000 && type != 0x4000) {
      throw const ZipFailure('暂不支持包含链接或特殊文件的 ZIP');
    }
    final name = header.filename.replaceAll('\\', '/');
    final parts = name.endsWith('/')
        ? name.substring(0, name.length - 1).split('/')
        : name.split('/');
    if (parts.length > 16 ||
        parts.any(
          (p) =>
              p.isEmpty ||
              p == '.' ||
              p == '..' ||
              utf8.encode(p).length > 255 ||
              p.runes.any((c) => c < 32 || c == 127 || c == 58),
        )) {
      throw const ZipFailure('ZIP 包含不安全的文件路径');
    }
    final path = parts.join('/').toLowerCase();
    if (paths.containsKey(path)) {
      throw const ZipFailure('ZIP 包含重名或冲突的文件路径');
    }
    paths[path] =
        name.endsWith('/') ||
        type == 0x4000 ||
        (header.versionMadeBy >> 8 == 0 &&
            header.externalFileAttributes & 0x10 != 0);
    size += header.uncompressedSize;
    if (header.uncompressedSize < 0 || size > maxExtractedBytes) {
      throw const ZipFailure('解压后总大小超过 64 MB');
    }
    // Keep this small utility to the usual stored/deflated ZIP formats, including AES.
    if (![0, 8, 99].contains(header.compressionMethod)) {
      throw const ZipFailure('暂不支持此 ZIP 的压缩方式');
    }
    if (header.compressionMethod == 99 &&
        ![
          CompressionType.none,
          CompressionType.deflate,
        ].contains(header.file!.compressionMethod)) {
      throw const ZipFailure('暂不支持此 ZIP 的压缩方式');
    }
  }
  for (final path in paths.keys) {
    final parts = path.split('/');
    for (var i = 1; i < parts.length; i++) {
      if (paths[parts.take(i).join('/')] == false) {
        throw const ZipFailure('ZIP 包含冲突的文件路径');
      }
    }
  }
  return directory;
}

Future<bool> zipNeedsPassword(String path) => Isolate.run(() {
  final input = InputFileStream(path);
  try {
    final directory = _directory(input);
    return directory.fileHeaders.any((h) => h.generalPurposeBitFlag & 1 != 0);
  } on ZipFailure {
    rethrow;
  } on Object {
    throw const ZipFailure('无法读取 ZIP，文件可能损坏或格式不受支持');
  } finally {
    input.closeSync();
  }
});

/// A fresh private staging directory keeps failed extraction out of user folders.
Future<String> extractZip(
  String path,
  String temporaryRoot, {
  String? password,
}) => Isolate.run(() {
  final input = InputFileStream(path);
  Directory? output;
  try {
    _directory(input);
    input.setPosition(0);
    final archive = ZipDecoder().decodeStream(
      input,
      password: password,
      verify: true,
    );
    output = Directory(temporaryRoot).createTempSync('output-');
    var written = 0;
    for (final entry in archive) {
      if (entry.isSymbolicLink) throw const ZipFailure('暂不支持链接文件');
      final name = entry.name.replaceAll('\\', '/');
      final target = '${output.path}/$name';
      if (!entry.isFile) {
        Directory(target).createSync(recursive: true);
        continue;
      }
      File(target).parent.createSync(recursive: true);
      final stream = OutputFileStream(target);
      try {
        entry.writeContent(stream);
      } finally {
        stream.closeSync();
      }
      final length = File(target).lengthSync();
      written += length;
      if (length != entry.size || written > maxExtractedBytes) {
        throw const ZipFailure('ZIP 大小校验失败');
      }
    }
    return output.path;
  } on Object catch (error) {
    if (output?.existsSync() == true) output!.deleteSync(recursive: true);
    if (error is ZipFailure) rethrow;
    if (error is ArchivePasswordException) {
      throw const ZipFailure('密码错误，请重试');
    }
    if (error is ArchiveChecksumException) {
      throw const ZipFailure('校验失败，密码可能错误或 ZIP 已损坏');
    }
    if (error is FileSystemException) {
      throw const ZipFailure('无法写入临时文件，请检查可用空间');
    }
    throw const ZipFailure('解压失败，ZIP 可能损坏或格式不受支持');
  } finally {
    input.closeSync();
  }
});
