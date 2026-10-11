/// D36 §3.3: *Reveal in Finder* / *Show in folder*.
library;

import 'dart:io';

/// What the platform calls showing a file in its file manager.
String get webworkRevealLabel => Platform.isMacOS
    ? 'Reveal in Finder'
    : Platform.isWindows
        ? 'Show in Explorer'
        : 'Show in folder';

/// Shows [absolute] in the platform's file manager. Answers whether the
/// file manager accepted it.
Future<bool> webworkReveal(String absolute) async {
  if (Platform.isWindows) {
    await Process.run('explorer', ['/select,', absolute]);
    // explorer answers 1 even when it did what it was asked.
    return true;
  }
  final ProcessResult result;
  if (Platform.isMacOS) {
    result = await Process.run('open', ['-R', absolute]);
  } else {
    final folder = FileSystemEntity.isDirectorySync(absolute)
        ? absolute
        : File(absolute).parent.path;
    result = await Process.run('xdg-open', [folder]);
  }
  return result.exitCode == 0;
}

/// Opens [url] — a web address or `mailto:` — with the platform's own
/// handler. Answers whether it was accepted.
Future<bool> webworkOpenExternal(String url) async {
  final ProcessResult result;
  if (Platform.isWindows) {
    result = await Process.run('rundll32', ['url.dll,FileProtocolHandler', url]);
  } else if (Platform.isMacOS) {
    result = await Process.run('open', [url]);
  } else {
    result = await Process.run('xdg-open', [url]);
  }
  return result.exitCode == 0;
}
