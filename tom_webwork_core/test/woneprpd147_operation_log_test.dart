/// woneprpd147 — the D3 §7.1 log records what the app did, not only what
/// surprised it.
///
/// The operations a user report is about are an open, a save and a sync
/// cycle. Each is logged once, at the one place that holds the locator and the
/// outcome together: the document store for opens, saves and P8 key
/// requirements, the sync engine for a cycle, and the scheduler for a batch
/// read it was refused. These cases pin the vocabulary and the level of each,
/// and that a line carries locators and never what the document says.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_core_storage/testing.dart';

import 'support/sync_devices.dart';

class _Device {
  _Device(this.storage, this.store, this.open, this.engine);

  final TomMemoryStorage storage;
  final WebworkDocumentStore store;
  final WebworkOpenDocument open;
  final TomSyncEngine engine;

  void edit(String sectionId, String body) {
    final doc = open.document;
    doc.updateContent(sectionId, {
      ...doc.sections[sectionId]!.content,
      'text': body,
    });
  }
}

Future<_Device> _device(
  TomMemoryRemote remote,
  TomDiagnostics log, {
  bool seed = false,
}) async {
  final storage = TomMemoryStorage(remote);
  final store = WebworkDocumentStore(backends: [storage], diagnostics: log);
  final WebworkOpenDocument open;
  if (seed) {
    open = WebworkOpenDocument(locator: locator, document: seedDoc());
    await store.save(open, now: t0, step: WebworkStorageStep.create);
  } else {
    open = await store.open(locator);
  }
  final engine = TomSyncEngine(
    unit: WebworkDocumentSyncUnit(store: store, open: open),
    journal: TomMemoryCommitJournal(),
    diagnostics: log,
  );
  return _Device(storage, store, open, engine);
}

TomDiagnosticEvent _last(TomInMemoryDiagnostics log, String op) =>
    log.events.lastWhere((e) => e.operation == op);

