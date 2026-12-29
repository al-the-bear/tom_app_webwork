/// `tom_webwork_build` — started by `buildkit -p WWBUILD :tool ci -- <stages>`.
///
/// ```bash
/// dart run bin/tom_webwork_build.dart :all
/// ```
library;

import 'package:tom_webwork_build/tom_webwork_build.dart';

Future<void> main(List<String> args) async {
  // runToCompletion sets the exit code and never calls exit(), so the summary
  // line written by the run is flushed and stays the last line of output.
  await webworkCiRunner().runToCompletion(args);
}
