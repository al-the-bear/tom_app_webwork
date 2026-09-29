/// The context assembler (D13 §3). Given a focus section it produces the
/// text a feature attaches to a [WebworkAiRequest], and says what it left out.
///
/// It holds **no walk and no projection**. The text is the D5 §7 rendering —
/// the same visitor and the same per-type projections that print and copy
/// use, in the plain-text flavor — so a model is told what a reader is shown:
/// a sheet's computed values, a task's status and due date, a script as a
/// fenced region. What is here is what only a model's context needs: a
/// budget, and an assertion.
library;

import '../model/document.dart';
import '../model/password_exclusion.dart';
import '../model/ref_resolver.dart';
import '../serialize/print_job.dart';

/// Metadata describing how a context was assembled (D13 §3).
class WebworkAiContextMetadata {
  /// Rough token estimate of the assembled text (chars / 4).
  final int approxTokens;

  /// Whether the assembler dropped material to fit `maxContextTokens`.
  final bool truncated;

  /// The sections dropped, outermost first. A reference that did not resolve
  /// is a section here too, by the id the reference names.
  final List<String> elidedSectionIds;

  const WebworkAiContextMetadata({
    required this.approxTokens,
    required this.truncated,
    required this.elidedSectionIds,
  });
}

/// An assembled context: the text to send plus how it was built.
class WebworkAiAssembledContext {
  final String text;
  final WebworkAiContextMetadata metadata;

  const WebworkAiAssembledContext({
    required this.text,
    required this.metadata,
  });
}

/// How the assembler obtains the §7 rendering. [webworkRenderContext] in
/// every build; a test supplies another to show what the assertion refuses.
typedef WebworkContextRenderer = WebworkContextRendering Function({
  required WebworkDocument document,
  required String rootId,
  required WebworkDocumentResolver resolver,
});

WebworkContextRendering _render({
  required WebworkDocument document,
  required String rootId,
  required WebworkDocumentResolver resolver,
}) =>
    webworkRenderContext(
      document: document,
      rootId: rootId,
      resolver: resolver,
    );

/// Builds AI request context from the document tree (D13 §3).
class WebworkAiContextAssembler {
  final WebworkContextRenderer _renderer;

  const WebworkAiContextAssembler({WebworkContextRenderer renderer = _render})
      : _renderer = renderer;

  /// Assembles context for [focusId] within [document].
  ///
  /// The focus is Markdown level 1 and everything under it is rebased to it
  /// (D5 §6), so the model sees a self-contained excerpt.
  ///
  /// When [maxContextTokens] is positive and the text exceeds it, whole
  /// sections are dropped from the **end** of the walk — the material
  /// furthest from the focus — until it fits. The focus itself is always
  /// kept. What was dropped is in
  /// [WebworkAiContextMetadata.elidedSectionIds].
  WebworkAiAssembledContext assemble(
    WebworkDocument document,
    String focusId, {
    WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
    int maxContextTokens = 0,
  }) {
    if (!document.sections.containsKey(focusId)) {
      return const WebworkAiAssembledContext(
        text: '',
        metadata: WebworkAiContextMetadata(
          approxTokens: 0,
          truncated: false,
          elidedSectionIds: [],
        ),
      );
    }

    final rendering = _renderer(
      document: document,
      rootId: focusId,
      resolver: resolver,
    );
    assert(_passwordsAreTitlesOnly(document, rendering, resolver));

    final elided = <String>[];
    var kept = rendering.pages;
    if (maxContextTokens > 0) {
      while (kept.length > 1 && _tokens(_join(kept)) > maxContextTokens) {
        elided.add(kept.last.sectionId);
        kept = kept.sublist(0, kept.length - 1);
      }
    }

    final text = _join(kept);
    return WebworkAiAssembledContext(
      text: text,
      metadata: WebworkAiContextMetadata(
        approxTokens: _tokens(text),
        truncated: elided.isNotEmpty,
        elidedSectionIds: List.unmodifiable(elided),
      ),
    );
  }

  /// D13 §4 rule 1's assertion.
  ///
  /// The guarantee is structural and is not made here: a password section's
  /// fields are in no §7 projection, so there is nothing to filter. This
  /// checks that the structure is still what it is believed to be — that the
  /// page of a password section is its heading line and nothing else. It
  /// fails if a projection is ever registered that emits a body for one.
  static bool _passwordsAreTitlesOnly(
    WebworkDocument document,
    WebworkContextRendering rendering,
    WebworkDocumentResolver resolver,
  ) {
    for (final page in rendering.pages) {
      final section = document.sections[page.sectionId];
      if (section == null || !webworkWithholdsPasswordContent(section)) {
        continue;
      }
      final lines = page.text.split('\n').where((l) => l.trim().isNotEmpty);
      if (lines.length > 1) {
        throw AssertionError(
          'Password section ${section.id} rendered ${lines.length} lines of '
          'AI context; a password section contributes its title and nothing '
          'else (D13 §4 rule 1).',
        );
      }
    }
    return true;
  }

  static String _join(List<WebworkContextPage> pages) =>
      pages.map((page) => page.text).join('\n\n');

  /// Approximate token count: ~4 characters per token (D13 §3).
  static int _tokens(String text) => (text.length / 4).ceil();
}