void main() {
  late TomMemoryRemote remote;
  late TomInMemoryDiagnostics log;

  setUp(() {
    remote = TomMemoryRemote();
    log = TomInMemoryDiagnostics();
  });

  group('the document store', () {
    test('WONEPRPD147-S1: a create, an open and a save are each one line with '
        'the locator [1001]', () async {
      final a = await _device(remote, log, seed: true);
      await _device(remote, log);
      a.edit(idIntro, 'MARKER edited');
      await a.store.save(a.open);

      expect(
        [for (final e in log.events) e.operation],
        ['document.create', 'document.open', 'document.save'],
      );
      final open = _last(log, 'document.open');
      expect(open.fields, {
        'locator': locator,
        'format': 'folderBundle',
        'head': 'h1',
        'sections': seedDoc().sections.length,
      });
      final save = _last(log, 'document.save');
      expect(save.level, TomDiagnosticLevel.info);
      expect(save.fields['locator'], locator);
      expect(save.fields['attempts'], 1);
      expect(save.fields['conflicts'], 0);
      expect(save.fields.containsKey('conflictSections'), isFalse);
    });

    test('WONEPRPD147-S2: a save that settled conflicts is a warning naming '
        'the sections, by id [1001]', () async {
      final a = await _device(remote, log, seed: true);
      final b = await _device(remote, log);
      a.edit(idIntro, 'MARKER from a');
      await a.store.save(a.open);
      b.edit(idIntro, 'MARKER from b');
      await b.store.save(b.open);

      final save = _last(log, 'document.save');
      expect(save.level, TomDiagnosticLevel.warn);
      expect(save.fields['attempts'], 2);
      expect(save.fields['conflicts'], 1);
      expect(save.fields['conflictSections'], [idIntro]);
    });
  });

  group('the sync engine', () {
    test('WONEPRPD147-S3: a cycle that pulled is info; one that moved nothing '
        'is debug [1001]', () async {
      final a = await _device(remote, log, seed: true);
      final b = await _device(remote, log);
      a.edit(idIntro, 'MARKER');
      await a.engine.syncNow();
      final pushed = _last(log, 'sync.cycle');
      expect(pushed.fields['pushed'], isTrue);
      expect(pushed.level, TomDiagnosticLevel.info);

      await b.engine.syncNow();
      final pulled = _last(log, 'sync.cycle');
      expect(pulled.fields['outcome'], 'synced');
      expect(pulled.fields['pulled'], isTrue);
      expect(pulled.fields['pushed'], isFalse);
      expect(pulled.level, TomDiagnosticLevel.info);

      await b.engine.syncNow();
      final idle = _last(log, 'sync.cycle');
      expect(idle.fields['pulled'], isFalse);
      expect(idle.fields['pushed'], isFalse);
      expect(idle.level, TomDiagnosticLevel.debug);
    });

    test('WONEPRPD147-S4: a push the transport refused is journaled, and says '
        'so [1001]', () async {
      final a = await _device(remote, log, seed: true);
      a.storage.goOffline();
      a.edit(idIntro, 'MARKER');
      await a.engine.syncNow();
      final cycle = _last(log, 'sync.cycle');
      expect(cycle.level, TomDiagnosticLevel.warn);
      expect(cycle.fields['locator'], locator);
      expect(cycle.fields['outcome'], 'journaled');
      expect(cycle.fields['pending'], 1);
      expect(cycle.fields['error'], 'TomCommitFailedException');
    });

    test('WONEPRPD147-S5: a refused cycle names the kind and the time it may '
        'come back [1001]', () async {
      final a = await _device(remote, log, seed: true);
      final until = DateTime.utc(2026, 10, 1, 12, 30);
      a.storage
        ..rateLimitedUntil = until
        ..rateLimitKind = TomRateLimitKind.quota;
      a.edit(idIntro, 'MARKER');
      await a.engine.syncNow();
      final cycle = _last(log, 'sync.cycle');
      expect(cycle.level, TomDiagnosticLevel.warn);
      expect(cycle.fields['outcome'], 'rate-limited');
      expect(cycle.fields['kind'], 'quota');
      expect(cycle.fields['until'], until.toIso8601String());
    });

    test('WONEPRPD147-S6: an unreachable remote and a key requirement are '
        'their own outcomes; the key reason stays out [1001]', () async {
      final a = await _device(remote, log, seed: true);
      a.storage.readsFail = true;
      await a.engine.syncNow();
      expect(_last(log, 'sync.cycle').fields['outcome'], 'unreachable');

      a.storage
        ..readsFail = false
        ..keyRequiredReason = 'the per-file key was rejected';
      await _device(remote, TomNullDiagnostics(), seed: true).then((
        other,
      ) async {
        other.edit(idIntro, 'MARKER moved');
        await other.store.save(other.open);
      });
      await a.engine.syncNow();
      final cycle = _last(log, 'sync.cycle');
      expect(cycle.fields['outcome'], 'key-required');
      expect(jsonEncode(cycle.toMap()), isNot(contains('rejected')));
    });

    test('WONEPRPD147-S7: a cycle that settled a conflict is a warning with '
        'the count [1001]', () async {
      final a = await _device(remote, log, seed: true);
      final b = await _device(remote, log);
      a.edit(idIntro, 'MARKER from a');
      await a.engine.syncNow();
      b.edit(idIntro, 'MARKER from b');
      await b.engine.syncNow();
      final cycle = _last(log, 'sync.cycle');
      expect(cycle.level, TomDiagnosticLevel.warn);
      expect(cycle.fields['conflicts'], greaterThan(0));
    });
  });

  group('the scheduler', () {
    test('WONEPRPD147-S8: a refused and an unreachable batch read each name '
        'the documents it covered [1001]', () async {
      final a = await _device(remote, log, seed: true);
      final scheduler = TomSyncScheduler(diagnostics: log);
      addTearDown(scheduler.dispose);
      scheduler.add(a.engine);

      a.storage.readsFail = true;
      await scheduler.syncAll();
      final unreachable = _last(log, 'sync.heads.unreachable');
      expect(unreachable.fields['locators'], [locator]);
      expect(unreachable.level, TomDiagnosticLevel.warn);

      a.storage
        ..readsFail = false
        ..rateLimitedUntil = DateTime.now().toUtc().add(
          const Duration(hours: 1),
        )
        ..rateLimitKind = TomRateLimitKind.blocked;
      await scheduler.syncAll();
      final refused = _last(log, 'sync.heads.refused');
      expect(refused.fields['locators'], [locator]);
      expect(refused.fields['kind'], 'blocked');
    });
  });

  test(
    'WONEPRPD147-S9: no line in any of these carries section text [1001]',
    () async {
      final a = await _device(remote, log, seed: true);
      final b = await _device(remote, log);
      a.edit(idIntro, 'MARKER from a');
      await a.engine.syncNow();
      b.edit(idIntro, 'MARKER from b');
      await b.engine.syncNow();
      b.storage.goOffline();
      b.edit(idIntro, 'MARKER offline');
      await b.engine.syncNow();
      expect(log.events, isNotEmpty);
      for (final e in log.events) {
        expect(jsonEncode(e.toMap()), isNot(contains('MARKER')));
      }
    },
  );

  group('a commit that did not land', () {
    TomCommitFailedException failed(Object cause) =>
        TomCommitFailedException(
          locator,
          changeset: TomChangeset(writes: const {}),
          baseHead: 'h1',
          version: 2,
          commitMessage: null,
          cause: cause,
        );

    test('WONEPRPD147-S10: is judged by what it met — an unreachable backend '
        'is retryable, and says what it met [1001]', () {
      final n = webworkStorageFailureNotice(
        step: WebworkStorageStep.save,
        locator: locator,
        error: failed(const TomUnreachableException(locator, 'No answer')),
      );
      expect(n.fields['retryable'], isTrue);
      expect(n.fields['cause'], 'TomUnreachableException');
      expect(n.level, TomDiagnosticLevel.warn);
      expect(n.message, 'No answer');
    });

    test('WONEPRPD147-S11: a cause from under the backend is the moment; a '
        'refusal about the content is not [1001]', () {
      final socket = webworkStorageFailureNotice(
        step: WebworkStorageStep.save,
        locator: locator,
        error: failed(const FormatException('connection reset')),
      );
      expect(socket.fields['retryable'], isTrue);
      expect(socket.message, contains('Your changes are kept here'));

      final missing = webworkStorageFailureNotice(
        step: WebworkStorageStep.save,
        locator: locator,
        error: failed(const TomContainerNotFoundException(locator)),
      );
      expect(missing.fields['retryable'], isFalse);
      expect(missing.level, TomDiagnosticLevel.error);
    });
  });
}
