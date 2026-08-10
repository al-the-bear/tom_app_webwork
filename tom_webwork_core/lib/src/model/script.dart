import '../serialize/plain_text_emitter.dart';
import '../serialize/section_projection.dart';
import '../serialize/serialized_block.dart';
import 'document.dart';
import 'mutation.dart';
import 'section.dart';

/// The C9 `script` body (D33 §2): `content: {language, source}`, where
/// `source` is the one designated block-scalar key of the format spec's §3.4
/// rule 4.
class WebworkScript {
  /// Source language; `dart` is the only value wave 1 defines.
  final String language;

  /// The script source, verbatim.
  final String source;

  const WebworkScript({this.language = defaultLanguage, required this.source});

  static const String defaultLanguage = 'dart';
}

/// Codec between [WebworkScript] and the C9 `script` `content` map, plus the
/// type's D5 §7 projection.
class WebworkScriptCodec {
  const WebworkScriptCodec();

  WebworkScript scriptFromContent(Map<String, Object?> content) => WebworkScript(
        language:
            (content['language'] as String?) ?? WebworkScript.defaultLanguage,
        source: (content['source'] as String?) ?? '',
      );

  WebworkScript scriptFromSection(WebworkSection section) {
    if (section.type != WebworkSectionType.script) {
      throw StateError(
          'Section ${section.id} is ${section.type.name}, not script');
    }
    return scriptFromContent(section.content);
  }

  Map<String, Object?> contentFromScript(WebworkScript script) => {
        'language': script.language,
        'source': script.source,
      };

  /// Replaces [section]'s body with [script]'s, through the D2 §2.3 mutation
  /// API. Returns the inverse, or null when the body was already this.
  WebworkSectionEdit? storeScriptInSection(
    WebworkSection section,
    WebworkScript script, {
    String label = 'Edit script',
  }) {
    if (section.type != WebworkSectionType.script) {
      throw StateError(
          'Section ${section.id} is ${section.type.name}, not script');
    }
    return webworkWriteContent(section, contentFromScript(script),
        label: label);
  }

  /// The D5 §7 projection: **a fenced code region**, rendered as code and
  /// never as executable.
  ///
  /// The visitor is pure and no export path runs a script — which is why the
  /// projection is a [WebworkCodeBlock] and not, say, "the script's output".
  /// A Markdown fence in the plain-text flavor; `<pre><code
  /// class="language-dart">` in HTML, hence in PDF and print.
  List<WebworkSerializedBlock> project(WebworkScript script) => [
        WebworkCodeBlock(language: script.language, source: script.source),
      ];

  /// [project] over a `script` section — the [WebworkSectionProjection] the §7
  /// registry binds.
  List<WebworkSerializedBlock> projectBody(WebworkProjectionContext context) =>
      project(scriptFromSection(context.section));

  /// The plain-text flavor of [project] — derived, never written twice.
  List<String> plainTextLines(WebworkScript script) =>
      const WebworkPlainTextEmitter().emit(project(script));
}
