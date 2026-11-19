/// The composed page written to the system's temporary folder, as a file
/// URL (WebView2's `NavigateToString` refuses more than 2 MB).
library;

import 'dart:io';

String writePageFile(String panelId, String html) {
  final dir = Directory.systemTemp.createTempSync('tom_md_probe_');
  final file = File('${dir.path}${Platform.pathSeparator}$panelId.html')
    ..writeAsStringSync(html);
  return file.uri.toString();
}
