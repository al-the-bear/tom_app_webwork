/// woneqr54 — the D28 residuals the wave-1 conformance pass found (F19 rows
/// 4–7, 14; S14), each closed by a test that runs offline.
///
/// * **WONEQR54-1** — §5 `keepModifiedOverDelete` settles silently through the
///   loop: the edit survives, no §8.4 record, the document never `conflicted`.
/// * **WONEQR54-2** — §6: two devices with a same-section divergence hold
///   byte-identical documents once each has synced twice — preferences,
///   version and §8.4 records included.
/// * **WONEQR54-4** — §6 / D-D28-4: ten rapid edits to one section are one push.
/// * **WONEQR54-5** — §4: on a fake clock the scheduler fires at the configured
///   `pollInterval` and backs off by the configured `sync.backoff`.
/// * **WONEQR54-6** — §9 / §10: no recorded request and no stored git object
///   carries key material — passphrase, key file, token outside its header —
///   or a KDBX container's plaintext.
/// * **WONEQR54-9** — S14: the cursor is compared for equality only, a push
///   trigger only starts a cycle, and `syncNow` takes nothing from its caller.
///
/// Items 3, 7 (the desktop root) and 8 (the settings section) are UI- and
/// app-level and live in `tom_webwork_app` and `tom_webwork_ui`.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import 'package:tom_github_api/testing.dart';
import 'package:tom_core_storage/testing.dart';
import 'support/github_live.dart' show CountingHttpClient, GitHubRequestRecord;
import 'support/section_fixtures.dart';
import 'support/sync_devices.dart';

const _slug = 'al-the-bear/woneqr54';

