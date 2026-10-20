/// The compiled form of the `## Example` section in `../README.md`.
///
/// The `dart` fence in that section appears here verbatim, and
/// `tom_webwork_core`'s `wonecodeprpb4_package_readme_test.dart` fails if it
/// stops doing so.
library;

import 'package:tom_webwork_testkit/memory_remote.dart';

Future<void> main() async {
  // A remote with nothing committed yet, and the storage backend over it.
  final remote = MemoryRemote();
  final storage = MemoryStorage(remote);

  // Neither has a head until something is committed.
  print(remote.headOf('mem:/library/handbook.webwork'));
  print(await storage.headOf('mem:/library/handbook.webwork'));
}
