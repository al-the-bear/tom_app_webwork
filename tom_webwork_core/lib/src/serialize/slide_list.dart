/// D22 §3 / §8.1 — the slide-list IR and the D5 §8 presentation profile.
///
/// No second walk: a deck is the D5 §7 visitor's page stream — the root's own
/// page first, each child section's page after it depth-first, embedded
/// sections inside their host's page (D22 §3.1 is that walk with "page" read
/// as "slide"). What this file adds is only what a deck decides differently
/// from print: which pages become slides, and that a password section is never
/// one, not even as the root.
library;

import '../model/document.dart';
import '../model/password_exclusion.dart';
import '../model/ref_resolver.dart';
import '../model/section.dart';
import 'html_emitter.dart';
import 'serialize_visitor.dart';
import 'serialized_block.dart';

/// One slide of the IR: a section's page, at its position in the deck.
class WebworkSlide {
  /// The section the slide is — the unresolved target id for a placeholder.
  final String sectionUuid;

  /// The slide's position, from 0 (the deck root's own page).
  final int slideIndex;

  /// The page the visitor produced — headline, body and embedded sections,
  /// already rebased. Exporters render this and never the tree (§8.1).
  final WebworkSerializedPage page;

  /// The section's §2.1 marker, or null (also for a placeholder).
  final WebworkPresentation? presentation;

  /// True for a reference that did not resolve, or closed a cycle: the slide
  /// keeps its slot so the deck's numbering does not depend on resolvability
  /// (§3.1), and its body is the D5 §7 marker.
  final bool placeholder;

  const WebworkSlide({
    required this.sectionUuid,
    required this.slideIndex,
    required this.page,
    required this.presentation,
    required this.placeholder,
  });

  /// Presenter notes — for the presenter view and the PPTX/ODP notes page;
  /// never on the slide face (§2.1).
  String? get notes => presentation?.notes;
}

/// The D22 slide-list IR: the deterministic `(sectionUuid, slideIndex)`
/// sequence a view and every exporter consume (§3.1, S21).
class WebworkSlideList {
  final String rootId;
  final List<WebworkSlide> slides;
  final WebworkDeckFilter filter;
  final WebworkDeckAspect aspect;

  /// The deck-default background (§5); a slide's own overrides it.
  final String? background;

  final List<String> warnings;
  final Set<String> unloadedDocuments;

  const WebworkSlideList({
    required this.rootId,
    required this.slides,
    required this.filter,
    required this.aspect,
    this.background,
    this.warnings = const [],
    this.unloadedDocuments = const {},
  });

  bool get isEmpty => slides.isEmpty;
}

/// The deck rooted at [rootId] (§3).
///
/// [filter] overrides the root's own `presentation.filter`; the default is
/// `all`. Under `slides` only sections marked `presentation.slide: true`
/// become slides, though the walk still descends through the others, and a
/// placeholder is skipped with a warning (its target's flag is unknowable).
///
/// A password section is excluded entirely — no slide, its subtree not
/// walked — and a password **root** yields an empty deck rather than the
/// Title-only page plain print gives it (§8.1: stricter than D5 §8).
WebworkSlideList webworkSlideList({
  required WebworkDocument document,
  required String rootId,
  WebworkDeckFilter? filter,
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  WebworkSerializeVisitor? visitor,
  DateTime? today,
}) {
  final root = document.sections[rootId];
  final marker = root == null || webworkWithholdsPasswordContent(root)
      ? null
      : root.presentation;
  final effectiveFilter = filter ?? marker?.filter ?? WebworkDeckFilter.all;
  final aspect = marker?.aspect ?? WebworkDeckAspect.sixteenNine;

  if (root == null) {
    return WebworkSlideList(
      rootId: rootId,
      slides: const [],
      filter: effectiveFilter,
      aspect: aspect,
      warnings: ['Root section $rootId is not in the document'],
    );
  }
  if (webworkWithholdsPasswordContent(root)) {
    return WebworkSlideList(
      rootId: rootId,
      slides: const [],
      filter: effectiveFilter,
      aspect: aspect,
      warnings: [
        'Password section "${root.headline}" is never presented; the deck is '
            'empty.',
      ],
    );
  }

  final stream = (visitor ?? WebworkSerializeVisitor()).serialize(
    document,
    rootId,
    profile: WebworkSerializeProfile(
      scope: WebworkSerializeScope.subtree,
      target: WebworkSerializeTarget.presentation,
      today: today,
    ),
    resolver: resolver,
  );

  final warnings = [...stream.warnings];
  final slides = <WebworkSlide>[];
  for (final page in stream.pages) {
    final only = page.blocks.length == 1 ? page.blocks.single : null;
    final kind = only is WebworkMarkerBlock ? only.kind : null;
    if (kind == WebworkMarkerKind.passwordExcluded) continue;
    final placeholder =
        kind == WebworkMarkerKind.unresolvedReference ||
        kind == WebworkMarkerKind.cycle;

    final section = placeholder
        ? null
        : page.ref == null
        ? root
        : document.resolveRef(page.ref!, resolver: resolver);
    final presentation = section?.presentation;

    if (effectiveFilter == WebworkDeckFilter.slides) {
      if (placeholder) {
        warnings.add(
          'Slide for ${page.ref?.encode() ?? page.sectionId} was '
          'skipped: its target cannot be resolved, so whether it is a '
          'summary slide is unknown.',
        );
        continue;
      }
      if (presentation?.slide != true) continue;
    }
    slides.add(
      WebworkSlide(
        sectionUuid: page.sectionId,
        slideIndex: slides.length,
        page: page,
        presentation: presentation,
        placeholder: placeholder,
      ),
    );
  }

  return WebworkSlideList(
    rootId: rootId,
    slides: List.unmodifiable(slides),
    filter: effectiveFilter,
    aspect: aspect,
    background: marker?.background,
    warnings: List.unmodifiable(warnings),
    unloadedDocuments: stream.unloadedDocuments,
  );
}

