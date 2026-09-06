/// woneprpb42 — the request recorder the live key-before-merge case relies on,
/// tested offline.
///
/// `WONEPRPB42-L1` asserts that no request any device made carried a KDBX
/// passphrase, and it asserts it with [CountingHttpClient.mentioning] being
/// *empty*. An empty result from a search proves nothing unless the search can
/// find things — so this suite is the other half of that assertion: the
/// recorder captures what a request actually carried, and the search finds a
/// needle wherever a storage client could have put one, including inside a
/// base64 blob at an alignment a substring search over the body would miss.
///
/// Offline and credential-free, like `woneprpb38_live_settle_test.dart` for the
/// same reason: the live suites are skipped without a token, so the scaffolding
/// they stand on has to be proven where an ordinary `dart test` runs.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'support/github_live.dart';

const needle = 'woneprpb42-secret-9c1f';

/// A record with everything empty but the one field under test.
GitHubRequestRecord record({
  String url = 'https://api.github.com/repos/o/r/git/blobs',
  Map<String, String> headers = const {},
  String body = '',
}) =>
    GitHubRequestRecord(
      method: 'POST',
      shape: '/repos/o/r/git/blobs',
      status: 201,
      elapsed: Duration.zero,
      url: Uri.parse(url),
      headers: headers,
      body: Uint8List.fromList(latin1.encode(body)),
    );

/// The blob-upload body a storage client sends, with [bytes] as its content.
String blobBody(List<int> bytes) =>
    jsonEncode({'content': base64.encode(bytes), 'encoding': 'base64'});

void main() {
  group('woneprpb42 GitHubRequestRecord.mentions', () {
    test('WONEPRPB42-1: finds the needle in the URL, a header, or the body '
        '[0906]', () {
      expect(record(url: 'https://x/?key=$needle').mentions(needle), isTrue);
      expect(record(headers: {'x-key': needle}).mentions(needle), isTrue);
      expect(record(body: 'passphrase: $needle').mentions(needle), isTrue);
    });

    test('WONEPRPB42-2: is silent when the needle is absent, whatever the body '
        'looks like [0906]', () {
      expect(record().mentions(needle), isFalse);
      expect(record(body: 'not json at all').mentions(needle), isFalse);
      expect(
        record(body: jsonEncode({'content': 'plain', 'encoding': 'utf-8'}))
            .mentions(needle),
        isFalse,
      );
      expect(
        record(body: jsonEncode({'content': '%%%', 'encoding': 'base64'}))
            .mentions(needle),
        isFalse,
        reason: 'a content field that is not base64 is not an error',
      );
      // Near-misses are not hits.
      expect(record(body: needle.substring(1)).mentions(needle), isFalse);
    });

    test('WONEPRPB42-3: finds the needle inside a base64 blob at every '
        'alignment, where a plain search over the body would not [0906]', () {
      // A secret written into a container would sit at an arbitrary byte
      // offset, and base64 encodes three bytes at a time — so its encoded
      // form differs with the offset modulo 3, and only one of the three
      // happens to contain the needle's own encoding as a substring.
      var plainSearchMissed = 0;
      for (var offset = 0; offset < 3; offset++) {
        final bytes = [
          ...List.filled(offset, 0x41),
          ...latin1.encode('KDBX header $needle trailing bytes'),
        ];
        final body = blobBody(bytes);
        if (!body.contains(needle) && !body.contains(base64.encode(latin1.encode(needle)))) {
          plainSearchMissed++;
        }
        expect(
          record(body: body).mentions(needle),
          isTrue,
          reason: 'offset $offset',
        );
      }
      expect(
        plainSearchMissed,
        greaterThan(0),
        reason: 'the decode has to be load-bearing for at least one alignment, '
            'or this test proves nothing the body search did not',
      );
    });

    test('WONEPRPB42-4: searches every content field, however nested [0906]',
        () {
      final body = jsonEncode({
        'tree': [
          {'path': 'a', 'content': 'harmless'},
          {
            'path': 'b',
            'content': base64.encode(latin1.encode('x$needle')),
            'encoding': 'base64',
          },
        ],
      });
      expect(record(body: body).mentions(needle), isTrue);
    });
  });

  group('woneprpb42 CountingHttpClient capture', () {
    late List<http.Request> wire;
    late CountingHttpClient counter;

    setUp(() {
      wire = [];
      counter = CountingHttpClient(MockClient((request) async {
        wire.add(request);
        return http.Response('{}', 201);
      }));
    });

    tearDown(() => counter.close());

    test('WONEPRPB42-5: records the URL, headers and body of an http.Request '
        'and forwards it untouched [0906]', () async {
      final request = http.Request(
        'POST',
        Uri.parse('https://api.github.com/repos/o/r/git/blobs'),
      )
        ..headers['authorization'] = 'Bearer token'
        ..bodyBytes = latin1.encode(blobBody(latin1.encode('ab$needle')));

      await counter.send(request);

      final recorded = counter.requests.single;
      expect(recorded.url, request.url);
      expect(recorded.headers['authorization'], 'Bearer token');
      expect(recorded.body, request.bodyBytes);
      expect(recorded.status, 201);
      // What reached the wire is what was sent — asserted on the request's
      // parts rather than its identity, because the fake on the far side
      // rebuilds every request it receives and identity is its business.
      expect(wire.single.method, 'POST');
      expect(wire.single.url, request.url);
      expect(wire.single.headers['authorization'], 'Bearer token');
      expect(wire.single.bodyBytes, request.bodyBytes);
      expect(counter.mentioning(needle), [recorded]);
      expect(counter.mentioning('absent'), isEmpty);
    });

    test('WONEPRPB42-6: a streamed request is read, recorded, and rebuilt with '
        'the same bytes on the wire [0906]', () async {
      final bytes = latin1.encode('streamed $needle');
      final request = http.StreamedRequest(
        'PUT',
        Uri.parse('https://api.github.com/repos/o/r/contents/f'),
      )..headers['x-test'] = 'streamed';
      request.sink.add(bytes);
      unawaited(request.sink.close());

      await counter.send(request);

      expect(counter.requests.single.body, bytes);
      expect(counter.requests.single.headers['x-test'], 'streamed');
      expect(wire.single.method, 'PUT');
      expect(wire.single.url, request.url);
      expect(wire.single.headers['x-test'], 'streamed');
      expect(
        wire.single.bodyBytes,
        bytes,
        reason: 'recording a stream must not change what reaches the remote',
      );
      expect(counter.mentioning(needle), hasLength(1));
    });
  });
}
