/// D10 §2.3 / D3 §6 — a secret held in memory behind an explicit accessor.
///
/// A password section's `content['password']` holds one of these, never a
/// `String`. The difference is not the bytes — a determined caller can still
/// read them — but **where the read is visible**: every place the plaintext
/// leaves this object is a call to [reveal], which a reader can grep for, and
/// every place that would have leaked it by accident — a `toString()` in a
/// log line, a `jsonEncode` of a content map, a YAML fragment, a diagnostics
/// field, a merge comparison — gets the mask, the digest, or an error instead.
///
/// The default entry point of core is KDBX-free, so this is core's own
/// mechanism rather than the kdbx library's `ProtectedValue`: the same idea
/// (the bytes are XOR-ed with a per-instance random salt, so the plaintext is
/// not in memory as one contiguous string between reads) over the one hash the
/// product has, [tomSha256Hex]. The KDBX store wraps the entry's
/// `ProtectedValue` on read and unwraps it on write; nothing between the two
/// sees a `String`.
library;

import 'package:tom_basics/utilities.dart';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';


/// The text every masked rendering of a secret shows (D10 §5).
const String webworkPasswordMask = '••••';

/// A secret in memory: [reveal] gives the plaintext, [digest] identifies it.
final class WebworkProtectedValue {
  final Uint8List _masked;
  final Uint8List _salt;

  /// The SHA-256 hex of the plaintext's UTF-8 bytes — core's one hash.
  ///
  /// What equality, merge and change detection compare, so that "same or
  /// different" never needs the plaintext (D10 §2.3, D5 §merge).
  final String digest;

  /// The plaintext's length in UTF-8 bytes — zero for an empty secret.
  int get length => _masked.length;

  bool get isEmpty => length == 0;

  WebworkProtectedValue._(this._masked, this._salt, this.digest);

  /// Protects [secret]. The `String` handed in is the caller's to drop.
  factory WebworkProtectedValue.of(String secret) {
    final bytes = Uint8List.fromList(utf8.encode(secret));
    final random = Random.secure();
    final salt = Uint8List(bytes.length);
    for (var i = 0; i < salt.length; i++) {
      salt[i] = random.nextInt(256);
    }
    final masked = Uint8List(bytes.length);
    for (var i = 0; i < bytes.length; i++) {
      masked[i] = bytes[i] ^ salt[i];
    }
    final digest = tomSha256Hex(bytes);
    bytes.fillRange(0, bytes.length, 0);
    return WebworkProtectedValue._(masked, salt, digest);
  }

  /// The plaintext. **The one accessor** — every call site is a place the
  /// secret is deliberately read, and is written so a reader can find it.
  String reveal() {
    final bytes = Uint8List(_masked.length);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = _masked[i] ^ _salt[i];
    }
    return utf8.decode(bytes);
  }

  /// Never the secret: the mask, so a value that reaches a log line, a
  /// `'$content'` interpolation or a debugger display shows nothing.
  @override
  String toString() => 'WebworkProtectedValue($webworkPasswordMask)';

  /// By [digest] — two values protecting the same secret are equal, which is
  /// what a merge and a change detector need, without the plaintext.
  @override
  bool operator ==(Object other) =>
      other is WebworkProtectedValue && other.digest == digest;

  @override
  int get hashCode => digest.hashCode;
}
