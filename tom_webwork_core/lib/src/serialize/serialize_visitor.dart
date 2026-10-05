import '../model/document.dart';
import '../model/rebased_heading.dart';
import '../model/password.dart';
import '../model/ref.dart';
import '../model/ref_resolver.dart';
import '../model/section.dart';
import '../model/web_embed.dart';
import '../ops/section_refs.dart' show webworkUnplacedEmbeds;
import 'section_projection.dart';
import 'serialized_block.dart';

/// The §8 tree cut — an **explicit parameter**, per seam S10.
enum WebworkSerializeScope {
  /// The selected section plus its embedded sections *and* all child
  /// sections, one continuous document.
  subtree,

  /// The selected section **with its embedded sections** (transclusions are
  /// part of the page) **but not its child sections**.
  thisPage,
}

/// What the stream is being produced for. Backends differ in chrome, not in
/// content: every one of them consumes the same walk (§7, "backends MUST NOT
/// re-implement the walk").
enum WebworkSerializeTarget {
  /// "Copy with formatting" — both flavors always.
  clipboard,

  /// Printer / PDF / HTML file (§8).
  print,

  /// DOCX/XLSX/ODT/ODS backends (D23).
  office,

  /// Slide output (D22's presentation profile).
  presentation,

  /// Static-site generation (D29).
  htmlSite,

  /// The text a model is given (D13 §3).
  ///
  /// The one target whose **content** differs, and in one place only: a
  /// password section reached by the walk contributes its **Title**, where
  /// every other target leaves it out. D13 §4 rule 1 permits a title and
  /// forbids a field, and a model asked to summarize a subtree is told more
  /// by "Bank login" than by a gap. Its fields are in no projection, for any
  /// target.
  context;

  /// Whether a D29 `web_embed` reaches this target live — the sanitized
  /// fragment or iframe — rather than as its §9.4 degrade form (caption, a
  /// plain link, "[interactive embed — view online]").
  ///
  /// The HTML targets: the §8 print rendering (an HTML file a browser opens
  /// and prints), D22's slides (HTML) and D29's site. Clipboard, office and
  /// the model's context get the degrade form: a document format never holds
  /// a live iframe, and neither does text pasted or handed to a model.
  bool get rendersLiveEmbeds => switch (this) {
        WebworkSerializeTarget.print ||
        WebworkSerializeTarget.presentation ||
        WebworkSerializeTarget.htmlSite =>
          true,
        WebworkSerializeTarget.clipboard ||
        WebworkSerializeTarget.office ||
        WebworkSerializeTarget.context =>
          false,
      };
}

/// The knobs §7/§8 expose to a caller.
class WebworkSerializeProfile {
  final WebworkSerializeScope scope;
  final WebworkSerializeTarget target;

  /// §6 nesting limit. Embeds deeper than this render as collapsed markers.
  final int maxEmbedDepth;

  /// Reference date for anything relative in a projection (board `due`
  /// windows). Null means the projection's own default.
  final DateTime? today;

  /// The D3 §1.2 `publishing.embedHosts` a `web_embed` is sanitized against
  /// on render (D29 §9.3).
  final List<String> embedHosts;

  const WebworkSerializeProfile({
    this.scope = WebworkSerializeScope.subtree,
    this.target = WebworkSerializeTarget.clipboard,
    this.maxEmbedDepth = 8,
    this.today,
    this.embedHosts = webworkDefaultEmbedHosts,
  });
}

/// One "page" of the §8 pages hierarchy: a section rendered at a known
/// heading level, with the reference that brought it here.
///
/// A **published intermediate** (seam S21): a backend this document never
/// anticipated must be able to consume it, so the page keeps the section id,
/// the path that reached it, and the rewritable [ref].
class WebworkSerializedPage {
  final String sectionId;

  /// The reference that pulled this page in; null for the run's root.
  final WebworkRef? ref;

  /// Section ids from the run's root to this page, inclusive.
  final List<String> path;

  /// The §6-rebased heading level of this page's headline.
  final int headingLevel;

  /// Headline + body, already rebased.
  final List<WebworkSerializedBlock> blocks;

  /// The section this page renders, from whichever document holds it; null
  /// for a marker page (an unresolved reference, a cycle). What lets a reader
  /// of the page ask about the section itself — D13 §4 rule 1's check asks
  /// whether it is a password — without looking an id up in one document.
  final WebworkSection? section;

