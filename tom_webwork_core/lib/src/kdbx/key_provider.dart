import 'dart:typed_data';

import 'package:kdbx/kdbx.dart';

/// Thrown when no configured key opens a KDBX file — the application should
/// prompt the user for that file's key and register it via
/// [WebworkKeyProvider.setKeyFor].
class WebworkKeyRequiredException implements Exception {
  final String locator;
  final String reason;

  const WebworkKeyRequiredException(this.locator, this.reason);

  @override
  String toString() =>
      'WebworkKeyRequiredException($locator): $reason — prompt the user for '
      'this file\'s key.';
}

/// Per-file KDBX key management (P8).
///
/// Every KDBX file may use a different key. A configurable [defaultKey]
/// covers normal documents and collaboration files; if it fails to open a
/// specific file, the app prompts for that file's key and registers it here
/// as a per-file override.
class WebworkKeyProvider {
  Credentials? defaultKey;
  final Map<String, Credentials> _overrides = {};

  WebworkKeyProvider({this.defaultKey});

  /// Registers a per-file key override for [locator].
  void setKeyFor(String locator, Credentials credentials) =>
      _overrides[locator] = credentials;

  /// The key that would be tried for [locator]: per-file override first,
  /// then the default key.
  Credentials? keyFor(String locator) => _overrides[locator] ?? defaultKey;

  bool hasOverrideFor(String locator) => _overrides.containsKey(locator);

  /// Opens the KDBX file at [locator] from [bytes].
  ///
  /// Tries the per-file override, then the default key. A missing or
  /// rejected key surfaces as [WebworkKeyRequiredException] so the caller
  /// can prompt for the file-specific key.
  Future<KdbxFile> open(
    KdbxFormat format,
    String locator,
    Uint8List bytes,
  ) async {
    final credentials = keyFor(locator);
    if (credentials == null) {
      throw WebworkKeyRequiredException(locator, 'no key configured');
    }
    try {
      return await format.read(bytes, credentials);
    } on KdbxInvalidKeyException {
      throw WebworkKeyRequiredException(
        locator,
        hasOverrideFor(locator)
            ? 'the per-file key was rejected'
            : 'the default key was rejected',
      );
    }
  }
}
