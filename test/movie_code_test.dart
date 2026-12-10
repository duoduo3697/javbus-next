import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/shared/data/movie_code.dart';

void main() {
  test('recognizes and normalizes codes while retaining original ranges', () {
    const text = '看abp123、TAAK－015，还有FC2-PPV-1234567与fc2 1234567。';
    final codes = movieCodeRanges(text).toList();
    expect(codes.map((c) => c.query), [
      'ABP-123',
      'TAAK-015',
      'FC2-PPV-1234567',
      'FC2-PPV-1234567',
    ]);
    expect(codes.map((c) => text.substring(c.start, c.end)), [
      'abp123',
      'TAAK－015',
      'FC2-PPV-1234567',
      'fc2 1234567',
    ]);
  });
  test('excludes dates, technical labels, long hashes and URL contents', () {
    expect(
      movieCodeRanges(
        '2026-12-09 123456 SHA-123 MD5123 UTF-16 '
        'HEVC2026 API24 abcdef0123456789abcdef0123456789abcdef0123 '
        'https://example.test/ABP-123 www.example.test/ABP-123 magnet:?dn=ABP-123 '
        'XABP123Z ABP-123456 FC2-PPV-123456789',
      ).toList(),
      isEmpty,
    );
  });
}
