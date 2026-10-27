/// The README's example: what a run would cover, without running it.
///
/// ```bash
/// cd tom_webwork_build
/// dart run example/readme_example.dart
/// ```
library;

import 'package:tom_build_base/ci.dart';
import 'package:tom_webwork_build/tom_webwork_build.dart';

void main() {
  final workspace = WebworkCiWorkspace.find();
  for (final package in workspace.discoverPackages()) {
    print('${package.name} (${package.isFlutter ? 'flutter' : 'dart'})');
  }
  for (final package in workspace.sharedPackages()) {
    print('shared: ${package.name}');
  }
  print('lock: ${workspace.flutterLockPath()}');
  final stages = resolveCiStages(
    ['all'],
    stages: webworkCiStages,
    inAll: webworkCiInAll(),
  );
  print('stages: ${stages.join(' ')}');
}
