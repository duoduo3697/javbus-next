import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/activation/activation_code.dart';

void main() {
  test('unrelated, empty and oversized values do not activate', () {
    for (final value in [
      '',
      'wrong',
      'file-password',
      'test-password',
      'x' * 257,
    ]) {
      expect(matchesActivationCode(value), isFalse);
    }
  });
  final code = Platform.environment['JNEXT_ACTIVATION_TEST_CODE'];
  test(
    'maintainer code matches, while changed spelling and whitespace do not',
    () {
      expect(matchesActivationCode(code!), isTrue);
      for (final changed in [
        '$code ',
        ' $code',
        code.toUpperCase(),
        'https://$code',
        '$code/',
      ]) {
        expect(matchesActivationCode(changed), isFalse);
      }
    },
    skip: code == null
        ? 'Provide JNEXT_ACTIVATION_TEST_CODE outside source control'
        : false,
  );
}