void main() {
  // ── 1. §5 keepModifiedOverDelete, through the loop ──────────────────────

  group('item 1 — delete-vs-modify settles silently', () {
    test('WONEQR54-1: a delete on one device and an edit on the other keep the '
        'edit on both, with no conflict, no record and no conflicted state '
        '[1005]', () async {
      final remote = TomMemoryRemote();
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.document.detachSection(idTasks);
      await a.engine.syncNow();
      b.edit(idTasks, 'b kept typing', when: at(4));

      // B merges ours = edit against theirs = deletion.
      final merged = await b.engine.syncNow();
      expect(merged.conflicts, isEmpty);
      expect(
        merged.state,
        TomSyncState.clean,
        reason:
            'D28 §5: only the conflict class moves a document to '
            'conflicted',
      );
      expect(b.document.conflicts, isEmpty, reason: 'no §8.4 record');
      expect(b.document.sections[idTasks]!.content['text'], 'b kept typing');

      // And A, whose side was the deletion, gets the edit back silently.
      final pulled = await a.engine.syncNow();
      expect(pulled.conflicts, isEmpty);
      expect(pulled.state, TomSyncState.clean);
      expect(a.document.sections[idTasks]!.content['text'], 'b kept typing');
      expect(a.document.conflicts, isEmpty);
      expect(await bytesDiffer(a.document, b.document), isEmpty);
    });
  });

  // ── 2. §6 byte-identical convergence ────────────────────────────────────

  group('item 2 — two devices converge byte for byte', () {
    test('WONEQR54-2: a same-section divergence auto-settles, and after each '
        'device has synced twice the two serialized documents are identical '
        '[1005]', () async {
      final remote = TomMemoryRemote();
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      // A preference, so the manifest's `preferences:` block is part of what
      // has to agree, not an empty mapping on both sides.
      a.document.updatePreferences(WebworkPreferences.aiGroup, {
        WebworkPreferences.aiEnabledKey: false,
      });
      a.edit(idIntro, 'a intro', when: at(1));
      b.edit(idIntro, 'b intro', when: at(5));
      b.edit(idTasks, 'b tasks', when: at(6));
      expect(
        await bytesDiffer(a.document, b.document),
        isNotEmpty,
        reason: 'the devices must genuinely diverge',
      );

      for (var round = 0; round < 2; round++) {
        await a.engine.syncNow();
        await b.engine.syncNow();
      }

      expect(
        await bytesDiffer(a.document, b.document),
        isEmpty,
        reason: 'D28 §6: byte-identical, manifest and all',
      );

      // What "byte-identical" covered — asserted, so a serialization that
      // dropped any of them could not pass by comparing two empty fields.
      final bytes = await documentBytes(a.document);
      final manifest = utf8.decode(bytes[WebworkBundleStore.manifestFileName]!);
      expect(
        a.document.sections[idIntro]!.content['text'],
        'b intro',
        reason: 'the newer edit won',
      );
      expect(a.document.sections[idTasks]!.content['text'], 'b tasks');
      expect(a.document.version, b.document.version);
      // A save stamps the next version, so the serialized one is the held one
      // plus one — on both devices, since both hold the same.
      expect(manifest, contains('version: ${a.document.version + 1}'));
      expect(manifest, contains('ai:'));
      expect(manifest, contains('conflicts:'));
      expect(manifest, contains(idIntro));
      expect(
        a.document.conflictFor(idIntro),
        isNotNull,
        reason:
            'the §8.4 record travelled to the device that did not '
            'merge',
      );
      expect(
        bytes.keys.where((path) => path.startsWith('.history/$idIntro/')),
        hasLength(1),
        reason: 'the loser the record names is part of the document',
      );
      expect(
        b.engine.state,
        TomSyncState.conflicted,
        reason: 'the merging device surfaces the conflict for review',
      );
    });
  });

  // ── 4. §6 coalescing ────────────────────────────────────────────────────

  group('item 4 — edits coalesce', () {
    test('WONEQR54-4: ten rapid edits to one section are one push of the final '
        'state [1005]', () async {
      final remote = TomMemoryRemote();
      final device = await seedRemote(remote);
      addTearDown(device.engine.dispose);
      final commitsBefore = remote.commits.length;

      for (var n = 1; n <= 10; n++) {
        device.edit(idIntro, 'draft $n', when: at(n));
      }
      expect(device.engine.state, TomSyncState.dirty);
      expect(
        remote.commits.length,
        commitsBefore,
        reason: 'an edit is not a push',
      );

      final status = await device.engine.syncNow();

      expect(status.state, TomSyncState.clean);
      expect(
        remote.commits.length,
        commitsBefore + 1,
        reason: 'D-D28-4: the loop pushes the working copy, not a queue',
      );
      final stored = await device.store.open(locator);
      expect(stored.document.sections[idIntro]!.content['text'], 'draft 10');

      // And a further cycle with nothing new costs no commit.
      await device.engine.syncNow();
      expect(remote.commits.length, commitsBefore + 1);
    });
  });

  // ── 5. §4 the timer on a fake clock ─────────────────────────────────────

  group('item 5 — the scheduler timer', () {
    test(
      'WONEQR54-5: the timer fires at the configured pollInterval, and a '
      'throttled backend backs off by the configured sync.backoff [1005]',
      () {
        fakeAsync((async) {
          final start = DateTime.utc(2026, 10, 5, 9);
          DateTime clock() => start.add(async.elapsed);

          final server = FakeGitHubServer()..repo(_slug);
          final requests = <String>[];
          final storage = TomGitHubStorage.withClient(
            GitHubApiClient(
              token: 'test-token',
              httpClient: _Tap(server.client, requests),
              baseUrl: FakeGitHubServer.baseUrl,
              retryPolicy: GitHubRetryPolicy.none,
              minMutativeInterval: Duration.zero,
            ),
            clock: clock,
          )..jitterSource = () => 0;
          final store = WebworkDocumentStore(
            backends: [storage],
            codecs: const [WebworkBundleDocumentCodec()],
          );
          final open = WebworkOpenDocument(
            locator: 'github:$_slug/timer.webwork',
            document: seedDoc(),
          );
          store.save(open, now: start).ignore();
          async.flushMicrotasks();
          expect(open.head, isNotNull, reason: 'the seed save landed');

          const poll = Duration(seconds: 120);
          const throttle = Duration(minutes: 7);
          final scheduler = TomSyncScheduler(
            clock: clock,
            policy: WebworkSyncSettings(
              pollInterval: poll,
              backoff: const TomBackoffPolicy(
                throttleFallback: throttle,
                blockFallback: Duration(minutes: 30),
                jitterPercent: 0,
              ),
            ),
          );
          final engine = TomSyncEngine(
            unit: WebworkDocumentSyncUnit(store: store, open: open),
            journal: TomMemoryCommitJournal(),
            clock: clock,
          );
          scheduler.add(engine);
          requests.clear();
          int headReads() => requests
              .where((r) => r == 'GET /repos/$_slug/git/ref/heads/main')
              .length;

          scheduler.start();
          expect(scheduler.isPolling, isTrue);

          // The configured interval, to the second — not the 300 s default.
          async.elapse(poll - const Duration(seconds: 1));
          expect(headReads(), 0);
          async.elapse(const Duration(seconds: 1));
          expect(headReads(), 1, reason: 'first tick at pollInterval');
          async.elapse(poll - const Duration(seconds: 1));
          expect(headReads(), 1);
          async.elapse(const Duration(seconds: 1));
          expect(headReads(), 2, reason: 'and every pollInterval after it');

          // A secondary throttle that states no wait: the backend chooses one,
          // and the choice is the configured fallback.
          server.canned.add(secondaryRateLimited());
          async.elapse(poll);
          expect(headReads(), 3, reason: 'the refused read');
          expect(scheduler.deferredUntil, clock().add(throttle));
          expect(engine.status.rateLimitKind, TomRateLimitKind.throttle);

          // Backed off: no read at the next pollInterval, nor until the wait
          // is over — then exactly at it.
          async.elapse(poll);
          expect(headReads(), 3, reason: 'a backed-off backend is not asked');
          async.elapse(throttle - poll - const Duration(seconds: 1));
          expect(headReads(), 3);
          async.elapse(const Duration(seconds: 1));
          expect(
            headReads(),
            4,
            reason:
                'the wait ends at the configured '
                'throttle fallback',
          );
          expect(scheduler.deferredUntil, isNull);
          expect(engine.status.isRateLimited, isFalse);

          // And back on the interval.
          async.elapse(poll);
          expect(headReads(), 5);

          scheduler.stop();
          engine.dispose().ignore();
          scheduler.dispose().ignore();
          async.flushMicrotasks();
        });
      },
    );
  });

  // ── 6. §9 keys never leave the device ───────────────────────────────────

  group('item 6 — no key material on the wire or in a commit', () {
    // Values no request could carry by chance, which is what makes "absent
    // from every request" a finding.
    const passphrase = 'woneqr54-passphrase-6c1e';
    const keyFileText = '<KeyFile><Data>woneqr54-keyfile-b7d2</Data></KeyFile>';
    const keyFileLocator = '/Users/someone/keys/woneqr54-keyfile.keyx';
    const token = 'ghp_woneqr54tokenNotARealOne0000';
    const secretText = 'woneqr54-encrypted-plaintext-91af';
    const bundleText = 'woneqr54-bundle-plaintext-3d07';

    final material = TomKeyMaterial(
      passphrase: passphrase,
      keyFileBytes: Uint8List.fromList(utf8.encode(keyFileText)),
      keyFileLocator: keyFileLocator,
    );

    test(
      'WONEQR54-6: two devices sync a KDBX container and a plaintext bundle '
      'over a fake GitHub; no request and no stored object carries a key, '
      'the token outside its header, or the container\'s plaintext [1005]',
      () async {
        final server = FakeGitHubServer()..repo(_slug);

        // A holds the key as its default; B as a per-file override — the two
        // routes a key reaches a codec by.
        final aKeys = TomKdbxKeyProvider()..registerDefault(material);
        final bKeys = TomKdbxKeyProvider();
        final a = _GitHubDevice(server, token, aKeys);
        final b = _GitHubDevice(server, token, bKeys);
        final kdbx = 'github:$_slug/vault.webwork.kdbx';
        final bundle = 'github:$_slug/notes.webwork';
        bKeys.registerKeyFor(kdbx, material);

        final aVault = a.engineFor(
          WebworkOpenDocument(locator: kdbx, document: _doc(secretText)),
        );
        final aNotes = a.engineFor(
          WebworkOpenDocument(locator: bundle, document: _doc(bundleText)),
        );
        expect((await aVault.syncNow()).lastError, isNull);
        expect((await aNotes.syncNow()).lastError, isNull);

        final bVault = b.engineFor(await b.store.open(kdbx));
        _editText(_unitDoc(bVault), 'b, inside the vault', at(3));
        expect((await bVault.syncNow()).lastError, isNull);
        expect((await aVault.syncNow()).lastError, isNull);
        expect(
          _text(_unitDoc(aVault)),
          'b, inside the vault',
          reason: 'the merge ran on decrypted sections on both devices',
        );

        final requests = [...a.http.requests, ...b.http.requests];
        expect(
          requests.where((r) => r.method != 'GET'),
          isNotEmpty,
          reason: 'the devices really did write',
        );

        // The search finds what is there — so its silence below is evidence.
        expect(
          requests.where((r) => r.mentions(bundleText)),
          isNotEmpty,
          reason: 'a plaintext bundle is readable on the wire (§10)',
        );
        expect(
          requests.where(
            (r) =>
                r.headers['Authorization']?.contains(token) ??
                r.headers['authorization']?.contains(token) ??
                false,
          ),
          hasLength(requests.length),
          reason: 'the token is in every request\'s own header',
        );

        for (final needle in [
          passphrase,
          keyFileText,
          'woneqr54-keyfile-b7d2',
          keyFileLocator,
          secretText,
          'b, inside the vault',
        ]) {
          expect(
            requests.where((r) => r.mentions(needle)),
            isEmpty,
            reason: 'no request may carry "$needle"',
          );
        }
        for (final r in requests) {
          expect(
            _withoutAuthorization(r).mentions(token),
            isFalse,
            reason:
                '${r.method} ${r.url.path}: the token may travel only '
                'in its Authorization header',
          );
        }

        // The commits: every object the fake now stores — blobs, trees and
        // commit messages — searched for the same needles, the token included.
        final stored = <String, String>{
          for (final entry in server.blobs.entries)
            'blob ${entry.key}': latin1.decode(entry.value),
          for (final entry in server.commits.entries)
            'commit ${entry.key}': entry.value.message,
          for (final entry in server.trees.entries)
            'tree ${entry.key}': entry.value.keys.join('\n'),
        };
        expect(
          stored.values.any((text) => text.contains(bundleText)),
          isTrue,
          reason: 'the search over stored objects sees content',
        );
        for (final needle in [
          passphrase,
          keyFileText,
          'woneqr54-keyfile-b7d2',
          keyFileLocator,
          token,
          secretText,
          'b, inside the vault',
        ]) {
          expect(
            [
              for (final e in stored.entries)
                if (e.value.contains(needle)) e.key,
            ],
            isEmpty,
            reason: 'no stored object may carry "$needle"',
          );
        }

        // The container that was committed is a KDBX file, not its payload.
        final vaultBytes = server.bytesAt(_slug, 'vault.webwork.kdbx');
        expect(vaultBytes, isNotNull);
        expect(
          WebworkDocumentFormat.probe(kdbx, vaultBytes!),
          WebworkDocumentFormat.kdbx,
          reason: 'the stored object opens as KDBX — ciphertext, not a payload',
        );

        for (final engine in [aVault, aNotes, bVault]) {
          await engine.dispose();
        }
        a.close();
        b.close();
      },
    );
  });

  // ── 9. S14 the opaque cursor and the trigger ────────────────────────────

  group('item 9 — S14 opaque cursor, data-free trigger', () {
    test('WONEQR54-9a: the engine converges over a non-numeric, unordered '
        'cursor — a head that sorts below the last one still pulls, an equal '
        'one does not [1005]', () async {
      final remote = TomMemoryRemote();
      final aStorage = _OpaqueHeadStorage(remote);
      final bStorage = _OpaqueHeadStorage(remote);
      final aStore = WebworkDocumentStore(backends: [aStorage]);
      final bStore = WebworkDocumentStore(backends: [bStorage]);
      final aOpen = WebworkOpenDocument(locator: locator, document: seedDoc());
      await aStore.save(aOpen, now: t0);
      final a = Device.over(remote, aOpen, storage: aStorage, store: aStore);
      final b = Device.over(
        remote,
        await bStore.open(locator),
        storage: bStorage,
        store: bStore,
      );
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      final seen = <String>[b.open.head!];
      for (var n = 1; n <= 4; n++) {
        a.edit(idIntro, 'a $n', when: at(n));
        expect((await a.engine.syncNow()).lastError, isNull);
        final remoteHead = (await bStorage.headOf(locator))!;
        expect(remoteHead, isNot(seen.last));
        // A head that a parser could read or an ordering could rank would let
        // the engine pass by accident; these tokens give neither.
        expect(num.tryParse(remoteHead), isNull);
        expect(RegExp(r'[0-9]').hasMatch(remoteHead), isFalse);
        seen.add(remoteHead);

        expect(
          b.engine.needsCycle(remoteHead),
          isTrue,
          reason: 'different is the only thing a cursor can say',
        );
        expect((await b.engine.syncNow()).lastError, isNull);
        expect(b.open.head, remoteHead);
        expect(b.document.sections[idIntro]!.content['text'], 'a $n');
        expect(
          b.engine.needsCycle(remoteHead),
          isFalse,
          reason: 'an equal cursor means nothing moved',
        );
      }

      // The sequence goes down as often as up, lexically, so no ordering of
      // the cursor explains the convergence above.
      final ascending = [
        for (var i = 1; i < seen.length; i++)
          seen[i].compareTo(seen[i - 1]) > 0,
      ];
      expect(ascending, contains(true));
      expect(ascending, contains(false));
    });

    test('WONEQR54-9b: the loop never parses or orders a head — no parse and '
        'no compareTo in the files that handle one [1005]', () async {
      // Found where the package resolves, so the check follows the package
      // wherever the workspace keeps it.
      final lib = await Isolate.resolvePackageUri(
        Uri.parse('package:tom_core_sync/'),
      );
      final sync = '${File.fromUri(lib!).path}src';
      for (final path in [
        '$sync/sync_engine.dart',
        '$sync/sync_scheduler.dart',
        'lib/src/sync/sync_unit.dart',
        'lib/src/storage/document_store.dart',
      ]) {
        final code = File(path)
            .readAsLinesSync()
            .where((line) => !line.trimLeft().startsWith('//'))
            .join('\n');
        for (final forbidden in [
          RegExp(r'\b(int|num|double|BigInt)\s*\.\s*(try)?[pP]arse\('),
          RegExp(r'\.compareTo\('),
        ]) {
          expect(
            forbidden.hasMatch(code),
            isFalse,
            reason: '$path: a cursor is compared for equality only (S14)',
          );
        }
      }
    });

    test(
      'WONEQR54-9c: syncNow takes nothing from its caller — a trigger only '
      'starts a cycle, which reads the head and the container itself [1005]',
      () async {
        final remote = TomMemoryRemote();
        final a = await seedRemote(remote);
        final b = await joinRemote(remote);
        addTearDown(a.engine.dispose);
        addTearDown(b.engine.dispose);

        // No parameter at all, so a trigger has no slot to put data in.
        final Function trigger = b.engine.syncNow;
        expect(trigger, isA<Future<TomSyncStatus> Function()>());
        expect(
          trigger.runtimeType.toString(),
          '() => Future<TomSyncStatus>',
        );

        // A trigger with nothing to do: the cycle asks the remote itself, and
        // commits nothing.
        final commits = remote.commits.length;
        final reads = b.storage.headOfCalls;
        final quiet = await b.engine.syncNow();
        expect(
          b.storage.headOfCalls,
          reads + 1,
          reason: 'the cycle read the head; the trigger supplied none',
        );
        expect(remote.commits.length, commits);
        expect(quiet.state, TomSyncState.clean);

        // A trigger after the remote moved: the content comes from the remote.
        a.edit(idIntro, 'from the remote', when: at(2));
        await a.engine.syncNow();
        await b.engine.syncNow();
        expect(
          b.document.sections[idIntro]!.content['text'],
          'from the remote',
        );

        // Two triggers at once share one cycle — a trigger starts a cycle, it
        // does not queue a second.
        a.edit(idIntro, 'again', when: at(3));
        await a.engine.syncNow();
        final first = b.engine.syncNow();
        final second = b.engine.syncNow();
        expect(identical(first, second), isTrue);
        await first;
        expect(b.document.sections[idIntro]!.content['text'], 'again');
      },
    );
  });
}

