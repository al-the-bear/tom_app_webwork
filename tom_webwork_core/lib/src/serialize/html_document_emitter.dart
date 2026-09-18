/// The §8 **document** assembly: a [WebworkSerializedStream] wrapped into one
/// standalone HTML file.
library;

import 'html_emitter.dart';
import 'print_job.dart';
import 'serialize_visitor.dart';

/// Wraps the §7 HTML flavor into a complete, **self-contained** document.
///
/// Self-contained is a requirement, not a preference (§8: "one self-contained
/// file, inline styles"). An exported page that referenced a stylesheet would
/// open unstyled on the machine it was sent to, which is the one machine the
/// export exists for. So: no `<link>`, no `<script>`, no web font, no external
/// image host — everything the file needs is between its own two tags, and a
/// test asserts it by looking for what must not be there.
///
/// The third emitter, and it is an emitter in the same sense as the other two:
/// it consumes the published IR and owns no traversal. Page geometry, running
/// chrome and the §8 page-break rule are all expressible over the stream's
/// *pages*, which is what makes them chrome rather than a second walk.
class WebworkHtmlDocumentEmitter {
  const WebworkHtmlDocumentEmitter();

  String emit(
    WebworkSerializedStream stream, {
    required String documentTitle,
    List<String> sectionPath = const [],
    WebworkPrintChrome chrome = const WebworkPrintChrome(),
    DateTime? printedAt,
    bool pageBreakPerTopLevelChild = true,
  }) {
    const fragments = WebworkHtmlEmitter();
    final title = documentTitle.trim().isEmpty ? 'Webwork' : documentTitle;
    final out = StringBuffer()
      ..writeln('<!DOCTYPE html>')
      ..writeln('<html lang="en">')
      ..writeln('<head>')
      ..writeln('<meta charset="utf-8">')
      ..writeln('<meta name="viewport" content="width=device-width, '
          'initial-scale=1">')
      ..writeln('<title>${WebworkHtmlEmitter.escape(title)}</title>')
      ..writeln('<style>')
      ..writeln(_styles(chrome))
      ..writeln('</style>')
      ..writeln('</head>')
      ..writeln('<body>');

    if (chrome.titleAndPath) {
      out
        ..writeln('<header class="webwork-running-head">')
        ..writeln('<span class="webwork-doc-title">'
            '${WebworkHtmlEmitter.escape(title)}</span>')
        ..writeln(sectionPath.isEmpty
            ? ''
            : '<span class="webwork-doc-path">'
                '${WebworkHtmlEmitter.escape(sectionPath.join(' › '))}</span>')
        ..writeln('</header>');
    }

    for (var i = 0; i < stream.pages.length; i++) {
      final page = stream.pages[i];
      // §8: a *top-level child* starts a new page. `path` is the trail from the
      // run's root, so depth 2 is exactly "a child of the printed section" —
      // and reading it off the published intermediate rather than off the model
      // is what keeps this an emitter. Never before the first page: a break
      // there prints one blank sheet and nothing else.
      final breaks =
          pageBreakPerTopLevelChild && i > 0 && page.path.length == 2;
      out
        ..writeln('<section class="webwork-page'
            '${breaks ? ' webwork-break-before' : ''}" '
            'data-section="${WebworkHtmlEmitter.escape(page.sectionId)}">')
        ..write(fragments.emit(page.blocks))
        ..writeln('</section>');
    }

    if (chrome.printDate) {
      final stamp = (printedAt ?? DateTime.now()).toLocal();
      out.writeln('<footer class="webwork-running-foot">'
          'Printed ${_date(stamp)}</footer>');
    }

    out
      ..writeln('</body>')
      ..writeln('</html>');
    return out.toString();
  }

  /// The whole stylesheet, inline. Deliberately small and unopinionated: this
  /// is a print rendering, so it sets page geometry, readable body text and
  /// the break rule, and leaves everything else to the user agent's defaults —
  /// which are already tuned for exactly this document shape.
  static String _styles(WebworkPrintChrome chrome) => '''
:root { color-scheme: light; }
body {
  font-family: Georgia, 'Times New Roman', serif;
  font-size: 11pt; line-height: 1.45; color: #111; background: #fff;
  margin: 0 auto; padding: 1.5rem; max-width: 46rem;
}
h1, h2, h3, h4, h5, h6 { font-family: Helvetica, Arial, sans-serif; line-height: 1.2; }
pre { background: #f5f5f5; padding: .6em .8em; overflow-x: auto; }
pre, code { font-family: 'SFMono-Regular', Menlo, Consolas, monospace; font-size: .9em; }
table { border-collapse: collapse; width: 100%; }
th, td { border: 1px solid #bbb; padding: .3em .5em; text-align: left; vertical-align: top; }
thead th { background: #eee; }
blockquote { border-left: 3px solid #ccc; margin-left: 0; padding-left: .8em; color: #444; }
ul, ol { padding-left: 1.4em; }
li input[type=checkbox] { margin-right: .4em; }
img { max-width: 100%; }
.webwork-embed { border-left: 2px solid #e0e0e0; padding-left: .8em; }
.webwork-marker { color: #8a6d00; font-style: italic; }
.webwork-running-head, .webwork-running-foot {
  font-family: Helvetica, Arial, sans-serif; font-size: 9pt; color: #555;
  border-bottom: 1px solid #ddd; padding-bottom: .4em; margin-bottom: 1.2em;
  display: flex; gap: 1em; justify-content: space-between;
}
.webwork-running-foot { border-bottom: 0; border-top: 1px solid #ddd; padding: .4em 0 0; margin: 1.6em 0 0; }
.webwork-page-break { break-before: page; page-break-before: always; height: 0; }
@media print {
  body { padding: 0; max-width: none; }
  .webwork-break-before { break-before: page; page-break-before: always; }
  .webwork-running-head, .webwork-running-foot { position: fixed; left: 0; right: 0; }
  .webwork-running-head { top: 0; }
  .webwork-running-foot { bottom: 0; }
}
@page {
  margin: 18mm 16mm;
${chrome.pageNumbers ? '  @bottom-right { content: counter(page) " / " counter(pages); font-family: Helvetica, Arial, sans-serif; font-size: 9pt; color: #555; }' : ''}
}
''';

  static String _date(DateTime at) => '${at.year.toString().padLeft(4, '0')}-'
      '${at.month.toString().padLeft(2, '0')}-'
      '${at.day.toString().padLeft(2, '0')} '
      '${at.hour.toString().padLeft(2, '0')}:'
      '${at.minute.toString().padLeft(2, '0')}';
}
