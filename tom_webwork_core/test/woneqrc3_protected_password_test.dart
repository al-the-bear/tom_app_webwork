/// woneqrc3 — the password section's secret is a protected value in memory
/// (D10 §2.3), foreign KDBX fields survive a save (D10 §2.2), and the
/// protected clipboard reports its state for the D10 §5 countdown chip.
///
/// Until this todo the KDBX store decrypted the entry's `Password` into a
/// plain `String` under `content['password']`, which every `'$content'`, every
/// `jsonEncode`, every diagnostics field and the merge view's comparison could
/// read. Now the model holds a [WebworkProtectedValue]: the plaintext leaves it
/// through [WebworkProtectedValue.reveal] alone, equality is by digest, and
/// `toString()` is the mask. The tests below say what can no longer carry the
/// secret, and prove the store still round-trips it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

const idRoot = 'c3000000-0000-4000-8000-000000000001';
const idLogin = 'c3000000-0000-4000-8000-000000000002';
const idNote = 'c3000000-0000-4000-8000-000000000003';

/// Deliberately distinctive, so a leak is findable by substring.
const secret = 'hunter2-correct-horse-c3';
final t0 = DateTime.utc(2026, 10, 6, 9);

WebworkSection login({Object? password}) => WebworkSection(
      id: idLogin,
      headline: 'Bank',
      type: WebworkSectionType.password,
      categories: const ['finance'],
      created: t0,
      modified: t0,
      content: {
        'username': 'ada',
        'password': password ?? WebworkProtectedValue.of(secret),
        'url': 'https://bank.example',
        'notes': 'line one\nline two',
      },
    );

WebworkDocument doc({Object? password}) =>
    WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Vault',
        type: WebworkSectionType.container,
        created: t0,
        modified: t0,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: idLogin)),
          WebworkChild(ref: WebworkRef(sectionId: idNote)),
        ],
      ),
      login(password: password),
      WebworkSection(
        id: idNote,
        headline: 'Note',
        type: WebworkSectionType.text,
        created: t0,
        modified: t0,
        content: const {'text': 'original'},
      ),
    ]);

final creds = Credentials(ProtectedValue.fromString('c3-key'));
final store = WebworkKdbxStore();

KdbxEntry entryOf(KdbxFile file, String id) => file.body.rootGroup.entries
    .firstWhere((e) => webworkCanonicalFromKdbxUuid(e.uuid) == id);

/// A clock the test advances by hand (the shape `woneqr36` uses).
class _FakeClock {
  Duration now = Duration.zero;
  final _timers = <_FakeTimer>[];

  Timer create(Duration delay, void Function() callback) {
    final timer = _FakeTimer(now + delay, callback);
    _timers.add(timer);
    return timer;
  }

  Future<void> advance(Duration by) async {
    now += by;
    for (final timer in List.of(_timers)) {
      if (timer.isActive && timer.due <= now) timer.fire();
    }
    await Future<void>.delayed(Duration.zero);
  }
}

class _FakeTimer implements Timer {
  final Duration due;
  final void Function() _callback;
  bool _active = true;
  _FakeTimer(this.due, this._callback);
  void fire() {
    _active = false;
    _callback();
  }

  @override
  void cancel() => _active = false;
  @override
  bool get isActive => _active;
  @override
  int get tick => 0;
}

class _FakePort implements WebworkClipboardPort {
  String? text;
  @override
  Future<WebworkClipboardReceipt?> placeConcealed(String value) async {
    text = value;
    return WebworkClipboardReceipt(value);
  }

  @override
  Future<bool> clearIfHolding(WebworkClipboardReceipt receipt) async {
    if (text != receipt.text) return false;
    text = null;
    return true;
  }
}