  const WebworkSerializedPage({
    required this.sectionId,
    required this.path,
    required this.headingLevel,
    required this.blocks,
    this.ref,
    this.section,
  });
}

/// The result of one serialize run.
class WebworkSerializedStream {
  final List<WebworkSerializedPage> pages;

  /// Human-readable notes a backend surfaces to the user — a truncated embed,
  /// a cycle, an unresolved reference, an excluded password.
  final List<String> warnings;

  /// Locators this run needed and could not see.
  ///
  /// The machine-readable half of the "not loaded" warnings, and the reason a
  /// caller can do something about them: load these, run again, and the run
  /// either resolves or reports a smaller set. Empty means the walk saw
  /// everything it reached for — **not** that every reference resolved, since a
  /// reference into a document that *is* loaded but has no such section is
  /// genuinely broken and stays a marker however many times it is retried.
  final Set<String> unloadedDocuments;

  /// Sections the walk reached for and left out because their document is
  /// withheld ([WebworkWithholdingResolver]), in walk order, by the id the
  /// reference names.
  ///
  /// Such a reference contributes **nothing** — no page, no marker — so this
  /// list is the only trace of it, and the reader that needs it is D13 §3's
  /// elision metadata: a model is told that a section was excluded, never
  /// what it held.
  final List<String> excludedSectionIds;

  const WebworkSerializedStream({
    required this.pages,
    this.warnings = const [],
    this.unloadedDocuments = const {},
    this.excludedSectionIds = const [],
  });

  /// Every block of every page, in walk order — what a flat backend
  /// (clipboard, HTML fragment) consumes.
  List<WebworkSerializedBlock> get blocks =>
      [for (final page in pages) ...page.blocks];
}

/// The D5 §7 serialize visitor — **the** single source for clipboard, export
/// and print.
///
/// It owns exactly three things: the **traversal** (§7 walk order), the **§6
/// scope rebasing**, and the **assembly** into pages. It owns no per-type
/// formatting whatsoever — not as a matter of style, but structurally: it
/// holds a [WebworkSectionProjection] table and never sees a
/// [WebworkSectionType] it could switch on. Adding a tenth content type
/// changes the table, not this file.
///
/// That split is the point of the whole design. The tempting shape — a switch
/// over section types with the formatting written inline — would make every
/// projection exist twice, and the copy in the visitor would be the one that
/// drifts, because it is the one no type's tests cover. Print output silently
/// diverging from copy-paste output is never noticed until a user compares
/// them.
class WebworkSerializeVisitor {
  /// Per-type body projections. Defaults to [webworkDefaultSectionProjections]; a
  /// consumer MAY override an entry, exactly as with the search extractors.
  final Map<WebworkSectionType, WebworkSectionProjection> projections;

  WebworkSerializeVisitor({
    Map<WebworkSectionType, WebworkSectionProjection>? projections,
  }) : projections = projections ?? webworkDefaultSectionProjections();

  /// Serializes the subtree rooted at [rootId] of [document].
  WebworkSerializedStream serialize(
    WebworkDocument document,
    String rootId, {
    WebworkSerializeProfile profile = const WebworkSerializeProfile(),
    WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  }) {
    final root = document.sections[rootId];
    final run = _Run(
      visitor: this,
      document: document,
      resolver: resolver,
      profile: profile,
    );
    if (root == null) {
      return WebworkSerializedStream(
        pages: const [],
        warnings: ['Root section $rootId is not in the document'],
      );
    }
    run.page(
      section: root,
      ref: null,
      hostLevel: 0,
      path: [root.id],
      ancestors: {root.id},
      isRoot: true,
    );
    return WebworkSerializedStream(
      pages: run.pages,
      warnings: run.warnings,
      unloadedDocuments: Set.unmodifiable(run.unloaded),
      excludedSectionIds: List.unmodifiable(run.excluded),
    );
  }
}

/// One serialize run's mutable state. Separate from the visitor so a visitor
/// instance is safe to share and reuse.
class _Run {
  final WebworkSerializeVisitor visitor;
  final WebworkDocument document;
  final WebworkDocumentResolver resolver;
  final WebworkSerializeProfile profile;

  final List<WebworkSerializedPage> pages = [];
  final List<String> warnings = [];

  /// Locators reached for and not seen — the caller's cue to load and re-run.
  final Set<String> unloaded = {};

  /// Sections left out because their document is withheld.
  final List<String> excluded = [];

  _Run({
    required this.visitor,
    required this.document,
    required this.resolver,
    required this.profile,
  });

