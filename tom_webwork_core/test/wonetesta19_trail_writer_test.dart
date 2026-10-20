/// wonetesta19 — D13 §12.6 / §12.7: the main isolate's trail file writer —
/// one file per session, coalesced writes, a file found continued, encrypted
/// runs kept in memory unless the session's switch is on, a failing directory
/// logged once per episode.
library;

import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// A memory medium that counts writes and can be made to refuse them.
class _Medium extends TomMemoryBundleMedium {
  final Map<String, int> writes = {};
  bool refuse = false;

  @override
  Future<void> writeBytes(String path, Uint8List bytes) async {
    if (refuse) throw StateError('refused');
    writes[path] = (writes[path] ?? 0) + 1;
    await super.writeBytes(path, bytes);
  }
}

const _short = Duration(milliseconds: 30);

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 80));

void _start(WebworkAiTrails trails, String session, String run,
    {String instruction = 'Go.', bool encrypted = false}) {
  trails
    ..record(session, const WebworkAiRunStarted(
        task: WebworkAiTask.generate, transportId: 't'), runId: run)
    ..record(session, WebworkAiUserPrompt(
        instruction: instruction, drawsOnEncryptedDocument: encrypted),
        runId: run);
}

void _end(WebworkAiTrails trails, String session, String run) => trails.record(
    session, const WebworkAiRunEnded(WebworkAiRunOutcome.completed),
    runId: run);

WebworkAiTrailFileWriter _writer(WebworkAiTrails trails, _Medium medium,
        {TomDiagnostics diagnostics = const TomNullDiagnostics()}) =>
    WebworkAiTrailFileWriter(
      trails: trails,
      medium: medium,
      directory: '/trails',
      reason: 'set in settings',
      diagnostics: diagnostics,
      coalesce: _short,
    );

