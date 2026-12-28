/// The office editor's password host of the desktop application (webwork
/// 07_woneb17; WF-5 / FQ-2 (a)): Webwork's [WebworkOfficePasswordStore] as
/// the LibreOfficeKit editor's `TomOfficePasswords` and
/// `TomOfficePasswordKeeper`. A file section of a KDBX document opens with
/// its remembered password and its prompt offers *Remember in this
/// document*; a YAML bundle's, or a file outside the documents, gets
/// nothing.
library;

import 'package:tom_forge_office_lok/tom_forge_office_lok.dart'
    show TomOfficePasswordKeeper, TomOfficePasswordPlace, TomOfficePasswords;
import 'package:tom_webwork_ui/tom_webwork_ui.dart'
    show WebworkOfficePasswordStore;

/// [store] as the office editor's password host.
class WebworkDesktopOfficePasswords
    implements TomOfficePasswords, TomOfficePasswordKeeper {
  /// The host over [store].
  WebworkDesktopOfficePasswords(this.store);

  /// Where the passwords are remembered.
  final WebworkOfficePasswordStore store;

  @override
  Future<String?> passwordFor(String document, {required bool toModify}) =>
      store.passwordFor(document, toModify: toModify);

  // A remembered password that did not fit stays until the user types the
  // one that does: the prompt says so and offers to replace it.
  @override
  void passwordFitted(
    String document, {
    required bool toModify,
    required bool fitted,
  }) {}

  @override
  TomOfficePasswordPlace? placeOf(String document) {
    final place = store.placeOf(document);
    return place == null
        ? null
        : TomOfficePasswordPlace(
            headline: place.headline,
            container: place.document,
          );
  }

  @override
  Future<void> remember(
    String document, {
    required String password,
    required bool toModify,
  }) => store.remember(document, password: password, toModify: toModify);
}
