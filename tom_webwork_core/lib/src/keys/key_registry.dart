/// The P8 key **port**, third half: what holds the keys a session can use.
library;

import 'key_material.dart';

/// The keys a running session will try, by file (P8 / constraint 7).
///
/// Every KDBX file may use a different key: a default covers ordinary files
/// and a per-file override is registered when the default is rejected. This is
/// the surface the shell's `WebworkKeyController` drives, stated in
/// [WebworkKeyMaterial] so that nothing above a composition root has to name a
/// `kdbx` type. `WebworkKeyProvider` (behind `tom_webwork_kdbx.dart`) is the
/// binding that turns the material into credentials and opens containers with
/// it; [WebworkMemoryKeyRegistry] is the one for a build that opens none.
///
/// Which of the two a build has is a composition-root decision, like its
/// storage backends and its document codecs.
abstract interface class WebworkKeyRegistry {
  /// Whether a default key is registered.
  bool get hasDefault;

  /// Registers [material] as the default key, or clears it when null.
  ///
  /// Throws [StateError] for material that is not resolvable.
  void registerDefault(WebworkKeyMaterial? material);

  /// Registers [material] as the key for [locator], ahead of the default.
  ///
  /// Throws [StateError] for material that is not resolvable.
  void registerKeyFor(String locator, WebworkKeyMaterial material);

  /// Drops the per-file key for [locator], falling back to the default.
  void removeKeyFor(String locator);

  bool hasOverrideFor(String locator);

  /// Every locator with a per-file key — session-only ones included, which no
  /// key store knows about. What D3 §6's "Forget this repo/location" walks.
  Iterable<String> get overriddenLocators;

  /// A second, empty registry of the same binding.
  ///
  /// P8 gives documents and collaboration files separate defaults, so a
  /// session holds two registries. Asking the first for the second is what
  /// lets the key controller build the pair without naming a binding.
  WebworkKeyRegistry newScope();
}

/// A [WebworkKeyRegistry] that holds key material and opens nothing.
///
/// For a build with no KDBX codec — the browser root, where `package:kdbx`
/// links and then cannot run. The P8 prompt still works and the material is
/// held for the session; there is simply no container for it to open.
class WebworkMemoryKeyRegistry implements WebworkKeyRegistry {
  WebworkKeyMaterial? _default;
  final Map<String, WebworkKeyMaterial> _overrides = {};

  @override
  bool get hasDefault => _default != null;

  @override
  void registerDefault(WebworkKeyMaterial? material) {
    material?.requireResolvable();
    _default = material;
  }

  @override
  void registerKeyFor(String locator, WebworkKeyMaterial material) {
    material.requireResolvable();
    _overrides[locator] = material;
  }

  @override
  void removeKeyFor(String locator) => _overrides.remove(locator);

  @override
  bool hasOverrideFor(String locator) => _overrides.containsKey(locator);

  @override
  Iterable<String> get overriddenLocators => List.unmodifiable(_overrides.keys);

  @override
  WebworkKeyRegistry newScope() => WebworkMemoryKeyRegistry();
}
