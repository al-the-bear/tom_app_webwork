/// woneqr50 item 2 — D12 §2.1: the KDBX document store refuses a container
/// that lacks either `webwork.rootEntry` or `webwork.formatVersion`, with a
/// [WebworkForeignContainerException] naming the file.
///
/// The first case is a **real KeePass database**: made by `package:kdbx`
/// itself, holding one ordinary password entry and none of Webwork's meta
/// data — the file a user who named a KeePass database `*.webwork.kdbx` would
/// hand Webwork. The markers are inside the encrypted body, so the refusal is
/// met after the key has opened the file, which is where the store meets it.
///
/// **Deadline.** Each container runs a key derivation.
@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

const _locator = '/home/ana/vault.webwork.kdbx';
const _root = '50000000-0000-4000-8000-000000000001';

final _key = Credentials(ProtectedValue.fromString('woneqr50'));

/// A KeePass database as KeePass would write it: one group, one entry with
/// a title, a user name and a password — and no `webwork.*` anything.
Future<KdbxFile> _keePassDatabase() async {
  final format = KdbxFormat();
  final file = format.create(_key, 'Passwords');
  final entry = KdbxEntry.create(file, file.body.rootGroup)
    ..setString(KdbxKeyCommon.TITLE, PlainValue('Mail'))
    ..setString(KdbxKeyCommon.USER_NAME, PlainValue('ana'))
    ..setString(KdbxKeyCommon.PASSWORD, ProtectedValue.fromString('s3cret'));
  file.body.rootGroup.addEntry(entry);
  // Through the bytes, as a file on disk is met.
  return format.read(await file.save(), _key);
}

/// A Webwork container, sealed and re-read, with [drop] removed from its meta.
Future<KdbxFile> _webworkWithout(String drop) async {
  final store = WebworkKdbxStore();
  final doc = WebworkDocument.of(rootId: _root, sections: [
    WebworkSection(
      id: _root,
      headline: 'Handbook',
      type: WebworkSectionType.container,
    ),
  ]);
  final file =
      await store.load(await store.saveBytes(store.create(doc, _key)), _key);
  file.body.meta.customData.remove(drop);
  return file;
}

Matcher _foreign(List<String> naming) =>
    isA<WebworkForeignContainerException>()
        .having((e) => e.location, 'location', _locator)
        .having((e) => e.message, 'message',
            allOf([for (final key in naming) contains(key)]))
        .having((e) => e.toString(), 'toString', contains(_locator));

void main() {
  group('WONEQR50-2 a container without the Webwork markers is refused', () {
    test('WONEQR50-2a: a real KeePass database with a plain entry is refused, '
        'naming the file and both missing keys [1004]', () async {
      final file = await _keePassDatabase();
      expect(file.body.rootGroup.entries, hasLength(1),
          reason: 'the fixture is a database with a real entry, not an empty '
              'file — an empty one would prove less');
      expect(
        () => WebworkKdbxStore().read(file, locator: _locator),
        throwsA(_foreign([
          WebworkKdbxStore.keyRootEntry,
          WebworkKdbxStore.keyFormatVersion,
        ])),
      );
    });

    test('WONEQR50-2b: a container missing only webwork.formatVersion is '
        'refused — the version is never defaulted [1004]', () async {
      final file = await _webworkWithout(WebworkKdbxStore.keyFormatVersion);
      expect(
        () => WebworkKdbxStore().read(file, locator: _locator),
        throwsA(_foreign([WebworkKdbxStore.keyFormatVersion])),
      );
    });

    test('WONEQR50-2c: a container missing only webwork.rootEntry is refused '
        '[1004]', () async {
      final file = await _webworkWithout(WebworkKdbxStore.keyRootEntry);
      expect(
        () => WebworkKdbxStore().read(file, locator: _locator),
        throwsA(_foreign([WebworkKdbxStore.keyRootEntry])),
      );
    });

    test('WONEQR50-2d: the refusal is a format exception, and placing it keeps '
        'it a foreign container [1004]', () async {
      const refusal = WebworkForeignContainerException('not a Webwork container');
      expect(refusal, isA<WebworkFormatException>(),
          reason: 'every caller that reports a broken container reports this');
      final placed = refusal.at(location: _locator, sectionId: _root);
      expect(placed, isA<WebworkForeignContainerException>());
      expect(placed.location, _locator);
    });

    test('WONEQR50-2e: a container carrying both markers reads [1004]',
        () async {
      final store = WebworkKdbxStore();
      final file = await _webworkWithout('webwork.nothing');
      final doc = store.read(file, locator: _locator);
      expect(doc.rootId, _root);
      expect(doc.formatVersion, WebworkDocument.currentFormatVersion);
    });
  });
}