// ── Harness ────────────────────────────────────────────────────────────────

/// Records `METHOD path` for every request, including the canned refusals the
/// fake answers before its own request log sees them.
class _Tap extends http.BaseClient {
  final http.Client inner;
  final List<String> log;

  _Tap(this.inner, this.log);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    log.add('${request.method} ${request.url.path}');
    return inner.send(request);
  }
}

/// A head store that hands out opaque cursors: no digits a parser could read,
/// and an order that goes down as often as up.
///
/// It translates [TomMemoryRemote]'s own `h<n>` revisions at the boundary, so
/// everything the engine and the document store see is the opaque token.
class _OpaqueHeadStorage extends TomMemoryStorage {
  _OpaqueHeadStorage(super.remote);

  static const _tokens = [
    'μ-cursor/aa',
    'B.cursor~zz',
    'ζ:cursor!mm',
    'A_cursor#qq',
    'ω cursor@cc',
    'C-cursor%yy',
    'β:cursor&kk',
    'D.cursor*bb',
    'ξ_cursor+ww',
    'E cursor=dd',
  ];

  static String? _opaque(String? head) {
    if (head == null) return null;
    final revision = int.parse(head.substring(1));
    return _tokens[revision % _tokens.length] + '-' * (revision ~/ 10);
  }

