import 'package:meta/meta.dart';

import 'document.dart';
import 'ref.dart';

/// The node/content types a Webwork section can have (format spec §2.2).
///
/// The format's set is **closed at nine** and its order is the spec's. Two of
/// them — `dataset` (D25) and `script` (D33) — were decided by later
/// specifications but land here, because the format is what this layer owns:
/// the type name and its position in the enum are a format fact, while the
/// behaviour behind them belongs to the wave that owns the editor.
///
/// The tenth member, [unknown], is **not a format type**. It is how a section
/// whose stored `type:` this build does not know is held (D6 §1, D1 §2.2): an
/// *opaque* section, kept byte-for-byte and drawn as an "unsupported type"
/// placeholder. It is an enum member rather than a separate model so that every
/// table keyed on the type — codecs, projections, extractors, extraction
/// targets, appliers, views — has to answer for it at compile time, and so
/// that the document carries an opaque section through merge, clone,
/// conversion and save the way it carries every other section. Its wire name
/// is the one it was read with ([WebworkSection.typeName]); `unknown` is never
/// written, never parsed ([tryParse] does not return it) and never offered for
/// authoring ([authorable]).
enum WebworkSectionType {
  text,
  spreadsheet,
  todo,
  kanban,
  calendar,
  password,
  container,
  dataset,
  script,

  /// A type this build does not know — an opaque section (D6 §1).
  unknown;

  static WebworkSectionType parse(String name) =>
      tryParse(name) ??
      (throw FormatException('Unknown webwork section type: "$name"'));

  /// The type named by [name], or null when no section type has that name.
  ///
  /// The nullable form is what lets a reader distinguish a **reserved** KDBX
  /// entry (format spec §6.4 — document-scoped data such as preferences or the
  /// asset store) from a corrupt section, without knowing the reserved set.
  ///
  /// Never [unknown]: that member names the *absence* of a known type, so a
  /// later build's type that happened to be spelled `unknown` is still an
  /// opaque section here rather than one this build pretends to understand.
  static WebworkSectionType? tryParse(String name) {
    for (final value in authorable) {
      if (value.name == name) return value;
    }
    return null;
  }

  /// The nine format types — every member but [unknown], in the spec's order.
  ///
  /// What a type picker, a filter or an agent tool offers. An opaque section
  /// can be loaded, shown, moved and saved; it can never be made.
  static List<WebworkSectionType> get authorable =>
      [for (final value in values) if (value != unknown) value];
}

/// The in-memory body of an opaque section (D6 §1): the type name it was read
/// with and the fragment it was read from, verbatim.
///
/// Held in [WebworkSection.content] rather than in a field of its own so that
/// everything that already carries a section's state — the §7 inverses, a
/// merge, a clone, a §9 conversion — carries an opaque section's without being
/// told it exists. Never written as such: the section codec writes
/// [fragmentKey]'s value back as the fragment, byte for byte.
abstract final class WebworkOpaqueBody {
  /// The stored `type:` value this build did not know.
  static const String typeKey = 'type';

  /// The fragment text the section was read from.
  static const String fragmentKey = 'fragment';

  /// The body of an opaque section of [typeName] read from [fragment].
  static Map<String, Object?> of(String typeName, String fragment) =>
      {typeKey: typeName, fragmentKey: fragment};
}

/// A child slot of a section: a `$ref` entry, optionally marked as embedded
/// and optionally carrying a display alias (format spec §3.2).
///
/// Embedded children were extracted out of the host's own content ("extract to
/// embedded section") and render inline; non-embedded children are ordinary
/// sub-sections / transclusions.
class WebworkChild {
  final WebworkRef ref;
  final bool embedded;

  /// Wikilink-style display label for this slot (§3.2, D26).
  ///
  /// Purely presentational, and deliberately **per slot** rather than per
  /// target: the same section may be referenced under different names from
  /// different places, so this cannot live on the section it points at. It
  /// never participates in resolution or identity — [ref] alone does that.
  final String? alias;

  const WebworkChild({required this.ref, this.embedded = false, this.alias});

  WebworkChild withRef(WebworkRef newRef) =>
      WebworkChild(ref: newRef, embedded: embedded, alias: alias);

  @override
  bool operator ==(Object other) =>
      other is WebworkChild &&
      other.ref == ref &&
      other.embedded == embedded &&
      other.alias == alias;

