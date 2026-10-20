/// The compiled form of the `## Example` section in `../README.md`.
///
/// Every `dart` fence in that section appears here verbatim, and
/// `wonecodeprpb4_package_readme_test.dart` fails if it stops doing so. The
/// point is the one D-WONECODEPRP4-1 makes one level up: a library whose use is
/// only *described* has not been shown to be usable, and a snippet that is only
/// *displayed* has not been shown to compile.
///
/// Run it with `dart run example/readme_example.dart`.
library;

// ignore_for_file: avoid_print

import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';

Future<void> main() async {
  final doc = WebworkDocument(rootId: idRoot)
    ..createSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      categories: const ['project-alpha'],
    );

  const store = WebworkBundleStore();
  final medium = TomMemoryBundleMedium();
  await store.save(doc, medium);

  // One file per section, plus the root manifest. The filename carries the
  // headline so a human can find it; the reference key stays the UUID.
  print(await medium.listFiles()); // [handbook--00000000.webwork.yaml, webwork.yaml]
  print((await store.load(medium)).sections[idRoot]!.headline); // Handbook
}