  /// Emits one page — §7 walk order: headline, then body with embeds expanded
  /// in place, then (scope permitting) child sections.
  void page({
    required WebworkSection section,
    required WebworkRef? ref,
    required int hostLevel,
    required List<String> path,
    required Set<String> ancestors,
    required bool isRoot,
  }) {
    // §8: a password section reached by traversal is excluded outright; one
    // that *is* the root renders its Title and nothing else (S9).
    if (profile.target != WebworkSerializeTarget.context &&
        WebworkPasswordCodec.reachedByTraversal(section, isRoot: isRoot)) {
      warnings.add('Password section "${section.headline}" was excluded from '
          'the output; password sections are included only when explicitly '
          'selected.');
      pages.add(WebworkSerializedPage(
        sectionId: section.id,
        ref: ref,
        path: List.unmodifiable(path),
        headingLevel: _level(hostLevel, 1),
        section: section,
        blocks: [
          WebworkMarkerBlock(
            WebworkMarkerKind.passwordExcluded,
            '[password section excluded]',
            ref: ref,
          ),
        ],
      ));
      return;
    }

    final level = _level(hostLevel, 1);
    final blocks = <WebworkSerializedBlock>[
      _heading(hostLevel, 1, section.headline),
      ..._body(
        section: section,
        hostLevel: hostLevel,
        depth: 0,
        ancestors: ancestors,
      ),
    ];

    pages.add(WebworkSerializedPage(
      sectionId: section.id,
      ref: ref,
      path: List.unmodifiable(path),
      headingLevel: level,
      blocks: blocks,
      section: section,
    ));

    // §8: children only in subtree scope; embedded children already travelled
    // with the body above.
    if (profile.scope != WebworkSerializeScope.subtree) return;
    for (final child in section.children) {
      if (child.embedded) continue;
      final resolved = _resolve(child.ref, section);
      final childPath = [...path, child.ref.sectionId];
      if (resolved == null) {
        if (_withheld(child.ref, section)) {
          excluded.add(child.ref.sectionId);
          continue;
        }
        pages.add(
            _unresolvedPage(child.ref, section, hostLevel + 1, childPath));
        continue;
      }
      if (ancestors.contains(resolved.id)) {
        pages.add(_cyclePage(child.ref, resolved, hostLevel + 1, childPath));
        continue;
      }
      page(
        section: resolved,
        ref: child.ref,
        hostLevel: hostLevel + 1,
        path: childPath,
        ancestors: {...ancestors, resolved.id},
        isRoot: false,
      );
    }
  }

  /// A section's body: the type's own projection, with every
  /// [WebworkEmbedBlock] the projection marked expanded in place, and every
  /// heading rebased onto [hostLevel].
  List<WebworkSerializedBlock> _body({
    required WebworkSection section,
    required int hostLevel,
    required int depth,
    required Set<String> ancestors,
  }) {
    final projection = visitor.projections[section.type];
    if (projection == null) {
      throw StateError(
        'No §7 projection registered for section type ${section.type.name}. '
        'The projection table must be total over WebworkSectionType — a '
        'missing entry is a section that prints as nothing.',
      );
    }
    final projected = projection(WebworkProjectionContext(
      section: section,
      document: _holder(section),
      resolver: resolver,
      today: profile.today,
      embedHosts: profile.embedHosts,
      // A type with something to report reports it on the same stream the
      // visitor's own exclusions do, so a flow has one list to surface.
      warn: warnings.add,
    ));

    // §7: a container's children are the traversal, but an *embedded* child of
    // any section is part of its page and must travel with it (§8).
    //
    // Where it travels is the D5 §1.1 placement rule, [webworkUnplacedEmbeds]
    // — the one the frame applies, so print and the page agree. A body that
    // marks the place of a reference itself (a text body's embed block, a
    // sheet's section cell, a script's marker) projects an embed block there
    // and it expands there; its slot is then the same reference a second
    // time, not a second embed. Only the slots no body places come after the
    // body, in slot order — less the ones the body drew as a placeholder (a
    // script's slot with no marker, D33 §6.3), which it has placed too.
    final drawn = {
      for (final block in projected)
        if (block is WebworkEmbedBlock)
          block.ref
        else if (block is WebworkMarkerBlock && block.ref != null)
          block.ref!,
    };
    final after = [
      for (final child in webworkUnplacedEmbeds(section))
        if (!drawn.contains(child.ref)) child.ref,
    ];

    return [
      for (final block in projected)
        ..._rebase(block, section, hostLevel, depth, ancestors),
      for (final ref in after)
        ..._expand(ref, section, hostLevel, depth, ancestors),
    ];
  }