/// What the presentation profile produced (D5 §8, D22 §8.1).
class WebworkPresentationRendering {
  /// A self-contained deck: one `<section>` per slide, one slide per printed
  /// page, inline styles and no external reference of any kind.
  final String html;
  final int slideCount;
  final List<String> warnings;
  final Set<String> unloadedDocuments;

  const WebworkPresentationRendering({
    required this.html,
    required this.slideCount,
    required this.warnings,
    this.unloadedDocuments = const {},
  });
}

/// The D5 §8 **presentation profile** over [slides]: one slide per page in
/// the deck's aspect box, the background behind each, no running head or
/// footer unless [slideNumbers] asks for the number. Speaker notes never
/// reach the face.
///
/// Rendered from the IR alone — it takes no document, which is what makes
/// "exporters never re-walk the tree" (§8.1) structural. Overflow clips at
/// the slide box; reporting which slides overflowed is a render-backend
/// measurement this document cannot take (§3.3).
///
/// Backgrounds: a `#RRGGBB` colour is drawn. A built-in template id or a D21
/// asset id is carried on the slide as `data-background` for a backend that
/// resolves it — the template set and image backgrounds are D22 §5's
/// wave-2 work.
WebworkPresentationRendering webworkRenderPresentation(
  WebworkSlideList slides, {
  required String deckTitle,
  bool slideNumbers = false,
}) {
  const fragments = WebworkHtmlEmitter();
  String esc(String text) => WebworkHtmlEmitter.escape(text);
  final (width, height) = switch (slides.aspect) {
    WebworkDeckAspect.sixteenNine => (16, 9),
    WebworkDeckAspect.fourThree => (4, 3),
  };
  final colour = RegExp(r'^#[0-9A-Fa-f]{6}$');

  final out = StringBuffer()
    ..writeln('<!DOCTYPE html>')
    ..writeln('<html lang="en">')
    ..writeln('<head>')
    ..writeln('<meta charset="utf-8">')
    ..writeln(
      '<title>${esc(deckTitle.trim().isEmpty ? 'Webwork' : deckTitle)}'
      '</title>',
    )
    ..writeln('<style>')
    ..writeln('@page { size: ${width}in ${height}in; margin: 0; }')
    ..writeln('body { margin: 0; font-family: sans-serif; }')
    ..writeln(
      '.webwork-slide { box-sizing: border-box; width: ${width}in; '
      'height: ${height}in; padding: 0.6in; overflow: hidden; '
      'position: relative; break-after: page; page-break-after: always; }',
    )
    ..writeln(
      '.webwork-slide:last-child { break-after: auto; '
      'page-break-after: auto; }',
    )
    ..writeln(
      '.webwork-slide-number { position: absolute; right: 0.3in; '
      'bottom: 0.2in; font-size: 0.8em; }',
    )
    ..writeln('</style>')
    ..writeln('</head>')
    ..writeln('<body>');

  for (final slide in slides.slides) {
    final background = slide.presentation?.background ?? slides.background;
    final drawn = background != null && colour.hasMatch(background);
    out
      ..write('<section class="webwork-slide"')
      ..write(' data-section="${esc(slide.sectionUuid)}"')
      ..write(' data-slide="${slide.slideIndex}"')
      ..write(
        slide.presentation?.layout == null
            ? ''
            : ' data-layout="${slide.presentation!.layout!.name}"',
      )
      ..write(
        background == null || drawn
            ? ''
            : ' data-background="${esc(background)}"',
      )
      ..write(drawn ? ' style="background-color: $background"' : '')
      ..writeln('>')
      ..write(fragments.emit(slide.page.blocks));
    if (slideNumbers) {
      out.writeln(
        '<div class="webwork-slide-number">'
        '${slide.slideIndex + 1}</div>',
      );
    }
    out.writeln('</section>');
  }
  out
    ..writeln('</body>')
    ..writeln('</html>');

  return WebworkPresentationRendering(
    html: out.toString(),
    slideCount: slides.slides.length,
    warnings: slides.warnings,
    unloadedDocuments: slides.unloadedDocuments,
  );
}
