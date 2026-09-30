/// woneprpd20 — no `cancel()` is awaited, and every stream controller is a
/// broadcast one.
///
/// Under a widget test's clock the future a subscription's `cancel()` returns
/// does not complete, and neither does the `close()` of a single-subscription
/// controller whose listener is gone. A flow that awaits either stops where
/// it stands while the test carries on as though it had finished
/// (`tom_webwork_ui/test/woneprpd20_store_release_test.dart` measures both).
/// A cancel takes effect when it is called, so not waiting for it loses
/// nothing.
///
/// This is the static half: it reads the sources, so a new await is refused
/// on the day it is written rather than on the day a widget test of that path
/// is.
///
/// `tom_webwork_ai` is outside the rule. Its transports hold operating-system
/// pipes to a child process, where waiting for a stream to finish tearing
/// down is the point, and nothing reaches them on a widget test's clock: a
/// test that runs a real process runs on the real event loop.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'package:tom_webwork_testkit/workspace_roots.dart';

const _outside = {'tom_webwork_ai'};

final RegExp _awaitedCancel = RegExp(r'\bawait\b[^;]*\.cancel\(\)');
final RegExp _controller = RegExp(r'StreamController<[^;]*?>\s*[.(]\s*(\w*)');

String _withoutComments(String source) => source
    .split('\n')
    .map((line) {
      final at = line.indexOf('//');
      return at < 0 ? line : line.substring(0, at);
    })
    .join('\n');

void main() {
  final root = findWebworkRepoRoot();
  final sources = <String, String>{
    for (final package in root.listSync().whereType<Directory>())
      if (p.basename(package.path).startsWith('tom_webwork_') &&
          !_outside.contains(p.basename(package.path)) &&
          Directory(p.join(package.path, 'lib')).existsSync())
        for (final file in Directory(p.join(package.path, 'lib'))
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart')))
          p.relative(file.path, from: root.path):
              _withoutComments(file.readAsStringSync()),
  };

  test('WONEPRPD20-S0: the walk found the code it is about', () {
    // Anti-vacuity: a scope that read nothing would pass everything.
    expect(sources.length, greaterThan(100));
    final cancels =
        sources.values.where((s) => s.contains('.cancel()')).length;
    expect(cancels, greaterThanOrEqualTo(5),
        reason: 'subscriptions are cancelled in at least five files');
    expect(
        sources.values.where((s) => s.contains('StreamController<')).length,
        greaterThanOrEqualTo(5));
  });

  test('WONEPRPD20-S1: no subscription cancel is awaited', () {
    final found = [
      for (final entry in sources.entries)
        for (final match in _awaitedCancel.allMatches(entry.value))
          '${entry.key}: ${match.group(0)!.replaceAll(RegExp(r'\s+'), ' ')}',
    ];
    expect(found, isEmpty,
        reason: 'A cancel takes effect when it is called. Write '
            '`unawaited(subscription.cancel())`: the future it returns does '
            'not complete on a widget test\'s clock, and whatever follows '
            'the await would silently never run there.');
  });

  test('WONEPRPD20-S2: every stream controller is a broadcast one', () {
    final found = [
      for (final entry in sources.entries)
        for (final match in _controller.allMatches(entry.value))
          if (match.group(1) != 'broadcast')
            '${entry.key}: ${match.group(0)!.replaceAll(RegExp(r'\s+'), ' ')}',
    ];
    expect(found, isEmpty,
        reason: 'Closing a single-subscription controller whose listener is '
            'gone does not complete on a widget test\'s clock, so an awaited '
            '`close()` of one would hang there.');
  });
}
