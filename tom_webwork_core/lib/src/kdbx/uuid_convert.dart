import 'dart:convert';
import 'dart:typed_data';

import 'package:kdbx/kdbx.dart';

/// Converts a canonical `8-4-4-4-12` UUID string to a [KdbxUuid]
/// (base64 of the same 16 bytes) — the section id *is* the entry UUID.
KdbxUuid webworkKdbxUuidFromCanonical(String uuid) {
  final hex = uuid.replaceAll('-', '');
  if (hex.length != 32) {
    throw FormatException('Not a canonical UUID: "$uuid"');
  }
  final bytes = Uint8List(16);
  for (var i = 0; i < 16; i++) {
    bytes[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return KdbxUuid.fromBytes(bytes);
}

/// Converts a [KdbxUuid] back to the canonical lowercase UUID string.
String webworkCanonicalFromKdbxUuid(KdbxUuid uuid) {
  final bytes = base64.decode(uuid.uuid);
  final hex =
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20)}';
}
