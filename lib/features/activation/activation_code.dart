import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' show Sha256;

const zipActivationKey = 'entry.zipActivated.v1';
const _salt = '6sg/L780ahO8tmz+kQooACtN0MxGLGOB';
const _digest =
    'd760f3e752a164fc0ca38471a34cc473a52b61e1fdc2ab18d884e5034413df82';

/// Conceals the literal entry code; local client checks remain bypassable.
bool matchesActivationCode(String value) {
  if (value.isEmpty || value.length > 256) return false;
  final actual = Sha256.of(
    Uint8List.fromList([...base64Decode(_salt), ...utf8.encode(value)]),
  );
  var mismatch = 0;
  for (var i = 0; i < actual.length; i++) {
    mismatch |=
        actual[i] ^ int.parse(_digest.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return mismatch == 0;
}
