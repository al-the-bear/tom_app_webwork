import 'package:kdbx/kdbx.dart';

import '../keys/key_material.dart';

/// The KDBX binding of [WebworkKeyMaterial]: material → `kdbx` credentials.
///
/// An extension rather than a method, so the material itself stays in the
/// default entry point with no `kdbx` import, and only code that already links
/// `package:kdbx` can ask for credentials.
extension WebworkKeyMaterialCredentials on WebworkKeyMaterial {
  /// Builds kdbx [Credentials] from this material.
  ///
  /// Throws [StateError] when the material is not resolvable — see
  /// [WebworkKeyMaterial.requireResolvable].
  Credentials toCredentials() {
    requireResolvable();
    final passwordPart = (passphrase != null && passphrase!.isNotEmpty)
        ? ProtectedValue.fromString(passphrase!)
        : null;
    if (keyFileBytes != null && keyFileBytes!.isNotEmpty) {
      return Credentials.composite(passwordPart, keyFileBytes);
    }
    return Credentials(passwordPart!);
  }
}
