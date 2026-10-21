import 'package:tom_webwork_testkit/script_editor_summaries.dart';

void main() {
  // The bundle files every composition root commits under
  // assets/summaries/, and which the staleness check rebuilds.
  webworkScriptSummaryFiles.forEach(print);
}
