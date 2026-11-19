/// The probe's host answers the protocol as the contract says
/// (doc/md_browser_page_protocol.md § 4–6), without a webview.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_md_probe/src/fixtures.dart';
import 'package:tom_webwork_md_probe/src/host.dart';
import 'package:tom_webwork_md_probe/src/page_assets.dart';

void main() {
  late List<Map<String, Object?>> sent;
  late ProbeHost host;
  setUp(() {
    sent = [];
    host = ProbeHost(
      send: sent.add,
      documents: {'small.md': smallDocument, 'review.md': reviewDocument},
      shown: 'review.md',
      assistStep: Duration.zero,
    );
  });

  List<String> types() => [for (final m in sent) m['type'] as String];

  test('PROBE-H1: webviewReady is answered with the document, the assist '
      'overlay and the groups; another version with an error', () async {
    await host.handle({'type': 'webviewReady', 'protocolVersion': 1});
    expect(types(), ['mdContent', 'assistOverlay', 'mdBrowserGroups']);
    expect(sent.first['content'], reviewDocument);
    sent.clear();
    await host.handle({'type': 'webviewReady', 'protocolVersion': 2});
    expect(types(), ['mdContent']);
    expect(sent.single['error'], contains('protocol version 2'));
  });

  test('PROBE-H2: a guarded edit answers editResult first, then the new '
      'content; a stale one is refused and writes nothing', () async {
    final lines = reviewDocument.split('\n');
    await host.handle({
      'type': 'applyEdit',
      'editId': 'e1',
      'filePath': 'review.md',
      'startLine': 2,
      'endLine': 3,
      'expected': lines[2],
      'replacement': 'Line one, answered.',
    });
    expect(types(), ['editResult', 'mdContent']);
    expect(sent.first['ok'], isTrue);
    expect(host.documents['review.md'], contains('Line one, answered.'));
    sent.clear();
    await host.handle({
      'type': 'applyEdit',
      'editId': 'e2',
      'filePath': 'review.md',
      'startLine': 2,
      'endLine': 3,
      'expected': lines[2],
      'replacement': 'x',
    });
    expect(types(), ['editResult']);
    expect(sent.single['ok'], isFalse);
  });

  test('PROBE-H3: the review decisions answer mdContent then actionDone, '
      'or actionDone alone', () async {
    final lines = reviewDocument.split('\n');
    await host.handle({
      'type': 'reviewMark',
      'filePath': 'review.md',
      'startLine': 6,
      'endLine': 7,
      'expected': lines[6],
      'markup': '{~~old~>new~~}',
      'occurrence': 0,
      'decision': 'accept',
    });
    expect(types(), ['mdContent', 'actionDone']);
    expect(host.documents['review.md'], contains('Line three new here.'));
    sent.clear();
    await host.handle({
      'type': 'reviewAuthorChanges',
      'filePath': 'review.md',
      'author': 'bob',
      'decision': 'reject',
    });
    expect(types(), ['mdContent', 'actionDone']);
    expect(host.documents['review.md'], contains('By Bob and by Ann'));
    sent.clear();
    await host.handle({
      'type': 'reviewAllChanges',
      'filePath': 'review.md',
      'decision': 'accept',
    });
    expect(types(), ['mdContent', 'actionDone']);
    expect(host.documents['review.md'], isNot(contains('{++')));
    sent.clear();
    await host.handle({
      'type': 'reviewAllChanges',
      'filePath': 'review.md',
      'decision': 'accept',
    });
    expect(types(), ['actionDone']);
  });

  test('PROBE-H4: navigation: groups, files, a document, back and forward, '
      'an anchor', () async {
    await host.handle({'type': 'mdBrowserGetFiles', 'group': 'probe'});
    expect(sent.single['files'], ['small.md', 'review.md']);
    sent.clear();
    await host.handle({
      'type': 'mdBrowserLoadFile',
      'group': 'probe',
      'file': 'small.md',
    });
    expect(types(), ['mdContent', 'navState']);
    expect(sent.last['canGoBack'], isTrue);
    sent.clear();
    await host.handle({
      'type': 'goBack',
      'filePath': 'small.md',
      'position': {'line': 3},
    });
    expect(sent.first['filePath'], 'review.md');
    expect(sent.last['canGoForward'], isTrue);
    sent.clear();
    await host.handle({
      'type': 'navigateLink',
      'href': '#top',
      'filePath': 'review.md',
      'position': null,
    });
    expect(sent.single, {'type': 'scrollToAnchor', 'anchor': 'top'});
  });

  test('PROBE-H5: the rest of the core and the capabilities are answered '
      'as the protocol says', () async {
    await host.handle({
      'type': 'renderMarkdown',
      'title': 'T',
      'markdown': '**b** <i>x</i>',
    });
    expect(sent.single['type'], 'markdownHtml');
    expect(sent.single['html'], contains('<strong>b</strong>'));
    expect(sent.single['html'], isNot(contains('<i>')));
    sent.clear();
    await host.handle({'type': 'reconnect'});
    expect(types(), ['mdContent', 'reconnected']);
    sent.clear();
    await host.handle({
      'type': 'assistQuestion',
      'use': 'grillMe',
      'filePath': 'review.md',
      'questionId': 'RQ-1',
      'answerLine': 3,
    });
    expect(types(), ['assistOverlay', 'assistOverlay']);
    expect(sent.last['view'], isNull);
    sent.clear();
    await host.handle({
      'type': 'askAnswer',
      'requestId': 'r1',
      'button': 'ok',
      'keepFile': true,
    });
    expect(types(), ['askBarClear']);
    sent.clear();
    await host.handle({'type': 'setCrlf', 'value': true});
    expect(sent.single['crlf'], isTrue);
  });

  test('PROBE-H6: every page message of the protocol is one the host knows; '
      'a transport message is counted and not acted on', () async {
    await host.handle({'type': 'reload', '__probeTransport': true});
    expect(sent, isEmpty);
    expect(host.received.single.transport, isTrue);
    expect(mdBrowserCapabilities, hasLength(6));
  });
}