  @override
  int get hashCode => Object.hash(ref, embedded, alias);
}

/// The aspect ratios a presentation deck can declare (§3.1 field 9, D22).
///
/// Carries an explicit [wire] name because the format's values (`16:9`) are
/// not Dart identifiers.
enum WebworkDeckAspect {
  sixteenNine('16:9'),
  fourThree('4:3');

  const WebworkDeckAspect(this.wire);

  final String wire;

  static WebworkDeckAspect parse(String value) =>
      values.firstWhere((v) => v.wire == value,
          orElse: () =>
              throw FormatException('Unknown deck aspect: "$value"'));
}

/// The slide layouts a presentation section can declare (§3.1 field 9, D22).
enum WebworkSlideLayout { title, bullets, image, quote, blank }

/// Which pages of the D5 §8 hierarchy a deck turns into slides (D22).
enum WebworkDeckFilter { all, slides }

/// Slide/deck presentation metadata — §3.1 field 9 (D22).
///
/// Modelled as a value type rather than a loose map because §3.1 closes the
/// key set at seven and §3.4 fixes their emission order: a class makes both
/// structural instead of leaving the codec to remember a list. Absent for
/// ordinary sections, and **never** present on a `password` section.
class WebworkPresentation {
  /// This section starts a slide.
  final bool? slide;
  final WebworkSlideLayout? layout;

  /// A built-in template token, a `#RRGGBB` colour, or an asset id (D22 §6).
  final String? background;

  /// Presenter notes — shown in the presenter view, never on the slide.
  final String? notes;

  /// This section is the root of a deck.
  final bool? deck;
  final WebworkDeckAspect? aspect;
  final WebworkDeckFilter? filter;

  const WebworkPresentation({
    this.slide,
    this.layout,
    this.background,
    this.notes,
    this.deck,
    this.aspect,
    this.filter,
  });

  /// True when no key is set — §3.1 omits the whole field rather than
  /// serializing an empty mapping, so the codec asks this before emitting.
  bool get isEmpty =>
      slide == null &&
      layout == null &&
      background == null &&
      notes == null &&
      deck == null &&
      aspect == null &&
      filter == null;

  /// The canonical fragment mapping, keys in §3.4 order.
  Map<String, Object?> toMap() => {
        if (slide != null) 'slide': slide,
        if (layout != null) 'layout': layout!.name,
        if (background != null) 'background': background,
        if (notes != null) 'notes': notes,
        if (deck != null) 'deck': deck,
        if (aspect != null) 'aspect': aspect!.wire,
        if (filter != null) 'filter': filter!.name,
      };

  static WebworkPresentation fromMap(Map<String, Object?> map) =>
      WebworkPresentation(
        slide: map['slide'] as bool?,
        layout: map['layout'] == null
            ? null
            : WebworkSlideLayout.values
                .firstWhere((v) => v.name == map['layout']),
        background: map['background'] as String?,
        notes: map['notes'] as String?,
        deck: map['deck'] as bool?,
        aspect: map['aspect'] == null
            ? null
            : WebworkDeckAspect.parse(map['aspect'] as String),
        filter: map['filter'] == null
            ? null
            : WebworkDeckFilter.values
                .firstWhere((v) => v.name == map['filter']),
      );

  @override
  bool operator ==(Object other) =>
      other is WebworkPresentation &&
      other.slide == slide &&
      other.layout == layout &&
      other.background == background &&
      other.notes == notes &&
      other.deck == deck &&
      other.aspect == aspect &&
      other.filter == filter;

  @override
  int get hashCode =>
      Object.hash(slide, layout, background, notes, deck, aspect, filter);
}

/// One section = one part (one bundle file / one KDBX entry).
///
/// Identity is the stable [id] UUID — never the headline or the filename.
///
/// **Every mutable part of a section is read-only from here.** The D2 §2.3
/// mutation API on [WebworkDocument] is the one write path (seam S8): it is
/// what emits the §8.2 event, bumps [modified], marks the document dirty and
/// produces the per-step inverse §7 composes. The `apply*` methods below are
/// that API's hand — `@internal` so a consumer outside `tom_webwork_core`
/// cannot reach them, and audited by `tool/package_seams.dart` so no file
/// *inside* core can either, bar the two the mutation API lives in.
///
/// The read-only-ness is structural rather than advisory: [content],
/// [categories] and [children] are handed out **deeply unmodifiable**, so a
/// second write path fails loudly at the point it is written instead of
/// silently diverging from the change stream.
class WebworkSection {
  /// Stable UUID (canonical lowercase `8-4-4-4-12` form). This *is* the KDBX
  /// entry UUID and the key a folder/zip resolves.
  final String id;