  /// Applies §6 to one projected block: headings rebase onto [hostLevel],
  /// embeds expand, a web embed takes its target's form, everything else
  /// passes through unchanged.
  List<WebworkSerializedBlock> _rebase(
    WebworkSerializedBlock block,
    WebworkSection holder,
    int hostLevel,
    int depth,
    Set<String> ancestors,
  ) {
    switch (block) {
      case WebworkHeadingBlock(:final level, :final text):
        return [_heading(hostLevel, level, text)];
      case WebworkEmbedBlock(:final ref, :final indent):
        return _expand(ref, holder, hostLevel, depth, ancestors,
            indent: indent);
      // D29 §9.4, decided once for every consumer of the stream: an HTML
      // target keeps the sanitized embed, every other one gets its degrade
      // form in its place — so no emitter has to know the target.
      case WebworkWebEmbedBlock():
        return profile.target.rendersLiveEmbeds ? [block] : block.degraded;
      default:
        return [block];
    }
  }

  /// Expands one embedded `$ref` held by [holder] in place (§7 walk order),
  /// one §6 level below its host.
  ///
  /// [indent] is the host position's list depth. The embedded body's blocks
  /// are composed onto it here, once (D5 §6 — host indent + local indent), so
  /// an emitter draws each block at its own indent.
  List<WebworkSerializedBlock> _expand(
    WebworkRef ref,
    WebworkSection holder,
    int hostLevel,
    int depth,
    Set<String> ancestors, {
    int indent = 0,
  }) {
    final resolved = _resolve(ref, holder);
    if (resolved == null && _withheld(ref, holder)) {
      excluded.add(ref.sectionId);
      return const [];
    }
    if (resolved == null) {
      warnings.add(_missWarning(ref, holder));
      return [
        WebworkMarkerBlock(
          WebworkMarkerKind.unresolvedReference,
          _missText(ref, holder),
          ref: ref,
        ),
      ];
    }
    if (ancestors.contains(resolved.id)) {
      warnings.add('Reference cycle at ${ref.encode()}');
      return [
        WebworkMarkerBlock(
          WebworkMarkerKind.cycle,
          '[cycle: ${resolved.headline}]',
          ref: ref,
        ),
      ];
    }
    if (depth + 1 > profile.maxEmbedDepth) {
      warnings.add('Embed nesting limit (${profile.maxEmbedDepth}) reached at '
          '${ref.encode()}');
      return [
        WebworkMarkerBlock(
          WebworkMarkerKind.depthLimit,
          '[embedded section: ${resolved.headline}]',
          ref: ref,
        ),
      ];
    }
    // §8: an embedded password section is still reached by traversal.
    if (WebworkPasswordCodec.reachedByTraversal(resolved, isRoot: false)) {
      warnings.add('Password section "${resolved.headline}" was excluded from '
          'the output; password sections are included only when explicitly '
          'selected.');
      return [
        WebworkMarkerBlock(
          WebworkMarkerKind.passwordExcluded,
          '[password section excluded]',
          ref: ref,
        ),
      ];
    }

    // §6: the embed's host position is *inside the host's body*, so its
    // effective host level H is the host's own headline level — `hostLevel + 1`
    // — and the embedded headline (local level 1) lands one below that. Using
    // `hostLevel` here would render the embedded section as a sibling of its
    // host rather than as part of it.
    return [
      WebworkEmbedBlock(
        ref: ref,
        sectionId: resolved.id,
        headline: resolved.headline,
        indent: indent,
        blocks: [
          _heading(hostLevel + 1, 1, resolved.headline),
          for (final block in _body(
            section: resolved,
            hostLevel: hostLevel + 1,
            depth: depth + 1,
            ancestors: {...ancestors, resolved.id},
          ))
            webworkIndentedBy(block, indent),
        ],
      ),
    ];
  }

  WebworkSerializedPage _unresolvedPage(
    WebworkRef ref,
    WebworkSection holder,
    int hostLevel,
    List<String> path,
  ) {
    warnings.add(_missWarning(ref, holder));
    return WebworkSerializedPage(
      sectionId: ref.sectionId,
      ref: ref,
      path: List.unmodifiable(path),
      headingLevel: _level(hostLevel, 1),
      blocks: [
        WebworkMarkerBlock(
          WebworkMarkerKind.unresolvedReference,
          _missText(ref, holder),
          ref: ref,
        ),
      ],
    );
  }

