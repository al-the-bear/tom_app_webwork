/// The compiled form of the `## Example` section in `../README.md`.
///
/// Every `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so — a snippet that is only displayed has not been shown to
/// compile.
library;

// ignore_for_file: avoid_print

import 'package:tom_webwork_documents/tom_webwork_documents.dart';

void main() {
  const codec = WebworkBlocksCodec();

  // A text section's `content` map — YAML on disk, the editor's block JSON in
  // memory, converted losslessly in both directions.
  final document = codec.documentFromContent({
    'format': 'appflowy-doc/1',
    'blocks': [
      {
        'type': 'paragraph',
        'data': {
          'delta': [
            {'insert': 'Hello '},
            {
              'insert': 'Webwork',
              'attributes': {'bold': true},
            },
          ],
        },
      },
    ],
  });

  print(document.root.children.first.type); // paragraph
  print(codec.contentFromDocument(document)['format']); // appflowy-doc/1
}