  /// The document that owns this section, or null while it is still a draft.
  ///
  /// A section belongs to exactly one document — `WebworkDocument.sections` is
  /// that ownership map — so this back-pointer names a fact the model already
  /// has rather than adding one. It is what lets a caller holding only a
  /// section reach the mutation API (the six codec `store*InSection` wrappers,
  /// `WebworkTodoIndex`'s write-through, the content editors) without every
  /// one of them being re-plumbed to carry a document it has no other use for.
  WebworkDocument? get document => _document;
  WebworkDocument? _document;

  String get headline => _headline;
  String _headline;

  WebworkSectionType get type => _type;
  WebworkSectionType _type;

  /// The type as it is written — [type]'s name, or, for an opaque section, the
  /// name it was read with (D6 §1).
  String get typeName => _type == WebworkSectionType.unknown
      ? (_content[WebworkOpaqueBody.typeKey] as String? ?? '')
      : _type.name;

  /// Whether this is an opaque section: one whose type this build does not
  /// know, kept verbatim and never edited (D6 §1).
  bool get isOpaque => _type == WebworkSectionType.unknown;

  /// An opaque section's stored fragment, verbatim; null for every other.
  String? get opaqueFragment => isOpaque
      ? _content[WebworkOpaqueBody.fragmentKey] as String?
      : null;

  /// Unmodifiable — write through `WebworkDocument.updateCategories`.
  List<String> get categories => _categories;
  List<String> _categories;

  /// Type-specific content. For [WebworkSectionType.password] sections this
  /// holds `username` / `password` / `url` keys and is mapped onto native
  /// KDBX fields (KDBX-only; stripped on YAML export).
  ///
  /// **Deeply unmodifiable** — write through `WebworkDocument.updateContent`.
  Map<String, Object?> get content => _content;
  Map<String, Object?> _content;

  /// Unmodifiable — write through the document's child-slot operations.
  List<WebworkChild> get children => _children;
  List<WebworkChild> _children;

  final DateTime created;

  DateTime get modified => _modified;
  DateTime _modified;

  /// Slide/deck metadata (§3.1 field 9, D22). Null for ordinary sections.
  ///
  /// MUST stay null on a [WebworkSectionType.password] section — protected
  /// content is never projected onto a slide.
  WebworkPresentation? get presentation => _presentation;
  WebworkPresentation? _presentation;

  /// Marks this section as a **template** (§3.1 field 10, D27): a blueprint
  /// stamped into independent copies rather than an ordinary section.
  ///
  /// Not inherited — it marks exactly the section it appears on, and the
  /// subtree beneath is the instantiation scope. MUST stay false on a
  /// [WebworkSectionType.password] section: protected content is never
  /// deep-copied by instantiation.
  bool get template => _template;
  bool _template;

  /// The section's **external anchor** (§3.1 field 11, arc S18): one string
  /// in the open `<scheme>:<rest>` namespace — `mail:`, `msg:`, `web:`,
  /// `ical:`, or a scheme no build knows yet — naming the external object the
  /// section was ingested from (D17 §4.3). Null for a section that came from
  /// nowhere.
  ///
  /// **One field for every scheme, not a field per scheme**: a later
  /// connector attaches with no format change. Validated only as a scheme, a
  /// colon and at least one character ([webworkIsSectionSource]); the scheme
  /// is never interpreted here. MUST stay null on a
  /// [WebworkSectionType.password] section — the codec withholds it there.
  String? get source => _source;
  String? _source;

  WebworkSection({
    required this.id,
    required String headline,
    required WebworkSectionType type,
    List<String>? categories,
    Map<String, Object?>? content,
    List<WebworkChild>? children,
    DateTime? created,
    DateTime? modified,
    WebworkPresentation? presentation,
    bool template = false,
    String? source,
  })  : _headline = headline,
        _type = type,
        _categories = webworkFreezeList(categories ?? const []),
        _content = webworkFreezeMap(content ?? const {}),
        _children = List.unmodifiable(children ?? const []),
        created = (created ?? DateTime.now()).toUtc(),
        _modified = (modified ?? created ?? DateTime.now()).toUtc(),
        _presentation = presentation,
        _template = template,
        _source = webworkCheckSectionSource(source);

