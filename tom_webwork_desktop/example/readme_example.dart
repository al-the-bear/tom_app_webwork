/// The compiled form of the `## Example` section in `../README.md`.
///
/// Every `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so — a snippet that is only displayed has not been shown to
/// compile.
library;

// ignore_for_file: avoid_print

import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_reusable_ui/desktop.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Opens this device's settings container and binds it to a hosted document
/// state — what each desktop host does once, after its first frame.
///
/// [directory] is the host's device-local directory: the standalone app's
/// app-support directory, or the one the Forge host hands its module.
Future<WebworkAppSettings> bindDesktopSettings(
  WebworkAppState app,
  WebworkKeyProvider documentKeys,
  String directory,
) async {
  // The D3 §1.4 bootstrap mints the container's key into the platform keychain
  // on first launch; only its handle goes in the plaintext device file.
  final settings = await WebworkAppSettings.local(
    keys: documentKeys,
    secrets: const WebworkPlatformSecretStore(),
    directory: directory,
  );
  await settings.hydrate();

  // The `keys` group lives inside the container, so the key controller moves
  // onto it once the container is open — carrying across any key it was told
  // to remember while the container was still opening — and every key it is
  // told to remember from now on is committed there.
  final keyStore = settings.keyStore;
  if (keyStore != null) await app.keys.adoptStore(keyStore);

  // Each D3 §1.2 group is adopted (read, not written back) and its write path
  // bound, so a Settings-panel edit is saved rather than only applied.
  app.preferences
    ..adopt(settings.preferences)
    ..persist = settings.persistPreferences;
  app.ai.adoptSettings(settings.ai);
  app.scripts.adoptSettings(settings.scripting);
  return settings;
}

/// The host's two output capabilities, as the shell's flows take them: the
/// clipboard bound to the runners' channel, and tom_reusable_ui's print path.
Future<void> copyAndPrint(String html, String text) async {
  // Both D5 §7 flavours in one act; the answer says what the platform took.
  final placed = await webworkRichClipboard.place(html: html, text: text);
  print(placed); // TomClipboardPlacement.both on macOS, Linux and Windows

  // The §8 rendering, handed to the platform's own print pipeline.
  print(await tomPrintHtmlWithPlatform('Handbook', html));
}
