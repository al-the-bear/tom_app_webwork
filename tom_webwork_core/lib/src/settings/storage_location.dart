/// The D3 §1.2 `locations` settings group: the storage locations this user has
/// told the application about.
///
/// The group is a **convenience registry, not an access-control list**. Nothing
/// consults it before opening a locator — a document opened by path or dropped
/// on the window works whether or not its location is listed. All it does is
/// let the shell offer somewhere to save to without the user retyping a repo
/// address, which is why it holds no credential: the credential for a location
/// is a `tokens` entry, keyed by host, and duplicating it here would give a
/// secret a second home for §1.3 to have to defend.
library;

/// A named storage location (a repository, a folder) the user has registered.
class WebworkStorageLocation {
  /// The D3 §1.2 group name. Named here rather than in the store (seam S23).
  static const groupName = 'locations';

  /// What the location is called in the UI.
  final String displayName;

  /// The D3 §2.2 locator prefix the location resolves to.
  ///
  /// **This is the identity.** Two locations may carry the same display name —
  /// a user with a `notes` repo and a `notes` folder is not making a mistake —
  /// so the label is a label and never a key.
  final String locator;

  const WebworkStorageLocation({
    required this.displayName,
    required this.locator,
  });

  WebworkStorageLocation copyWith({String? displayName, String? locator}) =>
      WebworkStorageLocation(
        displayName: displayName ?? this.displayName,
        locator: locator ?? this.locator,
      );

  @override
  bool operator ==(Object other) =>
      other is WebworkStorageLocation &&
      other.displayName == displayName &&
      other.locator == locator;

  @override
  int get hashCode => Object.hash(displayName, locator);

  @override
  String toString() => 'WebworkStorageLocation("$displayName" → $locator)';
}
