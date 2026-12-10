import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/shared/data/download_link.dart';
import 'package:jnext/shared/data/platform_actions.dart';
import 'package:jnext/shared/data/forum_models.dart';
import 'package:jnext/features/forum/forum_magnets.dart';
import 'package:jnext/features/forum/javbus_forum_parser.dart';

import 'javbus_test.dart' show page;
import 'forum_live_test.dart' show threadFixture;

const fixtureBtHash = '0123456789abcdef0123456789abcdef01234567';
const fixtureEd2k =
    'ed2k://|file|Fixture%20File.bin|1234|0123456789abcdef0123456789abcdef|/';
String fixtureThunder([
  String target = 'https://files.example.invalid/fixture%20file.bin',
]) => 'thunder://${base64.encode(utf8.encode('AA${target}ZZ'))}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ed2k file links retain name, size, hash and optional sources', () {
    for (final link in [
      fixtureEd2k,
      fixtureEd2k.toUpperCase(),
      fixtureEd2k.replaceFirst('|/', '|h=${'A' * 32}|/'),
      '$fixtureEd2k|sources,source.example.invalid:4662|/',
    ]) {
      expect(isEd2kLink(link), isTrue, reason: link);
    }
    for (final link in [
      'ed2k://|server|host|4662|/',
      fixtureEd2k.replaceFirst('|1234|', '|bad|'),
      fixtureEd2k.replaceFirst('0123456789abcdef0123456789abcdef', 'bad'),
      '$fixtureEd2k#fragment',
      fixtureEd2k.replaceFirst('Fixture%20File.bin', 'Fixture File.bin'),
    ]) {
      expect(isDownloadLink(link), isFalse, reason: link);
    }
  });

  test('thunder validates AA/ZZ and only permits network download URLs', () {
    for (final target in [
      'http://files.example.invalid/f',
      'https://files.example.invalid/f',
      'ftp://files.example.invalid/f',
    ]) {
      expect(isThunderLink(fixtureThunder(target)), isTrue);
    }
    final link = fixtureThunder();
    expect(
      isThunderLink(link.replaceFirst('thunder://', 'THUNDER://')),
      isTrue,
    );
    for (final value in [
      'thunder://bad!',
      'thunder://A',
      'thunder://${base64.encode(utf8.encode('https://files.example.invalid/f'))}',
      fixtureThunder('javascript:alert(1)'),
      fixtureThunder('file:///private/fixture'),
      fixtureThunder('content://private/fixture'),
      fixtureThunder('intent://fixture'),
      fixtureThunder('https://files.example.invalid/file name'),
      '$link\n',
    ]) {
      expect(isThunderLink(value), isFalse, reason: value);
    }
  });

  test('plaintext ranges preserve original protocols, punctuation and magnet parameters', () {
    const magnet =
        'magnet:?xt=urn:btih:$fixtureBtHash&dn=A%2Bb&tr=https%3A%2F%2Fa.invalid&tr=udp%3A%2F%2Fb.invalid';
    final thunder = fixtureThunder();
    final text = '($fixtureEd2k). $magnet，$thunder。';
    final ranges = downloadLinkRanges(text).toList();
    expect(ranges.map((r) => r.link), [fixtureEd2k, magnet, thunder]);
    for (final r in ranges) {
      expect(text.substring(r.start, r.end), r.link);
    }
  });

  test('hash proposals need explicit BT context; file checksums and URL hashes are excluded', () {
    for (final label in ['BT hash', 'BT种子哈希', 'infohash', '磁力哈希', '磁力链接哈希']) {
      expect(btHashCandidates('$label: $fixtureBtHash').toList(), [
        fixtureBtHash,
      ]);
    }
    const base32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
    expect(btHashCandidates('BT hash:\n$base32').toList(), [base32]);
    expect(btHashValue(' $fixtureBtHash\n'), fixtureBtHash);
    expect(btHashValue('BT hash: $fixtureBtHash'), isNull);
    for (final text in [
      fixtureBtHash,
      'SHA1: $fixtureBtHash',
      'MD5: ${'a' * 32}',
      '115sha1 $fixtureBtHash',
      'BT hash: $fixtureBtHash（文件校验）',
      'BT hash: magnet:?xt=urn:btih:$fixtureBtHash',
      'BT hash: https://files.example.invalid/$fixtureBtHash',
    ]) {
      expect(btHashCandidates(text), isEmpty, reason: text);
    }
  });

  test('HTML hrefs and plaintext share protocol recognition without changing displayed labels', () {
    final thunder = fixtureThunder();
    final markup = threadFixture(next: false).replaceFirst(
      '<p>虚构首楼正文 <b>重点内容</b></p>',
      '<p><a href="$fixtureEd2k"><b>电驴原文件</b></a></p><p>$thunder</p><p>BT hash:</p><p>$fixtureBtHash</p>',
    );
    final parsed = JavbusForumParser.thread(
      page(markup, path: '/forum/forum.php?mod=viewthread&tid=101'),
      'javbus:post:101',
    );
    final items = collectForumMagnets(parsed.floors);
    expect(items.where((i) => !i.isHashCandidate).map((i) => i.link), [
      fixtureEd2k,
      thunder,
    ]);
    expect(items.first.name, '电驴原文件');
    expect(items.last.isHashCandidate, isTrue);
    expect(items.last.link, fixtureBtHash);
    expect(
      parsed.floors.first.content
          .expand((b) => b.spans)
          .firstWhere((s) => s.text == '电驴原文件')
          .bold,
      isTrue,
    );
  });

  test('loaded comments contribute candidates; signatures and unmarked hashes do not', () {
    final floor = ForumReply(
      id: '1',
      author: 'fixture',
      body: fixtureBtHash,
      floor: 1,
      signature: const [
        ForumBlock(spans: [ForumInline('BT hash: $fixtureBtHash')]),
      ],
    );
    expect(collectForumMagnets([floor]), isEmpty);
    final items = collectForumMagnets(
      [floor],
      comments: {
        '1': [
          const ForumComment(
            id: 'c',
            author: 'fixture',
            body: 'BT hash: $fixtureBtHash',
          ),
        ],
      },
    );
    expect(items.single.source, '来自 #1 楼点评');
    expect(items.single.isHashCandidate, isTrue);
  });

  test('platform dispatch uses original bytes; malformed protocols never reach native channel', () async {
    final calls = <MethodCall>[];
    const channel = MethodChannel('io.github.jnext/actions');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    const platform = PlatformActions();
    await platform.openDownloadLink(fixtureEd2k);
    await platform.openDownloadLink(fixtureThunder());
    expect(calls.map((c) => c.method), [
      'openDownloadLink',
      'openDownloadLink',
    ]);
    expect(calls.first.arguments, fixtureEd2k);
    expect(calls.last.arguments, fixtureThunder());
    await expectLater(
      platform.openDownloadLink('115://sha1/fixture'),
      throwsArgumentError,
    );
    expect(calls.length, 2);
  });
}
