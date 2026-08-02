import 'ref.dart';

/// The node/content types a Webwork section can have (format spec §2.2).
///
/// The set is **closed at nine** and its order is the spec's. Two of them —
/// `dataset` (D25) and `script` (D33) — were decided by later specifications
/// but land here, because the format is what this layer owns: the type name
/// and its position in the enum are a format fact, while the behaviour behind
/// them belongs to the wave that owns the editor.
enum WebworkSectionType {
  text,
  spreadsheet,
  todo,
  kanban,
  calendar,
  password,
  container,
  dataset,
  script;

  static WebworkSectionType parse(String name) =>
      tryParse(name) ??
      (throw FormatException('Unknown webwork section type: "$name"'));

  /// The type named by [name], or null when no section type has that name.
  ///
  /// The nullable form is what lets a reader distinguish a **reserved** KDBX
  /// entry (format spec §6.4 — document-scoped data such as preferences or the
  /// asset store) from a corrupt section, without knowing the reserved set.
  static WebworkSectionType? tryParse(String name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return null;
  }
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
class WebworkSection {
  /// Stable UUID (canonical lowercase `8-4-4-4-12` form). This *is* the KDBX
  /// entry UUID and the key a folder/zip resolves.
  final String id;

  String headline;
  WebworkSectionType type;
  List<String> categories;

  /// Type-specific content. For [WebworkSectionType.password] sections this
  /// holds `username` / `password` / `url` keys and is mapped onto native
  /// KDBX fields (KDBX-only; stripped on YAML export).
  Map<String, Object?> content;

  List<WebworkChild> children;

  DateTime created;
  DateTime modified;

  /// Slide/deck metadata (§3.1 field 9, D22). Null for ordinary sections.
  ///
  /// MUST stay null on a [WebworkSectionType.password] section — protected
  /// content is never projected onto a slide.
  WebworkPresentation? presentation;

  /// Marks this section as a **template** (§3.1 field 10, D27): a blueprint
  /// stamped into independent copies rather than an ordinary section.
  ///
  /// Not inherited — it marks exactly the section it appears on, and the
  /// subtree beneath is the instantiation scope. MUST stay false on a
  /// [WebworkSectionType.password] section: protected content is never
  /// deep-copied by instantiation.
  bool template;

  WebworkSection({
    required this.id,
    required this.headline,
    required this.type,
    List<String>? categories,
    Map<String, Object?>? content,
    List<WebworkChild>? children,
    DateTime? created,
    DateTime? modified,
    this.presentation,
    this.template = false,
  })  : categories = categories ?? [],
        content = content ?? {},
        children = children ?? [],
        created = (created ?? DateTime.now()).toUtc(),
        modified = (modified ?? created ?? DateTime.now()).toUtc();

  /// Deep copy (content map / children list copied; strings immutable).
  WebworkSection clone() => WebworkSection(
        id: id,
        headline: headline,
        type: type,
        categories: List.of(categories),
        content: _deepCopyMap(content),
        children: List.of(children),
        created: created,
        modified: modified,
        // Immutable value type — sharing the instance is safe and keeps the
        // clone byte-identical.
        presentation: presentation,
        template: template,
      );

  static Map<String, Object?> _deepCopyMap(Map<String, Object?> map) =>
      map.map((k, v) => MapEntry(k, _deepCopyValue(v)));

  static Object? _deepCopyValue(Object? v) {
    if (v is Map<String, Object?>) return _deepCopyMap(v);
    if (v is Map) {
      return v.map((k, val) => MapEntry(k.toString(), _deepCopyValue(val)));
    }
    if (v is List) return v.map(_deepCopyValue).toList();
    return v;
  }
}