void main() {
  group('WONEQRC3-1 WebworkProtectedValue', () {
    test('WONEQRC3-1a: reveal() is the one way to the plaintext, and gives it '
        'back exactly [1006]', () {
      final value = WebworkProtectedValue.of(secret);
      expect(value.reveal(), secret);
      expect(value.length, utf8.encode(secret).length);
      expect(value.isEmpty, isFalse);
      expect(WebworkProtectedValue.of('').isEmpty, isTrue);
      expect(WebworkProtectedValue.of('').reveal(), '');
      // Non-ASCII survives the byte masking.
      expect(WebworkProtectedValue.of('pässwörd ☃').reveal(), 'pässwörd ☃');
    });

    test('WONEQRC3-1b: toString() is the mask, never the secret [1006]', () {
      final value = WebworkProtectedValue.of(secret);
      expect('$value', isNot(contains(secret)));
      expect('$value', contains(webworkPasswordMask));
    });

    test('WONEQRC3-1c: equality and digest — the same secret in two values '
        'is equal, by SHA-256 of the text, with no plaintext compared [1006]',
        () {
      final a = WebworkProtectedValue.of(secret);
      final b = WebworkProtectedValue.of(secret);
      final c = WebworkProtectedValue.of('$secret!');
      expect(a, equals(b));
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(equals(c)));
      expect(a.digest, tomSha256OfText(secret),
          reason: "core's one hash, so a merge and a KDBX change check agree");
      expect(a.digest, hasLength(64));
    });
  });

  group('WONEQRC3-2 WebworkPasswordFields', () {
    test('WONEQRC3-2a: the typed view reads the D10 §2.1 fields and reveals '
        'through revealPassword() only [1006]', () {
      final fields = WebworkPasswordFields.of(login());
      expect(fields.username, 'ada');
      expect(fields.url, 'https://bank.example');
      expect(fields.notes, 'line one\nline two');
      expect(fields.password, WebworkProtectedValue.of(secret));
      expect(fields.revealPassword(), secret);
      expect(fields.foreignFields, isEmpty);
      expect(fields.attachmentCount, 0);
      expect(fields.preservedCount, 0);
    });

    test('WONEQRC3-2b: a String under "password" is refused, and the refusal '
        'names the section and not the value [1006]', () {
      final section = login(password: secret);
      expect(
        () => WebworkPasswordFields.of(section),
        throwsA(isA<StateError>()
            .having((e) => e.message, 'message', contains(idLogin))
            .having((e) => e.message, 'message', isNot(contains(secret)))),
      );
    });

    test('WONEQRC3-2c: toContent() round-trips, absent fields emit no key, '
        'and foreign metadata is names and a count [1006]', () {
      const fields = WebworkPasswordFields(
        username: 'ada',
        foreignFields: [
          WebworkForeignField('otp', protected: true),
          WebworkForeignField('Custom', protected: false),
        ],
        attachmentCount: 2,
      );
      final content = fields.toContent();
      expect(content.keys, ['username', 'foreignFields', 'attachments']);
      final back = WebworkPasswordFields.of(WebworkSection(
        id: idLogin,
        headline: 'x',
        type: WebworkSectionType.password,
        content: content,
      ));
      expect(back.foreignFields, fields.foreignFields);
      expect(back.attachmentCount, 2);
      expect(back.preservedCount, 4);
      expect(back.password, isNull);
      expect(back.revealPassword(), isNull);
    });
  });

  group('WONEQRC3-3 nothing but reveal() carries the secret', () {
    test('WONEQRC3-3a: the section codec withholds the body, so no fragment, '
        'history snapshot or merge map holds it [1006]', () {
      const codec = WebworkSectionCodec();
      final section = login();
      final fragment = codec.encode(section);
      expect(fragment, isNot(contains(secret)));
      expect(fragment, isNot(contains('ada')),
          reason: 'the whole body is withheld, not the secret alone');
      expect(codec.toMap(section).containsKey('content'), isFalse);
    });

    test('WONEQRC3-3b: an interpolated content map, a document change event '
        'and a diagnostics event show the mask [1006]', () {
      final document = doc();
      final events = <WebworkChangeEvent>[];
      document.changes.listen(events.add);
      document.updateContent(idLogin, {
        ...document.sections[idLogin]!.content,
        'username': 'ada2',
      });
      expect('${document.sections[idLogin]!.content}', isNot(contains(secret)));
      expect('${document.sections[idLogin]!.content}',
          contains(webworkPasswordMask));
      expect(events, isNotEmpty);
      for (final event in events) {
        expect('$event', isNot(contains(secret)));
      }
      final diagnostic = TomDiagnosticEvent(
        operation: 'test.leak',
        level: TomDiagnosticLevel.info,
        fields: {'content': document.sections[idLogin]!.content},
      );
      expect('$diagnostic', isNot(contains(secret)));
      expect('${diagnostic.fields}', isNot(contains(secret)));
    });

    test('WONEQRC3-3c: jsonEncode of a content map refuses rather than '
        'serializing the secret [1006]', () {
      expect(() => jsonEncode(login().content),
          throwsA(isA<JsonUnsupportedObjectError>()));
    });

    test('WONEQRC3-3d: the YAML writer, handed the map, writes the mask '
        '[1006]', () {
      final text = tomEmitYamlDocument(login().content);
      expect(text, isNot(contains(secret)));
    });
  });

  group('WONEQRC3-4 the KDBX store', () {
    test('WONEQRC3-4a: the entry\'s Password is a kdbx ProtectedValue on '
        'write and a WebworkProtectedValue on read [1006]', () async {
      final file = store.create(doc(), creds);
      final entry = entryOf(file, idLogin);
      expect(entry.getString(KdbxKeyCommon.PASSWORD), isA<ProtectedValue>());
      expect(entry.getString(KdbxKeyCommon.PASSWORD)!.getText(), secret);
      expect(entry.getString(keyNotes)!.getText(), 'line one\nline two');

      final loaded = store.read(await store.load(await store.saveBytes(file), creds));
      final back = loaded.sections[idLogin]!;
      expect(back.content['password'], isA<WebworkProtectedValue>());
      expect(back.content['password'], WebworkProtectedValue.of(secret));
      expect(WebworkPasswordFields.of(back).revealPassword(), secret);
      expect(back.content['username'], 'ada');
      expect(back.content['url'], 'https://bank.example');
      expect(back.content['notes'], 'line one\nline two');
      expect(back.categories, ['finance']);
      expect(back.content.containsKey('foreignFields'), isFalse);
      expect(back.content.containsKey('attachments'), isFalse);
    });

    test('WONEQRC3-4b: a String secret is refused before the file is touched, '
        'without the value in the error [1006]', () {
      expect(
        () => store.create(doc(password: secret), creds),
        throwsA(isA<StateError>()
            .having((e) => e.message, 'message', isNot(contains(secret)))),
      );
    });

    test('WONEQRC3-4c: a save that changed nothing of the password section '
        'pushes no history onto its entry [1006]', () async {
      // Through a save and a load first: the kdbx library snapshots an entry
      // on its first modification after a load, and never one it just created.
      final file = await store.load(
          await store.saveBytes(store.create(doc(), creds)), creds);
      final document = store.read(file);
      final before = entryOf(file, idLogin).history.length;
      store.writeInto(document, file);
      expect(entryOf(file, idLogin).history.length, before);
      // And one that changed it does — through the typed path.
      document.updateContent(idLogin, {
        ...document.sections[idLogin]!.content,
        'password': WebworkProtectedValue.of('$secret-rotated'),
      });
      store.writeInto(document, file);
      expect(entryOf(file, idLogin).history.length, before + 1);
      expect(entryOf(file, idLogin).getString(KdbxKeyCommon.PASSWORD)!.getText(),
          '$secret-rotated');
    });

    test('WONEQRC3-4d: foreign fields and an attachment are listed by name, '
        'their values never read into the model [1006]', () async {
      final file = store.create(doc(), creds);
      final entry = entryOf(file, idLogin);
      entry.setString(KdbxKey('otp'), ProtectedValue.fromString('JBSWY3DPEHPK3PXP'));
      entry.setString(KdbxKey('Custom Field'), PlainValue('custom-value-c3'));
      entry.createBinary(
        isProtected: false,
        name: 'cert.pem',
        bytes: Uint8List.fromList(utf8.encode('-----BEGIN CERT c3-----')),
      );
      final loaded = store.read(await store.load(await store.saveBytes(file), creds));
      final fields = WebworkPasswordFields.of(loaded.sections[idLogin]!);
      expect(fields.foreignFields, [
        const WebworkForeignField('otp', protected: true),
        const WebworkForeignField('Custom Field', protected: false),
      ]);
      expect(fields.attachmentCount, 1);
      expect(fields.preservedCount, 3);
      final content = '${loaded.sections[idLogin]!.content}';
      expect(content, isNot(contains('JBSWY3DPEHPK3PXP')));
      expect(content, isNot(contains('custom-value-c3')));
      expect(content, isNot(contains('BEGIN CERT')));
      expect(content, isNot(contains(secret)));
    });

    test('WONEQRC3-4e: editing another section and saving leaves the '
        'foreign fields and the attachment byte-identical, and the password '
        'entry untouched [1006]', () async {
      final seeded = store.create(doc(), creds);
      final seededEntry = entryOf(seeded, idLogin);
      seededEntry.setString(
          KdbxKey('otp'), ProtectedValue.fromString('JBSWY3DPEHPK3PXP'));
      seededEntry.setString(KdbxKey('Custom Field'), PlainValue('custom-value-c3'));
      final certBytes = Uint8List.fromList(utf8.encode('-----BEGIN CERT c3-----'));
      seededEntry.createBinary(
          isProtected: true, name: 'cert.pem', bytes: certBytes);
      final bytes = await store.saveBytes(seeded);

      // Open, edit the note, save, reopen.
      final file = await store.load(bytes, creds);
      final document = store.read(file);
      final historyBefore = entryOf(file, idLogin).history.length;
      document.updateContent(idNote, {'text': 'edited'});
      store.writeInto(document, file);
      final reopened = await store.load(await store.saveBytes(file), creds);
      final entry = entryOf(reopened, idLogin);

      expect(entry.getString(KdbxKey('otp')), isA<ProtectedValue>());
      expect(entry.getString(KdbxKey('otp'))!.getText(), 'JBSWY3DPEHPK3PXP');
      expect(entry.getString(KdbxKey('Custom Field'))!.getText(),
          'custom-value-c3');
      final binaries = entry.binaryEntries.toList();
      expect(binaries, hasLength(1));
      expect(binaries.single.key.key, 'cert.pem');
      expect(binaries.single.value.value, certBytes);
      expect(binaries.single.value.isProtected, isTrue);
      expect(entry.getString(KdbxKeyCommon.PASSWORD)!.getText(), secret);
      expect(entry.history.length, historyBefore,
          reason: 'the password entry was not rewritten');
      expect(store.read(reopened).sections[idNote]!.content['text'], 'edited');
    });
  });

  group('WONEQRC3-5 the protected clipboard reports its state', () {
    late _FakePort port;
    late _FakeClock clock;
    late WebworkProtectedClipboard service;
    late List<WebworkProtectedClipboardState> seen;

    setUp(() {
      port = _FakePort();
      clock = _FakeClock();
      service = WebworkProtectedClipboard(
        port: port,
        clearAfter: () => const Duration(seconds: 30),
        timer: clock.create,
      );
      seen = [];
      service.states.listen(seen.add);
    });

    test('WONEQRC3-5a: a copy arms with its delay; the expiry clears [1006]',
        () async {
      expect(service.state.armed, isFalse);
      await service.copy(secret);
      expect(service.state.armed, isTrue);
      expect(service.state.clearAfter, const Duration(seconds: 30));
      expect(seen.last.armed, isTrue);
      expect('${seen.last}', isNot(contains(secret)));
      await clock.advance(const Duration(seconds: 30));
      expect(service.state.armed, isFalse);
      expect(seen.last.armed, isFalse);
      expect(port.text, isNull);
    });

    test('WONEQRC3-5b: a second copy supersedes — cleared then armed again '
        '— and clearNow and dispose both end in cleared [1006]', () async {
      await service.copy('one');
      await service.copy('two');
      expect(seen.map((s) => s.armed).toList(), [true, false, true]);
      await service.clearNow();
      expect(service.state.armed, isFalse);
      await service.copy('three');
      service.dispose();
      expect(service.state.armed, isFalse);
    });
  });
}

final keyNotes = WebworkKdbxStore.keyNotes;
