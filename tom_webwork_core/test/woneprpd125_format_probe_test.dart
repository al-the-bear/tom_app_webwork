/// woneprpd125 — D12 §2.1's content probe: the extension selects a form, the
/// bytes confirm it, and a plain KeePass database is never claimed.
library;

import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _kdbx = [0x03, 0xD9, 0xA2, 0x9A, 0x67, 0xFB, 0x4B, 0xB5, 0x01, 0x00];

List<int> _zip(Map<String, String> files) {
  final archive = Archive();
  for (final e in files.entries) {
    final data = utf8.encode(e.value);
    archive.addFile(ArchiveFile(e.key, data.length, data));
  }
  return ZipEncoder().encode(archive);
}

void main() {
  final bundleZip = _zip({'webwork.yaml': 'webwork:\n  version: "1.0"\n'});
  final plainZip = _zip({'readme.txt': 'hello'});
  final text = utf8.encode('just some text, of no form at all');

  group('WONEPRPD125 the content probe', () {
    test('WONEPRPD125-C1: each single-file form is claimed by its bytes '
        '[0930]', () {
      expect(WebworkDocumentFormat.probe('a/doc.webwork.zip', bundleZip),
          WebworkDocumentFormat.zipBundle);
      expect(WebworkDocumentFormat.probe('a/doc.webwork.kdbx', _kdbx),
          WebworkDocumentFormat.kdbx);
      expect(WebworkDocumentFormat.probe('A/DOC.WEBWORK.KDBX', _kdbx),
          WebworkDocumentFormat.kdbx, reason: 'the extension is case-blind');
    });

    test('WONEPRPD125-C2: a plain KeePass database is declined [0930]', () {
      expect(WebworkDocumentFormat.probe('vault/passwords.kdbx', _kdbx), isNull,
          reason: 'a KeePass database is TomPass\'s, not Webwork\'s');
    });

    test('WONEPRPD125-C3: a mis-named file is judged by its bytes, not its '
        'name [0930]', () {
      expect(WebworkDocumentFormat.probe('doc.webwork.zip', _kdbx), isNull,
          reason: 'KDBX bytes under a zip name');
      expect(WebworkDocumentFormat.probe('doc.webwork.kdbx', bundleZip), isNull,
          reason: 'zip bytes under a KDBX name');
      expect(WebworkDocumentFormat.probe('doc.webwork.zip', plainZip), isNull,
          reason: 'a zip that holds no bundle manifest is not a bundle');
      expect(WebworkDocumentFormat.probe('doc.webwork.kdbx', text), isNull);
      expect(WebworkDocumentFormat.probe('doc.webwork.zip', text), isNull);
      expect(
          WebworkDocumentFormat.probe(
              'doc.webwork.zip', [0x50, 0x4B, 0x03, 0x04, 0, 0]),
          isNull,
          reason: 'a truncated zip is refused, not thrown');
    });

    test('WONEPRPD125-C4: none of the forms, and the directory form, answer '
        'null [0930]', () {
      expect(WebworkDocumentFormat.probe('notes.md', text), isNull);
      expect(WebworkDocumentFormat.probe('archive.zip', bundleZip), isNull);
      expect(WebworkDocumentFormat.probe('doc.webwork', bundleZip), isNull,
          reason: 'a directory bundle has no bytes to probe');
    });
  });
}
