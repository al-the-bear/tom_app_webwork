/// The pure context assembler (spec_ai_integration §3). Given a focus section
/// it produces a Markdown-structured, **password-free**, scope-rebased text
/// block that a feature attaches to a [WebworkAiRequest]. It is pure (no I/O,
/// deterministic) and lives in `tom_webwork_core` so the privacy guarantee is
/// enforced structurally, at the point that turns sections into text.
library;

import '../model/ref_resolver.dart';
import '../model/document.dart';
import '../model/section.dart';
import '../search/section_text.dart';

/// Metadata describing how a context was assembled (spec_ai_integration §3).
class WebworkAiContextMetadata {
  /// Rough token estimate of the assembled text (chars / 4).
  final int approxTokens;

  /// Whether the assembler dropped material to fit `maxContextTokens`.
  final bool truncated;

  /// Section ids elided by truncation, outermost first.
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

/// Builds AI request context from the document tree (spec_ai_integration §3).
///
/// The focus section becomes Markdown level 1; its descendants rebase relative
/// to it (level 2, 3, …) — the same scope-rebasing the serialize-to-rich-text
/// visitor uses, so the model sees a self-contained excerpt rather than
/// absolute document depths. Body text comes exclusively from the
/// password-safe [defaultSectionTextExtractors] (overridable), which return
/// `''` for [WebworkSectionType.password]; the assembler additionally asserts
/// no password body ever reaches the output, so a mis-registered extractor
/// fails loudly instead of leaking.
class WebworkAiContextAssembler {
  final Map<WebworkSectionType, WebworkSectionTextExtractor> _extractors;

  WebworkAiContextAssembler({
    Map<WebworkSectionType, WebworkSectionTextExtractor>? extractors,
  }) : _extractors = {
          ...defaultSectionTextExtractors(),
          ...?extractors,
        };

  /// Assembles context for [focusId] within [document].
  ///
  /// The walk is depth-first pre-order over resolved children (internal and
  /// external), rebasing headline levels to the focus and cutting cycles at the
  /// closing edge — mirroring [WebworkTocVisitor]. When [maxContextTokens] is
  /// positive and the full text exceeds it, whole outer-scope sections are
  /// dropped first (the focus and its nearest descendants are kept) and their
  /// ids recorded in [WebworkAiContextMetadata.elidedSectionIds].
  WebworkAiAssembledContext assemble(
    WebworkDocument document,
    String focusId, {
    WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
    int maxContextTokens = 0,
  }) {
    final focus = document.sections[focusId];
    if (focus == null) {
      return const WebworkAiAssembledContext(
        text: '',
        metadata: WebworkAiContextMetadata(
          approxTokens: 0,
          truncated: false,
          elidedSectionIds: [],
        ),
      );
    }

    final blocks = <_SectionBlock>[];
    _visit(
      document: document,
      section: focus,
      level: 1,
      ancestors: {focus.id},
      resolver: resolver,
      out: blocks,
    );

    // Truncate by dropping outermost (deepest, last-emitted) blocks first,
    // always keeping the focus (blocks.first).
    final elided = <String>[];
    var kept = blocks;
    if (maxContextTokens > 0) {
      while (kept.length > 1 &&
          _tokens(_render(kept)) > maxContextTokens) {
        final dropped = kept.last;
        elided.add(dropped.sectionId);
        kept = kept.sublist(0, kept.length - 1);
      }
    }

    final text = _render(kept);
    return WebworkAiAssembledContext(
      text: text,
      metadata: WebworkAiContextMetadata(
        approxTokens: _tokens(text),
        truncated: elided.isNotEmpty,
        elidedSectionIds: List.unmodifiable(elided),
      ),
    );
  }

  void _visit({
    required WebworkDocument document,
    required WebworkSection section,
    required int level,
    required Set<String> ancestors,
    required WebworkDocumentResolver resolver,
    required List<_SectionBlock> out,
  }) {
    out.add(_blockFor(section, level));

    for (final child in section.children) {
      final resolved =
          document.resolveRef(child.ref, resolver: resolver);
      if (resolved == null) continue; // unresolved refs contribute nothing
      if (ancestors.contains(resolved.id)) continue; // cut cycles
      _visit(
        document: document,
        section: resolved,
        level: level + 1,
        ancestors: {...ancestors, resolved.id},
        resolver: resolver,
        out: out,
      );
    }
  }

  _SectionBlock _blockFor(WebworkSection section, int level) {
    final extractor = _extractors[section.type];
    final body = extractor == null ? '' : extractor(section);
    // Structural privacy backstop: password bodies must be empty. A
    // mis-registered extractor is a bug that must fail loudly, not leak.
    assert(
      section.type != WebworkSectionType.password || body.isEmpty,
      'Password section ${section.id} produced non-empty AI context body; '
      'password content must never be assembled for a model.',
    );
    return _SectionBlock(
      sectionId: section.id,
      level: level,
      headline: section.headline,
      body: section.type == WebworkSectionType.password ? '' : body,
    );
  }

  String _render(List<_SectionBlock> blocks) {
    final buffer = StringBuffer();
    for (final block in blocks) {
      if (buffer.isNotEmpty) buffer.write('\n\n');
      buffer.write('${'#' * block.level} ${block.headline}');
      if (block.body.isNotEmpty) {
        buffer.write('\n\n${block.body}');
      }
    }
    return buffer.toString();
  }

  /// Approximate token count: ~4 characters per token (spec_ai_integration §3).
  int _tokens(String text) => (text.length / 4).ceil();
}

class _SectionBlock {
  final String sectionId;
  final int level;
  final String headline;
  final String body;

  const _SectionBlock({
    required this.sectionId,
    required this.level,
    required this.headline,
    required this.body,
  });
}
