/// The helpers answer at all: each is used by suites elsewhere, and this
/// holds that the package stands on its own.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_testkit/tom_webwork_testkit.dart';

void main() {
  test('TESTKIT-1: the fake server answers for a repository it holds', () async {
    final server = FakeGitHubServer()..repo('acme/handbook');
    final response = await server.client.get(
      Uri.parse('${FakeGitHubServer.baseUrl}/repos/acme/handbook/issues'),
    );
    expect(response.statusCode, 200);
    expect(server.repo('acme/handbook').issues, isEmpty);
  });

  test('TESTKIT-2: the repository root is found from this package', () {
    final root = findWebworkRepoRoot();
    expect(
      File('${root.path}/tom_webwork_testkit/pubspec.yaml').existsSync(),
      isTrue,
    );
  });

  test('TESTKIT-3: a remote with nothing committed has no head', () async {
    final remote = MemoryRemote();
    expect(remote.headOf('mem:/library/handbook.webwork'), isNull);
    expect(
      await MemoryStorage(remote).headOf('mem:/library/handbook.webwork'),
      isNull,
    );
  });
}
