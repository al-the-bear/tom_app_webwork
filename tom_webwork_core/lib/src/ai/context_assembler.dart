/// The context assembler (D13 §3). Given a focus section it produces the
/// text a feature attaches to a [WebworkAiRequest], and says what it left out.
///
/// It holds **no walk and no projection**. The text is the D5 §7 rendering —
/// the same visitor and the same per-type projections that print and copy
/// use, in the plain-text flavor — so a model is told what a reader is shown:
/// a sheet's computed values, a task's status and due date, a script as a
/// fenced region. What is here is what only a model's context needs: a
/// budget, and a check that throws in every build.
library;

import '../model/document.dart';
import '../model/password_exclusion.dart';
import '../model/ref_resolver.dart';
import '../serialize/print_job.dart';

/// Metadata describing how a context was assembled (D13 §3) — what is in it,
/// and what was left out and why.
///
/// Two reasons a section is not in the text, and they are kept apart because a
/// model should treat them differently: [elidedSectionIds] were dropped to fit
/// the budget and say nothing about the material, while [excludedSectionIds]
/// belong to a document whose effective AI state is off (§4.2) — the user
/// decided they are not to be read. Both travel on the request
/// ([WebworkAiRequest.contextMetadata]), and a provider tells the model about
/// both ([webworkAiElisionNote]).
class WebworkAiContextMetadata {
  /// Rough token estimate of the assembled text (chars / 4).
  final int approxTokens;

  /// Whether the assembler dropped material to fit `maxContextTokens`.
  final bool truncated;

  /// The sections whose pages the text carries, in walk order — the focus
  /// first. What D13 §12.2's `userPrompt` names in place of the text itself.
  final List<String> includedSectionIds;

  /// The sections dropped to fit the budget, outermost first. A reference that
  /// did not resolve is a section here too, by the id the reference names.
  final List<String> elidedSectionIds;

  /// The sections left out because their document's effective AI state is
  /// off (§4.2, §5.5), in walk order, by the id the reference names. Their
  /// text, headline included, is in no page.
  final List<String> excludedSectionIds;

  const WebworkAiContextMetadata({
    required this.approxTokens,
    required this.truncated,
    this.includedSectionIds = const [],
    required this.elidedSectionIds,
    this.excludedSectionIds = const [],
  });

  /// The metadata of a request that carries no assembled context.
  static const none = WebworkAiContextMetadata(
    approxTokens: 0,
    truncated: false,
    elidedSectionIds: [],
  );

  /// Whether nothing the walk reached was left out.
  bool get isComplete => elidedSectionIds.isEmpty && excludedSectionIds.isEmpty;
}

/// The note a provider puts after the context so the model knows what is not
/// there (D13 §3), or null when nothing was left out.
///
/// Ids rather than headlines, and for the excluded sections that is the rule
/// rather than a style: a headline is text from a document that opted out, and
/// the opt-out covers every word of it. The ids are what an agent run's tools
/// address sections by, so they are also the useful half.
///
/// One function, in core beside the metadata, so every provider says it the
/// same way — the wording is part of what the model is told, and two
/// providers phrasing it differently would be two prompts for one request.
String? webworkAiElisionNote(WebworkAiContextMetadata metadata) {
  if (metadata.isComplete) return null;
  final lines = <String>[
    'Note on this context: not everything the request covers is included.',
    if (metadata.elidedSectionIds.isNotEmpty)
      '- Left out to fit the context budget '
          '(${metadata.elidedSectionIds.length}): '
          '${metadata.elidedSectionIds.join(', ')}.',
    if (metadata.excludedSectionIds.isNotEmpty)
      '- Excluded because AI is switched off for the document they belong to '
          '(${metadata.excludedSectionIds.length}): '
          '${metadata.excludedSectionIds.join(', ')}. Do not guess at their '
          'content.',
  ];
  return lines.join('\n');
}

/// The D13 §4 rule-1 check failed: a password section's page carried more
/// than its title.
///
/// An [Error], not an exception — nothing in a correct build produces it, so
/// it names a defect rather than a condition to recover from — and thrown in
/// **every** build: an `assert` is stripped from a release build, which is
/// exactly the build in which a leak would reach a model.
final class WebworkAiPasswordContextError extends Error {
  /// The password section whose page had a body.
  final String sectionId;

  /// How many non-blank lines its page had.
  final int lines;

  WebworkAiPasswordContextError(this.sectionId, this.lines);

  @override
  String toString() =>
      'WebworkAiPasswordContextError: password section $sectionId rendered '
      '$lines lines of AI context; a password section contributes its title '
      'and nothing else (D13 §4 rule 1).';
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
/// every build; a test supplies another to show what the check refuses.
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
  ///
  /// A [WebworkWithholdingResolver] is D13 §4.2's context resolver: a
  /// reference into a document it withholds contributes nothing and is listed
  /// in [WebworkAiContextMetadata.excludedSectionIds]. When it withholds
  /// [document] itself, the context is empty and the focus is the excluded
  /// section — the assembler refuses rather than trusting every caller to
  /// have asked first.
  WebworkAiAssembledContext assemble(
    WebworkDocument document,
    String focusId, {
    WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
    int maxContextTokens = 0,
  }) {
    if (!document.sections.containsKey(focusId)) {
      return const WebworkAiAssembledContext(
        text: '',
        metadata: WebworkAiContextMetadata.none,
      );
    }
    if (resolver is WebworkWithholdingResolver &&
        resolver.withholdsDocument(document)) {
      return WebworkAiAssembledContext(
        text: '',
        metadata: WebworkAiContextMetadata(
          approxTokens: 0,
          truncated: false,
          elidedSectionIds: const [],
          excludedSectionIds: List.unmodifiable([focusId]),
        ),
      );
    }

    final rendering = _renderer(
      document: document,
      rootId: focusId,
      resolver: resolver,
    );
    _checkPasswordsAreTitlesOnly(document, rendering);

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
        includedSectionIds:
            List.unmodifiable([for (final page in kept) page.sectionId]),
        elidedSectionIds: List.unmodifiable(elided),
        excludedSectionIds: rendering.excludedSectionIds,
      ),
    );
  }

  /// D13 §4 rule 1's check, run in every build, over **every** page of the
  /// rendering — the focus's document and every document a `$ref` reached.
  ///
  /// The guarantee is structural and is not made here: a password section's
  /// fields are in no §7 projection, so there is nothing to filter. This
  /// checks that the structure is still what it is believed to be — that the
  /// page of a password section is its heading line and nothing else — and
  /// throws [WebworkAiPasswordContextError] if a projection is ever
  /// registered that emits a body for one. It costs one pass over the pages
  /// the request is about to carry anyway.
  ///
  /// A page names its section ([WebworkContextPage.section]), so a password
  /// section of another document is recognised as one; a page that carries
  /// none is looked up in [document], where an id is unambiguous.
  static void _checkPasswordsAreTitlesOnly(
    WebworkDocument document,
    WebworkContextRendering rendering,
  ) {
    for (final page in rendering.pages) {
      final section = page.section ?? document.sections[page.sectionId];
      if (section == null || !webworkWithholdsPasswordContent(section)) {
        continue;
      }
      final lines = page.text.split('\n').where((l) => l.trim().isNotEmpty);
      if (lines.length > 1) {
        throw WebworkAiPasswordContextError(section.id, lines.length);
      }
    }
  }

  static String _join(List<WebworkContextPage> pages) =>
      pages.map((page) => page.text).join('\n\n');

  /// Approximate token count: ~4 characters per token (D13 §3).
  static int _tokens(String text) => (text.length / 4).ceil();
}
