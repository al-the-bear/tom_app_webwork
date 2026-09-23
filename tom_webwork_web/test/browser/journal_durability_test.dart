/// woneprpc117 — does an edit made offline actually survive a page reload?
///
/// The item's third DONE-WHEN clause, and the one nothing checked. The web root
/// has built a `WebworkMediumCommitJournal` over `localStorage` since it was
/// written, but **every test of it ran on the VM**, where
/// `session_storage_stub.dart` substitutes a `MemoryBundleMedium`. That stub is
/// the honest stand-in for "what durable browser storage does this process
/// have" — it is not a bug — but it means the suite proved the journal works
/// over a *volatile* medium, which is precisely the failure `woneprpb32`
/// removed from the engine, reappearing one layer down in the harness.
///
/// So this file runs in a real browser (`--platform chrome`), where the
/// conditional import selects `session_storage_web.dart` and `localStorage` is
/// real. A VM run **skips** it, which is why the suite also carries a driver
/// that invokes this file on Chrome and fails if it does not pass — a browser
/// test nobody runs is the same defect as no browser test.
///
/// **What a "page reload" is here.** Both the journal *and the medium* are
/// dropped and rebuilt over the same namespace. Rebuilding only the journal
/// would prove nothing: `WebworkMediumCommitJournal` holds no state between
/// calls, so it would pass over a medium that had kept everything in a field.
///
/// **What this file deliberately does not do** is drive `WebworkSyncEngine`.
/// Delivery is platform-neutral and covered in `tom_webwork_core`; re-testing
/// it here would need a second fake of `WebworkSyncUnit` and would assert
/// nothing about the browser. What *is* browser-specific is the handoff: after
/// a reload the entry is back, with its changeset bytes intact, which is
/// exactly the input replay consumes.
@TestOn('browser')
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_web/src/session_storage.dart';

Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

/// A fresh journal over a fresh medium at [namespace] — a new page load.
WebworkMediumCommitJournal reopen(String namespace) =>
    WebworkMediumCommitJournal(medium: openBrowserMedium(namespace));

/// Clears everything this origin holds under [namespace], so a re-run starts
/// where the first run did. `localStorage` outlives the test process, which is
/// the whole point of the file and also the reason it must clean up.
Future<void> wipe(String namespace) async {
  final medium = openBrowserMedium(namespace);
  for (final path in await medium.listFiles()) {
    await medium.delete(path);
  }
}

void main() {
  group('WONEPRPC117 an offline edit survives a page reload', () {
    const ns = 'webwork.test.journal';

    setUp(() => wipe(ns));
    tearDown(() => wipe(ns));

    test('WONEPRPC117-B1: the browser half of the import is what is running '
        '[0923]', () {
      // Anti-vacuity, and the reason this file exists: on the VM the same call
      // returns a `MemoryBundleMedium` and every assertion below still passes
      // while proving nothing about durability.
      expect(openBrowserMedium(ns).runtimeType.toString(),
          'BrowserStorageBundleMedium');
    });

    test('WONEPRPC117-B2: a queued commit is still there after a reload '
        '[0923]', () async {
      final before = reopen(ns);
      final entry = await before.append(
        locator: 'github:acme/handbook/notes.webwork.zip',
        changeset: WebworkChangeset.singleFile(bytes('the offline edit')),
        baseHead: 'head-1',
        version: 1,
      );
      expect((await before.pending()), hasLength(1));

      // The tab closes. Both objects go; only the origin's storage remains.
      final after = reopen(ns);
      final pending = await after.pending();

      expect(pending, hasLength(1),
          reason: 'the journal exists to survive exactly this');
      expect(pending.single.sequence, entry.sequence);
      expect(pending.single.locator,
          'github:acme/handbook/notes.webwork.zip');
      expect(pending.single.baseHead, 'head-1');
      // The bytes are the point. An entry that survived as a locator and lost
      // its changeset is a queue that knows what it owes and not what to send.
      expect(
        utf8.decode(pending.single.changeset.writes.values.single),
        'the offline edit',
      );
    });

    test('WONEPRPC117-B3: completing it durably drains it, so a reload does '
        'not resurrect delivered work [0923]', () async {
      final before = reopen(ns);
      final entry = await before.append(
        locator: 'github:acme/handbook/notes.webwork.zip',
        changeset: WebworkChangeset.singleFile(bytes('delivered')),
        baseHead: 'head-1',
        version: 1,
      );

      // Delivered on the next tick: the replay path completes the entry.
      await reopen(ns).complete(entry.sequence);

      expect(await reopen(ns).pending(), isEmpty,
          reason: 'a redelivery after every reload would be worse than a lost '
              'queue — it would keep re-pushing work already on the remote');
      // A drained journal keeps no file at all, so nothing is left to misread.
      expect(await openBrowserMedium(ns).listFiles(), isEmpty);
    });

    test('WONEPRPC117-B4: two namespaces in one origin do not collide [0923]',
        () async {
      // This origin holds more than the journal: the D11 §7.3 annotation
      // queues ride the same storage. They are separated by the namespace
      // prefix alone, so that prefix is load-bearing rather than cosmetic.
      const other = 'webwork.test.annotations';
      addTearDown(() => wipe(other));
      await wipe(other);

      await reopen(ns).append(
        locator: 'a.webwork',
        changeset: WebworkChangeset.singleFile(bytes('journal')),
        baseHead: null,
        version: 1,
      );
      await reopen(other).append(
        locator: 'b.webwork',
        changeset: WebworkChangeset.singleFile(bytes('annotations')),
        baseHead: null,
        version: 1,
      );

      expect((await reopen(ns).pending()).single.locator, 'a.webwork');
      expect((await reopen(other).pending()).single.locator, 'b.webwork');

      // And neither medium *sees* the other's files. `listFiles` is what a
      // caller enumerates a store with, so a medium that reported keys from
      // across the origin would hand the journal the annotation queue's
      // entries — and strip the wrong number of characters off their names
      // on the way.
      expect(await openBrowserMedium(ns).listFiles(), hasLength(1));
      expect(await openBrowserMedium(other).listFiles(), hasLength(1));

      // And clearing one leaves the other, which is what a shared origin
      // requires and what a shared *key* would silently break.
      await reopen(ns).clear();
      expect(await reopen(ns).pending(), isEmpty);
      expect((await reopen(other).pending()).single.locator, 'b.webwork');
    });

    test('WONEPRPC117-B5: bytes survive the base64 round trip unchanged '
        '[0923]', () async {
      // `localStorage` holds strings, so the medium base64s on the way in and
      // out. A changeset is arbitrary bytes — a zip bundle, a PNG asset — and
      // a medium that mangled non-UTF-8 would corrupt exactly the payloads
      // that cannot be eyeballed.
      final raw = Uint8List.fromList([0, 1, 2, 250, 251, 252, 253, 254, 255]);
      await reopen(ns).append(
        locator: 'a.webwork',
        changeset: WebworkChangeset.singleFile(raw),
        baseHead: null,
        version: 1,
      );

      final back = (await reopen(ns).pending()).single;
      expect(back.changeset.writes.values.single, raw);
    });
  });
}
