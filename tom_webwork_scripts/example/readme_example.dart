/// The compiled form of the `## Example` section in `../README.md`.
///
/// Every `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so — a snippet that is only displayed has not been shown to
/// compile.
///
/// `openTheDocument` is the one thing the README elides, because *which*
/// document a run is scoped to is the host's business and never the script's.
/// It is defined below so this file runs: `dart run example/readme_example.dart`
/// tags the one section and prints the D32 §7.6 run record.
library;

// ignore_for_file: avoid_print

import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

Future<void> main(List<String> args) async {
  final WebworkDocument document = openTheDocument();
  const program = '''
import 'package:webwork/webwork.dart';

int main() {
  var tagged = 0;
  for (var slot in document.root.children.toList()) {
    // Null when the slot points into another document, which a run scoped to
    // one document cannot reach.
    var section = slot.target;
    if (section != null) {
      section.setCategories(['reviewed']);
      tagged = tagged + 1;
    }
  }
  return tagged;
}
''';

  // Whoever builds the host releases it. It keeps a worker isolate resident
  // between runs, and a process does not exit while one is alive.
  final host = WebworkD4rtScriptHost();
  try {
    final result = await host.run(WebworkScriptRun(
      document: document,
      source: WebworkScriptSource(
        source: program,
        sourceHash: webworkScriptSourceHash(program),
      ),
    ));

    if (!result.ok) {
      print('${result.status.name}: ${result.error!.message}');
    }
    print(result.record.toDiagnostics());
  } finally {
    await host.dispose();
  }
}

/// A two-section document for the run above to walk: a container root with one
/// text child, which is the smallest shape whose `children` is not empty.
WebworkDocument openTheDocument() {
  const rootId = '00000000-0000-4000-8000-000000000001';
  const childId = '00000000-0000-4000-8000-000000000002';
  return WebworkDocument(rootId: rootId)
    ..createSection(
      id: rootId,
      type: WebworkSectionType.container,
      headline: 'Handbook',
    )
    ..createSection(
      id: childId,
      type: WebworkSectionType.text,
      headline: 'Chapter 1',
      parentId: rootId,
    );
}