  static String? _internal(String? opaque) {
    if (opaque == null) return null;
    for (var revision = 0; revision < 1000; revision++) {
      if (_opaque('h$revision') == opaque) return 'h$revision';
    }
    return opaque;
  }

  @override
  Future<String?> headOf(String locator) async =>
      _opaque(await super.headOf(locator));

  @override
  Future<Map<String, String?>> headsOf(Iterable<String> locators) async => {
    for (final entry in (await super.headsOf(locators)).entries)
      entry.key: _opaque(entry.value),
  };

  @override
  Future<String> commit(
    String locator,
    TomChangeset changeset, {
    String? expectedHead,
    String? message,
    TomCommitProgressSink? onProgress,
  }) async => _opaque(
    await super.commit(
      locator,
      changeset,
      expectedHead: _internal(expectedHead),
      message: message,
      onProgress: onProgress,
    ),
  )!;
}

/// One device over the fake GitHub, with every request it makes recorded.
class _GitHubDevice {
  final CountingHttpClient http;
  final WebworkDocumentStore store;

  _GitHubDevice._(this.http, this.store);

  factory _GitHubDevice(
    FakeGitHubServer server,
    String token,
    TomKdbxKeyProvider keys,
  ) {
    final http = CountingHttpClient(server.client);
    final storage = TomGitHubStorage.withClient(
      GitHubApiClient(
        token: token,
        httpClient: http.shared,
        baseUrl: FakeGitHubServer.baseUrl,
        minMutativeInterval: Duration.zero,
      ),
    );
    return _GitHubDevice._(
      http,
      WebworkDocumentStore(
        backends: [storage],
        codecs: [
          const WebworkBundleDocumentCodec(),
          WebworkKdbxDocumentCodec(keys: keys),
        ],
      ),
    );
  }