  WebworkSerializedPage _cyclePage(
    WebworkRef ref,
    WebworkSection resolved,
    int hostLevel,
    List<String> path,
  ) {
    warnings.add('Reference cycle at ${ref.encode()}');
    return WebworkSerializedPage(
      sectionId: resolved.id,
      ref: ref,
      path: List.unmodifiable(path),
      headingLevel: _level(hostLevel, 1),
      blocks: [
        WebworkMarkerBlock(
          WebworkMarkerKind.cycle,
          '[cycle: ${resolved.headline}]',
          ref: ref,
        ),
      ],
    );
  }

  /// The document holding [section]: the run's own for its sections, and the
  /// referenced one once the walk has crossed into another document.
  WebworkDocument _holder(WebworkSection section) =>
      section.document ?? document;

  /// Resolves [ref] **as written in [holder]'s document**. A reference is
  /// relative to the document that holds it (format spec §4.1), so once the
  /// walk has crossed into another document its references resolve from
  /// there — `#<uuid>` against that document, `../x.webwork` against its
  /// folder — never from the document the run started in.
  WebworkSection? _resolve(WebworkRef ref, WebworkSection holder) =>
      _holder(holder).resolveRef(ref, resolver: resolver);

  /// Whether [ref], held by [holder], names a document the resolver
  /// **withholds** rather than one that is not loaded — D13 §4.2's opt-out,
  /// which a reference must honour by contributing nothing.
  ///
  /// Only a [WebworkWithholdingResolver] withholds; every other resolver
  /// answers false here, so print, copy and the editor keep their markers.
  bool _withheld(WebworkRef ref, WebworkSection holder) {
    final r = resolver;
    final written = ref.documentLocator;
    if (r is! WebworkWithholdingResolver || written == null) return false;
    final from = _holder(holder);
    if (r.crossBackendFrom(from, written) != null) return false;
    return r.withholds(r.locatorFrom(from, written));
  }

  /// Why [ref], held by [holder], did not resolve — from the one core
  /// answer ([WebworkReferenceResolution.unresolvedFrom]), so this marker and
  /// the editor's say the same thing.
  ///
  /// A **not-loaded** document is recorded on the way past, so the caller gets
  /// the locator to load and not just a sentence about it; the locator is the
  /// one the resolver keys documents by — the reference's own joined to its
  /// holder's — so a caller loads exactly what the next walk will look up. A
  /// reference into **another storage backend** (D3 §2.2) is not recorded:
  /// loading cannot resolve it, and asking would send the caller to open a
  /// document 1.0 will never follow a reference into.
  WebworkUnresolvedReference _miss(WebworkRef ref, WebworkSection holder) {
    final miss = resolver.unresolvedFrom(_holder(holder), ref) ??
        WebworkUnresolvedReference(
            ref, WebworkUnresolvedReason.missingSection);
    if (miss.reason == WebworkUnresolvedReason.notLoaded) {
      unloaded.add(miss.locator!);
    }
    return miss;
  }

  /// The marker text for a reference that did not resolve.
  String _missText(WebworkRef ref, WebworkSection holder) =>
      '[${_miss(ref, holder).label}]';

  /// The warning for the same, said the way a user can act on.
  String _missWarning(WebworkRef ref, WebworkSection holder) =>
      _miss(ref, holder).message;

  /// §6 normative arithmetic: `min(H + n, 6)`.
  static int _level(int hostLevel, int localLevel) =>
      WebworkRebasedHeading.under(hostLevel, localLevel).level;

  /// One heading, rebased by §6 — **the only place** a heading level is
  /// decided.
  ///
  /// §6 has two clauses and they are one rule: the render level is
  /// `min(H + n, 6)`, and a level that had to be clamped renders as a *level-6
  /// bold paragraph* rather than as a heading. Section headlines, embedded
  /// headlines and body headings all go through here, so a document cannot
  /// clamp one of them and deepen another.
  static WebworkSerializedBlock _heading(
    int hostLevel,
    int localLevel,
    String text,
  ) {
    final rebased = WebworkRebasedHeading.under(hostLevel, localLevel);
    return rebased.clamped
        ? WebworkParagraphBlock(text, strong: true)
        : WebworkHeadingBlock(rebased.level, text);
  }
}
