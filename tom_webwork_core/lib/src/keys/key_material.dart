/// The P8 key **port**, first half: what a key is made of.
///
/// In the default entry point, with no `kdbx` import, because the shell's P8
/// surface is built from it: the W11 prompt produces key material, the key
/// controller registers it, and a build that cannot run `package:kdbx` at all —
/// the browser root — still builds both. Turning material into KDBX
/// `Credentials` is the binding's business and lives behind
/// `tom_webwork_kdbx.dart`.
library;

import 'dart:typed_data';

/// The key material for one KDBX file (D4 §4.2, key prompt W11).
///
/// A KDBX credential is a passphrase, a key file, or both. The three fields are
/// not three alternatives, though — they sit at two different levels, and the
/// distinction is what the two predicates below are for:
///
/// - [passphrase] and [keyFileBytes] are the *material*. They open a file.
/// - [keyFileLocator] is a *pointer* to material. It is what the `keys` group
///   stores, because D3 §1.3 keeps secrets in the settings container and a
///   path is not the secret — the bytes are, and the bytes are never stored.
///
/// So material read back from settings routinely states a key file it has not
/// resolved. That is [isResolvable] being false while [isEmpty] is also false,
/// and keeping the two apart is what lets the key controller *skip* such an
/// entry at start-up instead of throwing on it.
class WebworkKeyMaterial {
  final String? passphrase;

  /// The key file's contents — present only once something has read them.
  final Uint8List? keyFileBytes;

  /// Where the key file lives (a D3 §2.2 locator), when it is known.
  final String? keyFileLocator;

  const WebworkKeyMaterial({
    this.passphrase,
    this.keyFileBytes,
    this.keyFileLocator,
  });

  /// Whether this states nothing at all — the "no key saved" case.
  bool get isEmpty =>
      (passphrase == null || passphrase!.isEmpty) &&
      (keyFileBytes == null || keyFileBytes!.isEmpty) &&
      (keyFileLocator == null || keyFileLocator!.isEmpty);

  /// Whether a registry would accept this — i.e. whether enough *material*
  /// (not merely a pointer to it) is present to open a file.
  bool get isResolvable =>
      (passphrase != null && passphrase!.isNotEmpty) ||
      (keyFileBytes != null && keyFileBytes!.isNotEmpty);

  WebworkKeyMaterial copyWith({
    String? passphrase,
    Uint8List? keyFileBytes,
    String? keyFileLocator,
  }) =>
      WebworkKeyMaterial(
        passphrase: passphrase ?? this.passphrase,
        keyFileBytes: keyFileBytes ?? this.keyFileBytes,
        keyFileLocator: keyFileLocator ?? this.keyFileLocator,
      );

  /// Refuses material that cannot open anything, in the words a caller shows.
  ///
  /// Throws [StateError] when the material is not [isResolvable] — including
  /// the case where a key file is named but unread. A caller that might hold
  /// unresolved material must ask first; a caller that just collected the
  /// material from the W11 prompt cannot be in that state. Every registry
  /// calls this before accepting material, so the KDBX binding and the
  /// in-memory one refuse the same input with the same sentence.
  void requireResolvable() {
    if (isResolvable) return;
    throw StateError(
      isEmpty
          ? 'A KDBX key needs a passphrase and/or a key file.'
          : 'The key file "$keyFileLocator" has not been read, so this '
              'material cannot open anything yet.',
    );
  }
}