  /// Deep copy. Nothing is actually copied: every mutable part is already
  /// deeply frozen and every mutation replaces it wholesale, so sharing the
  /// frozen structures is both safe and byte-identical.
  ///
  /// The copy is **unowned** — a clone is a draft until some document adopts
  /// it, which is what makes "one document owns a section" enforceable.
  WebworkSection clone() => WebworkSection(
        id: id,
        headline: _headline,
        type: _type,
        categories: _categories,
        content: _content,
        children: _children,
        created: created,
        modified: _modified,
        presentation: _presentation,
        template: _template,
        source: _source,
      );

  // ── the mutation API's hand (D2 §2.3) ───────────────────────────────────

  /// Claims this section for [document], or releases it when null.
  ///
  /// Throws when the section is already owned by a *different* document: two
  /// owners would mean two change streams for one section, which is the seam
  /// this whole file exists to close.
  @internal
  void applyOwner(WebworkDocument? document) {
    if (document != null && _document != null && !identical(_document, document)) {
      throw StateError(
        'Section $id is already owned by another document. Clone it before '
        'adding it to a second one.',
      );
    }
    _document = document;
  }

  @internal
  set applyHeadline(String value) => _headline = value;

  @internal
  set applyType(WebworkSectionType value) => _type = value;

  @internal
  set applyCategories(List<String> value) =>
      _categories = webworkFreezeList(value);

  @internal
  set applyContent(Map<String, Object?> value) =>
      _content = webworkFreezeMap(value);

  @internal
  set applyChildren(List<WebworkChild> value) =>
      _children = List.unmodifiable(value);

  @internal
  set applyModified(DateTime value) => _modified = value.toUtc();

  @internal
  set applyPresentation(WebworkPresentation? value) => _presentation = value;

  @internal
  set applyTemplate(bool value) => _template = value;

  @internal
  set applySource(String? value) => _source = webworkCheckSectionSource(value);
}

/// The §3.1 field-11 grammar: a scheme (a letter, then letters, digits, `+`,
/// `-` or `.`), a colon, and at least one character of anything.
///
/// Deliberately the whole check (arc S18): the namespace is open, so the part
/// after the colon belongs to whichever connector wrote it, and a scheme this
/// build has never heard of is as valid as `mail:`.
final RegExp webworkSectionSourcePattern =
    RegExp(r'^[A-Za-z][A-Za-z0-9+.\-]*:[\s\S]+$');

/// Whether [value] is a well-formed §3.1 field-11 anchor.
bool webworkIsSectionSource(String value) =>
    webworkSectionSourcePattern.hasMatch(value);

/// [value], or an [ArgumentError] when it is not a field-11 anchor. Null
/// passes: the field is optional.
String? webworkCheckSectionSource(String? value) {
  if (value == null || webworkIsSectionSource(value)) return value;
  throw ArgumentError.value(
    value,
    'source',
    'is not an external anchor: expected "<scheme>:<rest>"',
  );
}

/// Deep-freezes a section body: an unmodifiable copy at every level.
///
/// Shallow `Map.unmodifiable` would leave a nested list or map writable, and a
/// spreadsheet's cells or a document's block tree live exactly there — so a
/// shallow freeze would close the seam only for the section types that happen
/// to be flat. The walk costs one pass over a body the codec has just built
/// anyway, which is the same order, not a new one.
Map<String, Object?> webworkFreezeMap(Map<String, Object?> map) =>
    Map.unmodifiable({
      for (final entry in map.entries) entry.key: _freezeValue(entry.value),
    });

/// Deep-freezes a list of strings (categories) — no nesting to walk.
List<String> webworkFreezeList(List<String> list) => List.unmodifiable(list);

Object? _freezeValue(Object? value) {
  if (value is Map) {
    return Map<String, Object?>.unmodifiable({
      for (final entry in value.entries)
        entry.key.toString(): _freezeValue(entry.value),
    });
  }
  if (value is List) {
    return List<Object?>.unmodifiable(value.map(_freezeValue));
  }
  return value;
}
