/// The D3 §1.2 `locations` group: the storage locations the user has
/// registered.
///
/// One entry per location, keyed by **URL** (the locator) and never by Title,
/// because a display name is not an identity — a user with a `notes` repository
/// and a `notes` folder is not making a mistake, and renaming either in a
/// password manager may not merge them.
///
/// A location entry carries **no `Password`**. The credential for a location is
/// a `tokens` entry keyed by host, and copying it here would give a secret a
/// second home for §1.3 to have to defend.
library;

import 'package:kdbx/kdbx.dart';

import '../settings/storage_location.dart';
import 'kdbx_settings_store.dart';

/// Reads and writes the `locations` group of a settings container.
class WebworkKdbxLocationStore {
  final WebworkKdbxSettingsStore settings;

  WebworkKdbxLocationStore(this.settings);

  /// Convenience for callers that hold a raw [KdbxFile].
  WebworkKdbxLocationStore.forFile(KdbxFile file)
      : settings = WebworkKdbxSettingsStore(file);

  /// Every registered location, in file order.
  ///
  /// Entries with no locator are skipped rather than reported: this group is a
  /// convenience registry, and an entry a user created by hand in a password
  /// manager should cost them a missing row, not an error dialog.
  List<WebworkStorageLocation> get locations => [
        for (final entry in settings.entries(WebworkStorageLocation.groupName))
          if (entry.getString(KdbxKeyCommon.URL)?.getText() case final locator?
              when locator.isNotEmpty)
            WebworkStorageLocation(
              displayName: entry.getString(KdbxKeyCommon.TITLE)?.getText() ?? '',
              locator: locator,
            ),
      ];

  /// The location registered for [locator], or null.
  WebworkStorageLocation? forLocator(String locator) {
    for (final location in locations) {
      if (location.locator == locator) return location;
    }
    return null;
  }

  /// Registers [location], replacing whatever was held for its locator.
  void put(WebworkStorageLocation location) {
    final entry = _entryForLocator(location.locator) ?? _create();
    entry.setString(KdbxKeyCommon.URL, PlainValue(location.locator));
    entry.setString(KdbxKeyCommon.TITLE, PlainValue(location.displayName));
  }

  /// Forgets the location at [locator], if any.
  ///
  /// Forgetting a location does not touch anything stored *at* it — the group
  /// is a list of places the shell offers, not a list of places the user is
  /// allowed to open.
  void remove(String locator) {
    final entry = _entryForLocator(locator);
    if (entry != null) settings.file.deleteEntry(entry);
  }

  KdbxEntry? _entryForLocator(String locator) {
    for (final entry in settings.entries(WebworkStorageLocation.groupName)) {
      if (entry.getString(KdbxKeyCommon.URL)?.getText() == locator) {
        return entry;
      }
    }
    return null;
  }

  KdbxEntry _create() {
    final target = settings.group(WebworkStorageLocation.groupName);
    final entry = KdbxEntry.create(settings.file, target);
    target.addEntry(entry);
    return entry;
  }
}
