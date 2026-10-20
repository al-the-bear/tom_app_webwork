/// WONEPRPD60 — what is said and recorded when a document could not be
/// opened.
library;

import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const locator = 'github:owner/repo/notes.webwork';
final now = DateTime.utc(2026, 9, 30, 9);

TomDiagnosticNotice notice(Object error, {String? explained}) =>
    webworkStorageFailureNotice(
      step: WebworkStorageStep.open,
      locator: locator,
      error: error,
      explained: explained,
      now: now,
    );

void main() {
  test('WONEPRPD60-1: nothing there is said plainly and is not retryable', () {
    final n = notice(const WebworkContainerNotFoundException(locator));
    expect(n.message, contains('There is no document at this location'));
    expect(n.operation, 'document.open.failed');
    expect(n.level, TomDiagnosticLevel.error);
    expect(n.fields, {
      'locator': locator,
      'step': 'open',
      'error': 'WebworkContainerNotFoundException',
      'retryable': false,
    });
  });

  test('WONEPRPD60-2: a rate limit says how long, in minutes, and is', () {
    final n = notice(WebworkRateLimitException(
      locator,
      kind: WebworkRateLimitKind.values.first,
      resetAt: now.add(const Duration(minutes: 4, seconds: 10)),
    ));
    expect(n.message, contains('about 5 minutes'));
    expect(n.level, TomDiagnosticLevel.warn);
    expect(n.fields['retryable'], isTrue);
    expect(n.fields['retryAfterMs'], 250000);
    expect(n.fields['kind'], WebworkRateLimitKind.values.first.name);
  });

  test('WONEPRPD60-3: a rate limit with no stated wait does not invent one',
      () {
    final n = notice(WebworkRateLimitException(
      locator,
      kind: WebworkRateLimitKind.values.first,
    ));
    expect(n.message, contains('did not say for how long'));
    expect(n.fields.containsKey('retryAfterMs'), isFalse);
  });

  test('WONEPRPD60-4: a wait already over says so', () {
    final n = notice(WebworkRateLimitException(
      locator,
      kind: WebworkRateLimitKind.values.first,
      resetAt: now.subtract(const Duration(minutes: 1)),
    ));
    expect(n.message, contains('is over; try again'));
  });

  test(
      'WONEPRPD60-5: a Git LFS pointer keeps the storage layer\'s sentence, '
      'and the log carries the path and not the sentence', () {
    final error = WebworkLfsObjectException(
      locator,
      path: 'assets/big.png',
      pointer: WebworkLfsPointer(oid: 'sha256:abc', size: 123456),
      remedy: 'Fetch it with git lfs and store it as an ordinary file.',
    );
    final n = notice(error);
    expect(n.message, error.message);
    expect(n.message, contains('Git LFS'));
    expect(n.fields['path'], 'assets/big.png');
    expect(n.fields['retryable'], isFalse);
    expect(n.fields.values, isNot(contains(error.message)));
  });

  test('WONEPRPD60-6: an unreachable backend is retryable', () {
    final n = notice(const WebworkUnreachableException(locator, 'No answer'));
    expect(n.message, 'No answer');
    expect(n.fields['retryable'], isTrue);
  });

  test(
      'WONEPRPD60-7: bytes that are not a container are named as that, with '
      'the first line of the reason only', () {
    final n = notice(const FormatException('Unexpected token\nat line 3'));
    expect(n.message,
        startsWith('The file could not be read as a Webwork document: '));
    expect(n.message, contains('Unexpected token'));
    expect(n.message, isNot(contains('at line 3')));
    expect(n.fields['retryable'], isFalse);
    expect(n.fields['error'], 'FormatException');

    final state = notice(StateError('Section file declares another id'));
    expect(state.message, contains('Section file declares another id'));
  });

  test('WONEPRPD60-8: a host explanation replaces the sentence, not the log',
      () {
    final n = notice(
      const WebworkTokenRequiredException('github.com'),
      explained: 'Use "Sign in" in the status line.',
    );
    expect(n.message, 'Use "Sign in" in the status line.');
    expect(n.fields['error'], 'WebworkTokenRequiredException');
    expect(notice(const WebworkTokenRequiredException('github.com')).message,
        contains('github.com'));
  });

  test('WONEPRPD60-9: create is named as create', () {
    final n = webworkStorageFailureNotice(
      step: WebworkStorageStep.create,
      locator: locator,
      error: const WebworkStorageException(locator, 'Already exists'),
    );
    expect(n.operation, 'document.create.failed');
    expect(n.message, 'Already exists');
  });
}