  TomSyncEngine engineFor(WebworkOpenDocument open) => TomSyncEngine(
    unit: WebworkDocumentSyncUnit(store: store, open: open),
    journal: TomMemoryCommitJournal(),
  );

  void close() => store.close();
}

WebworkDocument _doc(String body) {
  final doc = seedDoc();
  doc.updateContent(idIntro, {'text': body});
  return doc;
}

WebworkDocument _unitDoc(TomSyncEngine engine) =>
    (engine.unit as WebworkDocumentSyncUnit).open.document;

String _text(WebworkDocument doc) =>
    doc.sections[idIntro]!.content['text'] as String;

/// An edit through the D2 §2.3 mutation API, its stamp pinned with a second
/// mutation so §8.3 orders the versions by the fixture's clock.
void _editText(WebworkDocument doc, String body, DateTime when) {
  doc.updateContent(idIntro, {'text': body});
  final section = doc.sections[idIntro]!;
  doc.putSection(
    WebworkSection(
      id: idIntro,
      headline: section.headline,
      type: section.type,
      created: section.created,
      modified: when,
      content: section.content,
    ),
  );
}

/// [record] with its Authorization header removed, so a search over it asks
/// whether the token travelled anywhere *else*.
GitHubRequestRecord _withoutAuthorization(GitHubRequestRecord record) =>
    GitHubRequestRecord(
      method: record.method,
      shape: record.shape,
      status: record.status,
      elapsed: record.elapsed,
      url: record.url,
      headers: {
        for (final e in record.headers.entries)
          if (e.key.toLowerCase() != 'authorization') e.key: e.value,
      },
      body: record.body,
    );
