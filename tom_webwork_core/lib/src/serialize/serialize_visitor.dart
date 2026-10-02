import '../model/document.dart';
import '../model/rebased_heading.dart';
import '../model/password.dart';
import '../model/ref.dart';
import '../model/ref_resolver.dart';
import '../model/section.dart';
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
  context,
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

  const WebworkSerializeProfile({
    this.scope = WebworkSerializeScope.subtree,
    this.target = WebworkSerializeTarget.clipboard,
    this.maxEmbedDepth = 8,
    this.today,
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

  const WebworkSerializedPage({
    required this.sectionId,
    required this.path,
    required this.headingLevel,
    required this.blocks,
    this.ref,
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

  const WebworkSerializedStream({
    required this.pages,
    this.warnings = const [],
    this.unloadedDocuments = const {},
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
    ));

    // §8: children only in subtree scope; embedded children already travelled
    // with the body above.
    if (profile.scope != WebworkSerializeScope.subtree) return;
    for (final child in section.children) {
      if (child.embedded) continue;
      final resolved = _resolve(child.ref, section);
      final childPath = [...path, child.ref.sectionId];
      if (resolved == null) {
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
      // A type with something to report reports it on the same stream the
      // visitor's own exclusions do, so a flow has one list to surface.
      warn: warnings.add,
    ));

    // §7: a container's children are the traversal, but an *embedded* child of
    // any section is part of its page and must travel with it (§8).
    //
    // A body that marks the place of an embed itself expands it there. Its
    // slot is then the same reference a second time, not a second embed.
    final placed = {
      for (final block in projected)
        if (block is WebworkEmbedBlock) block.ref,
    };
    final embedded = [
      for (final child in section.children)
        if (child.embedded && !placed.contains(child.ref)) child.ref,
    ];

    return [
      for (final block in projected)
        ..._rebase(block, section, hostLevel, depth, ancestors),
      for (final ref in embedded)
        ..._expand(ref, section, hostLevel, depth, ancestors),
    ];
  }

  /// Applies §6 to one projected block: headings rebase onto [hostLevel],
  /// embeds expand, everything else passes through unchanged.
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
      case WebworkEmbedBlock(:final ref):
        return _expand(ref, holder, hostLevel, depth, ancestors);
      default:
        return [block];
    }
  }

  /// Expands one embedded `$ref` held by [holder] in place (§7 walk order),
  /// one §6 level below its host.
  List<WebworkSerializedBlock> _expand(
    WebworkRef ref,
    WebworkSection holder,
    int hostLevel,
    int depth,
    Set<String> ancestors,
  ) {
    final resolved = _resolve(ref, holder);
    if (resolved == null) {
      // Order matters: the warning reads the resolver, the text records the
      // locator. Both ask the same question; only one of them has a side
      // effect, so it goes second.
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
        blocks: [
          _heading(hostLevel + 1, 1, resolved.headline),
          ..._body(
            section: resolved,
            hostLevel: hostLevel + 1,
            depth: depth + 1,
            ancestors: {...ancestors, resolved.id},
          ),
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

  /// Whether [ref] failed because its **document** is not loaded, as opposed to
  /// because the section is not there.
  ///
  /// Two facts a caller has to tell apart and which an empty map could not: one
  /// is fixable by loading something, the other is a broken reference that will
  /// stay broken. Recorded on the way past, so the caller gets the locator and
  /// not just a sentence about it.
  ///
  /// The locator recorded is the one the resolver keys documents by — the
  /// reference's own joined to its holder's — so a caller loads exactly what
  /// the next walk will look up.
  bool _isUnloaded(WebworkRef ref, WebworkSection holder) {
    if (ref.isInternal) return false;
    final locator =
        resolver.locatorFrom(_holder(holder), ref.documentLocator!);
    if (resolver.documentAt(locator) != null) return false;
    unloaded.add(locator);
    return true;
  }

  /// The marker text for a reference that did not resolve.
  String _missText(WebworkRef ref, WebworkSection holder) =>
      _isUnloaded(ref, holder)
          ? '[reference to an unopened document: ${ref.encode()}]'
          : '[unresolved reference: ${ref.encode()}]';

  /// The warning for the same, said the way a user can act on.
  String _missWarning(WebworkRef ref, WebworkSection holder) =>
      ref.isInternal ||
              resolver.documentFrom(_holder(holder), ref.documentLocator!) !=
                  null
      ? 'Unresolved reference ${ref.encode()}'
      : 'Reference ${ref.encode()} points into "${ref.documentLocator}", '
          'which is not loaded; its content was not included.';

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