void main() {
  test('WONETESTA19-W1: two concurrent sessions write their own files; a '
      'streaming run is coalesced and written at once when it ends [1012]',
      () async {
    final trails = WebworkAiTrails();
    final medium = _Medium();
    final writer = _writer(trails, medium);
    addTearDown(writer.dispose);

    _start(trails, 'default', 'a', instruction: 'Summarize.');
    _start(trails, 'chat', 'b', instruction: 'Tidy.');
    for (var i = 0; i < 50; i++) {
      trails
        ..record('default', WebworkAiTextDelta('d$i '), runId: 'a')
        ..record('chat', WebworkAiTextDelta('c$i '), runId: 'b');
    }
    await _settle();
    expect(medium.writes['live-trail.default.md'], 1);
    expect(medium.writes['live-trail.chat.md'], 1);

    _end(trails, 'default', 'a');
    _end(trails, 'chat', 'b');
    await _settle();
    final defaultText = await medium.readString('live-trail.default.md');
    final chatText = await medium.readString('live-trail.chat.md');
    expect(defaultText, contains('> User: Summarize.'));
    expect(defaultText, contains('d49'));
    expect(defaultText, isNot(contains('c0')));
    expect(chatText, contains('> User: Tidy.'));
    expect(chatText, isNot(contains('d0')));
    expect(defaultText, contains('### ✅ DONE'));
    expect(writer.fileFor('chat'), '/trails/live-trail.chat.md');
  });

  test('WONETESTA19-W2: a file found in the directory is continued, and '
      'closing a tab leaves the file alone [1012]', () async {
    final medium = _Medium();
    final earlier = WebworkLiveTrailSession();
    for (final r in [
      const WebworkAiRunStarted(task: WebworkAiTask.generate, transportId: 't'),
      const WebworkAiUserPrompt(instruction: 'From before.'),
      const WebworkAiRunEnded(WebworkAiRunOutcome.completed),
    ]) {
      earlier.apply(WebworkAiTrailRecord(
          sessionId: 'default', runId: 'old', seq: 1,
          at: DateTime.utc(2026, 10, 11), event: r));
    }
    await medium.writeString('live-trail.default.md', earlier.text);

    final trails = WebworkAiTrails();
    final writer = _writer(trails, medium);
    addTearDown(writer.dispose);
    _start(trails, 'default', 'n', instruction: 'Now.');
    _end(trails, 'default', 'n');
    await _settle();
    var text = await medium.readString('live-trail.default.md');
    expect(text, contains('> User: From before.'));
    expect(text, contains('> User: Now.'));

    trails.clear('default');
    _start(trails, 'default', 'm', instruction: 'Later.');
    _end(trails, 'default', 'm');
    await _settle();
    text = await medium.readString('live-trail.default.md');
    expect(text, contains('> User: From before.'));
    expect(text, contains('> User: Later.'));
  });

  test('WONETESTA19-W3: a run that draws on an encrypted document reaches no '
      'file until the session is switched to keep it [1012]', () async {
    final trails = WebworkAiTrails();
    final medium = _Medium();
    final writer = _writer(trails, medium);
    addTearDown(writer.dispose);

    _start(trails, 'chat', 'e', instruction: 'Secret plan.', encrypted: true);
    trails.record('chat', const WebworkAiTextDelta('Vault answer.'), runId: 'e');
    _end(trails, 'chat', 'e');
    await _settle();
    expect(await medium.exists('live-trail.chat.md'), isFalse);
    expect(writer.isMemoryOnly('chat'), isTrue);

    // A plaintext run in the same session is written; the session is not
    // memory-only any more.
    _start(trails, 'chat', 'p', instruction: 'Plain.');
    _end(trails, 'chat', 'p');
    await _settle();
    var text = await medium.readString('live-trail.chat.md');
    expect(text, contains('> User: Plain.'));
    expect(text, isNot(contains('Secret plan.')));
    expect(writer.isMemoryOnly('chat'), isFalse);

    // The switch: the run on screen is written, and later encrypted runs too.
    _start(trails, 'chat', 'e2', instruction: 'Second secret.', encrypted: true);
    _end(trails, 'chat', 'e2');
    await _settle();
    expect(writer.isMemoryOnly('chat'), isTrue);
    await writer.keepOnDisk('chat');
    expect(writer.isMemoryOnly('chat'), isFalse);
    text = await medium.readString('live-trail.chat.md');
    expect(text, contains('> User: Second secret.'));
    expect(text, isNot(contains('Secret plan.')));
    _start(trails, 'chat', 'e3', instruction: 'Third secret.', encrypted: true);
    _end(trails, 'chat', 'e3');
    await _settle();
    expect(await medium.readString('live-trail.chat.md'),
        contains('> User: Third secret.'));
    // Never stored: a new writer starts with the switch off.
    expect(_writer(WebworkAiTrails(), medium).isMemoryOnly('chat'), isFalse);
  });

  test('WONETESTA19-W4: a refused write is logged once per episode, never '
      'reaches the run, and the next success ends the episode [1012]',
      () async {
    final trails = WebworkAiTrails();
    final medium = _Medium()..refuse = true;
    final log = TomInMemoryDiagnostics();
    final writer = _writer(trails, medium, diagnostics: log);
    addTearDown(writer.dispose);

    for (final run in ['a', 'b', 'c']) {
      _start(trails, 'default', run);
      _end(trails, 'default', run);
    }
    await _settle();
    final failures =
        log.events.where((e) => e.operation == 'ai.trail.write_failed');
    expect(failures, hasLength(1));
    expect(failures.single.fields,
        {'path': '/trails/live-trail.default.md', 'error': 'StateError'});

    medium.refuse = false;
    _start(trails, 'default', 'd');
    _end(trails, 'default', 'd');
    await _settle();
    expect(await medium.readString('live-trail.default.md'),
        contains('### ✅ DONE'));
    medium.refuse = true;
    _start(trails, 'default', 'e');
    _end(trails, 'default', 'e');
    await _settle();
    expect(log.events.where((e) => e.operation == 'ai.trail.write_failed'),
        hasLength(2));
  });

  test('WONETESTA19-W5: retargeting writes to the new directory from then on '
      '[1012]', () async {
    final trails = WebworkAiTrails();
    final first = _Medium();
    final second = _Medium();
    final writer = _writer(trails, first);
    addTearDown(writer.dispose);
    _start(trails, 'default', 'a');
    _end(trails, 'default', 'a');
    await _settle();
    await writer.retarget(
        medium: second, directory: '/quest', reason: 'from the command line');
    expect(writer.directory, '/quest');
    expect(writer.reason, 'from the command line');
    _start(trails, 'default', 'b', instruction: 'Moved.');
    _end(trails, 'default', 'b');
    await _settle();
    expect(await second.readString('live-trail.default.md'),
        contains('> User: Moved.'));
    expect(await first.readString('live-trail.default.md'),
        isNot(contains('Moved.')));
  });
}
