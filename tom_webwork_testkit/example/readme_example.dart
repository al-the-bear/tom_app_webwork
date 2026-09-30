/// The compiled form of the `## Example` section in `../README.md`.
///
/// The `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so.
library;

import 'package:http/http.dart' as http;
import 'package:tom_webwork_testkit/fake_github_server.dart';

Future<void> main() async {
  // A repository that exists, on a server that is not there.
  final server = FakeGitHubServer()..repo('acme/handbook');

  // The client a store or a storage backend is handed in place of a real one.
  final http.Client client = server.client;
  final response = await client.get(
    Uri.parse('${FakeGitHubServer.baseUrl}/repos/acme/handbook/issues'),
  );

  print('${response.statusCode} ${response.body}');
  print(server.repo('acme/handbook').issues.length);
}
