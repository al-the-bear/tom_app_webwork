/// D29 §9: the `web_embed` content block — external HTML or a provider iframe
/// inside a rich-text body — and the sanitizer that is its XSS boundary.
///
/// **A wave-1 reservation.** The block is a member of the closed set
/// (`WebworkBlockType.webEmbed`) that a wave-1 writer never makes: there is
/// no authoring surface, and `TextView.insertBlock` refuses it. What wave 1
/// builds is everything a stored block needs to be read safely — the
/// attribute model and its validation, the sanitizer, the per-target
/// projection — so the wave-4 authoring and publishing flows add a surface
/// and no rule.
///
/// **Why a hand-written sanitizer and not an HTML parser.** The sanitizer
/// does not trust its own parse: it *rebuilds* the fragment from the tokens it
/// kept, emitting only allowlisted tag names it spells itself, only
/// allowlisted attributes, every attribute value double-quoted and escaped,
/// and every text character escaped. A browser parsing the output therefore
/// sees exactly the structure this file wrote, whatever the input's parse
/// would have been — a parse differential can cost content (a misread tag is
/// dropped), never inject it. A URL is checked in its **decoded** form and
/// written back from that same decoded form, so an entity-encoded scheme is
/// checked as the browser will read it. That property is what lets this be
/// pure Dart with no dependency (`package:html` would add a parser whose
/// differential we would still have to reason about).
library;

/// The D29 §9.3 iframe host allowlist — the default of the D3 §1.2
/// `publishing.embedHosts` setting.
///
/// Exact host names: `youtube.com` does not admit `evil.youtube.com`, and a
/// subdomain is listed or refused. An iframe whose `src` host is not on the
/// effective list is dropped from an `html` fragment and makes an `iframe`
/// block invalid.
const List<String> webworkDefaultEmbedHosts = [
  'youtube.com',
  'www.youtube.com',
  'player.vimeo.com',
  'www.google.com',
  'codesandbox.io',
  'gist.github.com',
];

/// The D29 §9.3 HTML tag allowlist. Any other tag is dropped.
const Set<String> webworkEmbedAllowedTags = {
  'p', 'br', 'strong', 'em', 'u', 's', 'a', 'ul', 'ol', 'li', //
  'blockquote', 'code', 'pre', 'h1', 'h2', 'h3', 'h4', 'figure',
  'figcaption', 'img', 'iframe',
};

/// The note every non-HTML target puts where the embed was (D29 §9.4).
const String webworkWebEmbedOfflineNote = '[interactive embed — view online]';

/// The `sandbox` an emitted iframe always carries. Provider players need
/// scripts and their own origin; they never get top navigation, forms or
/// downloads. Fixed, not taken from the input: an author cannot loosen it.
const String webworkEmbedIframeSandbox =
    'allow-scripts allow-same-origin allow-popups allow-presentation';

/// `mode` of a `web_embed` block (D29 §9.2).
enum WebworkWebEmbedMode {
  /// A sanitized HTML fragment in `html`.
  html,

  /// A provider page in `src`, shown in an iframe.
  iframe;

  /// The name in a stored block's `mode`.
  String get wire => name;

  static WebworkWebEmbedMode? tryParse(Object? wire) {
    for (final mode in values) {
      if (mode.wire == wire) return mode;
    }
    return null;
  }
}

/// Attribute keys of a `web_embed` block.
const String webworkWebEmbedModeKey = 'mode';
const String webworkWebEmbedHtmlKey = 'html';
const String webworkWebEmbedSrcKey = 'src';
const String webworkWebEmbedCaptionKey = 'caption';

/// What is wrong with a `web_embed` block's attributes, or null when they
/// satisfy D29 §9.2.
///
/// * `mode` is `html` or `iframe`;
/// * exactly the matching one of `html` / `src` is present, as a non-empty
///   string — the other is absent;
/// * an `iframe` block's `src` is an absolute `https` URL whose host is on
///   [embedHosts] (§9.3: a disallowed host is rejected, not stripped);
/// * `caption`, when present, is a string.
///
/// The answer decides only how the block is **shown**: a block with a
/// problem is kept exactly as it was stored (like any content this build
/// cannot use, D6 §2.2) and renders as a marker. Nothing removes it — the
/// host list is a device setting, so a block refused here may be valid on a
/// machine that lists its host.
String? webworkWebEmbedBlockProblem(
  Map<Object?, Object?> attributes, {
  Iterable<String> embedHosts = webworkDefaultEmbedHosts,
}) {
  final mode = WebworkWebEmbedMode.tryParse(attributes[webworkWebEmbedModeKey]);
  if (mode == null) {
    final raw = attributes[webworkWebEmbedModeKey];
    return raw == null
        ? 'it has no mode'
        : 'its mode "$raw" is neither html nor iframe';
  }
  final html = attributes[webworkWebEmbedHtmlKey];
  final src = attributes[webworkWebEmbedSrcKey];
  final caption = attributes[webworkWebEmbedCaptionKey];
  if (caption != null && caption is! String) {
    return 'its caption is not text';
  }
  switch (mode) {
    case WebworkWebEmbedMode.html:
      if (src != null) return 'an html embed carries a src';
      if (html is! String || html.isEmpty) {
        return 'an html embed carries no html';
      }
    case WebworkWebEmbedMode.iframe:
      if (html != null) return 'an iframe embed carries html';
      if (src is! String || src.isEmpty) {
        return 'an iframe embed carries no src';
      }
      final problem = webworkEmbedIframeSrcProblem(src, embedHosts: embedHosts);
      if (problem != null) return problem;
  }
  return null;
}

/// The placeholder text of a `web_embed` block with [problem]. The stored
/// values are deliberately not echoed: an invalid block's `html` is
/// unsanitized by definition.
String webworkInvalidWebEmbedLabel(String problem) =>
    '[web embed not shown: $problem — the block is kept as stored]';

/// Why [src] may not be an iframe source, or null when it may: an absolute
/// `https` URL, no user info, no explicit port, and a host on [embedHosts].
String? webworkEmbedIframeSrcProblem(
  String src, {
  Iterable<String> embedHosts = webworkDefaultEmbedHosts,
}) {
  final cleaned = _cleanUrl(src);
  if (cleaned == null) return 'its src is not a well-formed URL';
  final uri = Uri.tryParse(cleaned);
  if (uri == null || !uri.hasScheme || uri.scheme.toLowerCase() != 'https') {
    return 'its src is not an https address';
  }
  if (uri.userInfo.isNotEmpty || uri.hasPort) {
    return 'its src names user info or a port';
  }
  final host = uri.host.toLowerCase();
  if (host.isEmpty) return 'its src names no host';
  final allowed = {for (final h in embedHosts) h.toLowerCase()};
  if (!allowed.contains(host)) {
    return 'its host "$host" is not on publishing.embedHosts';
  }
  return null;
}

// ---------------------------------------------------------------------------
// The sanitization report.
// ---------------------------------------------------------------------------

/// What one sanitizer drop was.
enum WebworkSanitizationDropKind {
  /// A tag not on the allowlist; its content was kept.
  element,

  /// A tag whose content is never shown (`script`, `style`, `svg`, …) — the
  /// tag and everything inside it went.
  elementWithContent,

  /// An attribute not allowed on its tag.
  attribute,

  /// An `on*` event-handler attribute.
  eventHandler,

  /// A `href` / `src` whose scheme is not allowed (`javascript:`, `data:`, …)
  /// or that is not a well-formed URL.
  url,

  /// An iframe whose host is not on `publishing.embedHosts`.
  iframeHost,
}

/// One thing the sanitizer removed.
class WebworkSanitizationDrop {
  final WebworkSanitizationDropKind kind;

  /// The tag the drop happened on, lower-cased.
  final String tag;

  /// The attribute, for an attribute or URL drop.
  final String? attribute;

  /// The offending value or reason, truncated to 80 characters. Data, never
  /// markup: a surface showing it escapes it like any other text.
  final String? detail;

  const WebworkSanitizationDrop(
    this.kind,
    this.tag, {
    this.attribute,
    this.detail,
  });

  /// One sentence for the author (D29 §9.3: "every drop is recorded in a
  /// sanitization report shown to the author").
  String get message => switch (kind) {
    WebworkSanitizationDropKind.element => 'removed the <$tag> tag',
    WebworkSanitizationDropKind.elementWithContent =>
      'removed <$tag> and everything inside it',
    WebworkSanitizationDropKind.attribute =>
      'removed the $attribute attribute of <$tag>',
    WebworkSanitizationDropKind.eventHandler =>
      'removed the event handler $attribute of <$tag>',
    WebworkSanitizationDropKind.url =>
      'removed the $attribute of <$tag>: ${detail ?? 'not allowed'}',
    WebworkSanitizationDropKind.iframeHost =>
      'removed an <iframe>: ${detail ?? 'host not allowed'}',
  };

  @override
  String toString() => message;

  @override
  bool operator ==(Object other) =>
      other is WebworkSanitizationDrop &&
      other.kind == kind &&
      other.tag == tag &&
      other.attribute == attribute &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(kind, tag, attribute, detail);
}

/// Everything one sanitizer pass removed, in input order. Empty is clean.
class WebworkSanitizationReport {
  final List<WebworkSanitizationDrop> drops;

  const WebworkSanitizationReport([this.drops = const []]);

  static const clean = WebworkSanitizationReport();

  bool get isClean => drops.isEmpty;

  List<String> get messages => [for (final drop in drops) drop.message];

  Set<WebworkSanitizationDropKind> get kinds => {
    for (final drop in drops) drop.kind,
  };

  @override
  String toString() => isClean ? 'clean' : 'sanitized: ${messages.join('; ')}';
}

/// One sanitizer pass's result.
class WebworkSanitizedHtml {
  /// The rebuilt fragment — only allowlisted tags and attributes, every value
  /// escaped.
  final String html;

  /// What the fragment says, without markup: block boundaries become line
  /// breaks, runs of white space one space. The D29 §9.4 degrade form of an
  /// `html` embed, and its words for search.
  final String text;

  final WebworkSanitizationReport report;

  const WebworkSanitizedHtml(this.html, this.text, this.report);
}

// ---------------------------------------------------------------------------
// The sanitizer.
// ---------------------------------------------------------------------------

/// Sanitizes [input] against the D29 §9.3 allowlists.
///
/// Runs on **store** (the write path rewrites an `html` block's fragment to
/// this output) **and on render** (the projection sanitizes again), so a
/// document edited outside the app cannot put script into a print or a site.
/// The pass is idempotent: sanitizing its own output changes nothing and
/// reports nothing.
WebworkSanitizedHtml webworkSanitizeEmbedHtml(
  String input, {
  Iterable<String> embedHosts = webworkDefaultEmbedHosts,
}) => _Sanitizer(input, {for (final h in embedHosts) h.toLowerCase()}).run();

/// Elements whose content is raw text to an HTML parser — skipped to their
/// end tag without being read as markup, and never shown.
const Set<String> _rawTextElements = {
  'script', 'style', 'textarea', 'title', 'xmp', 'noscript', 'noembed', //
  'noframes', 'iframe',
};

/// Elements dropped together with their whole subtree. `svg` and `math` are
/// foreign content (their children parse by other rules, `svg/onload` lives
/// there); the rest are plugins, templates and frames that have no business
/// in a fragment.
const Set<String> _subtreeElements = {
  'svg', 'math', 'object', 'applet', 'template', 'frameset', 'frame', //
  'select', 'head',
};

const Set<String> _voidElements = {'br', 'img'};

/// Tags that start a new line in the text form.
const Set<String> _blockElements = {
  'p', 'br', 'li', 'ul', 'ol', 'blockquote', 'pre', 'h1', 'h2', 'h3', 'h4', //
  'figure', 'figcaption',
};

class _Sanitizer {
  final String input;
  final Set<String> hosts;
  final StringBuffer out = StringBuffer();
  final StringBuffer text = StringBuffer();
  final List<WebworkSanitizationDrop> drops = [];
  final List<String> open = [];

  /// Depth of a [_subtreeElements] element being dropped, by name; while
  /// non-empty nothing is emitted.
  String? suppressing;
  int suppressDepth = 0;

  int i = 0;

  _Sanitizer(this.input, this.hosts);

  WebworkSanitizedHtml run() {
    while (i < input.length) {
      final lt = input.indexOf('<', i);
      if (lt < 0) {
        _text(input.substring(i));
        break;
      }
      if (lt > i) _text(input.substring(i, lt));
      i = lt;
      _markup();
    }
    for (final tag in open.reversed) {
      out.write('</$tag>');
    }
    open.clear();
    return WebworkSanitizedHtml(
      out.toString(),
      _collapse(text.toString()),
      WebworkSanitizationReport(List.unmodifiable(drops)),
    );
  }

  bool get _suppressed => suppressing != null;

  void _text(String raw) {
    if (_suppressed || raw.isEmpty) return;
    final decoded = _decodeEntities(raw);
    out.write(_escape(decoded));
    text.write(decoded);
  }

  /// At a `<`.
  void _markup() {
    final next = i + 1 < input.length ? input[i + 1] : '';
    if (input.startsWith('<!--', i)) {
      final end = input.indexOf('-->', i + 2);
      i = end < 0 ? input.length : end + 3;
      return;
    }
    if (next == '!' || next == '?') {
      final end = input.indexOf('>', i);
      i = end < 0 ? input.length : end + 1;
      return;
    }
    if (next == '/') {
      final after = i + 2 < input.length ? input[i + 2] : '';
      if (!_isAsciiLetter(after)) {
        // `</>` is nothing; `</ x>` and `</1>` are bogus comments.
        final end = input.indexOf('>', i);
        i = end < 0 ? input.length : end + 1;
        return;
      }
      final nameEnd = _nameEnd(i + 2);
      final name = input.substring(i + 2, nameEnd).toLowerCase();
      final end = input.indexOf('>', nameEnd);
      i = end < 0 ? input.length : end + 1;
      _endTag(name);
      return;
    }
    if (!_isAsciiLetter(next)) {
      // A `<` that opens nothing is a character.
      _text('<');
      i += 1;
      return;
    }
    final nameEnd = _nameEnd(i + 1);
    final name = input.substring(i + 1, nameEnd).toLowerCase();
    final attributes = _attributes(nameEnd);
    if (attributes == null) {
      // An unterminated tag swallows the rest of the input, as it does in a
      // browser: nothing after it is shown.
      if (!_suppressed) {
        drops.add(
          WebworkSanitizationDrop(
            WebworkSanitizationDropKind.elementWithContent,
            name,
            detail: 'unterminated tag',
          ),
        );
      }
      i = input.length;
      return;
    }
    _startTag(name, attributes);
  }

  int _nameEnd(int from) {
    var j = from;
    while (j < input.length) {
      final c = input[j];
      if (c == '>' || c == '/' || _isSpace(c)) break;
      j++;
    }
    return j;
  }

  /// The attributes of a start tag whose name ends at [from], first value
  /// winning for a repeated name (as in HTML); leaves [i] after the `>`.
  /// Null when the tag never ends.
  Map<String, String>? _attributes(int from) {
    final attributes = <String, String>{};
    var j = from;
    while (true) {
      while (j < input.length && (_isSpace(input[j]) || input[j] == '/')) {
        j++;
      }
      if (j >= input.length) return null;
      if (input[j] == '>') {
        i = j + 1;
        return attributes;
      }
      final nameStart = j;
      j++; // A name may begin with `=`.
      while (j < input.length) {
        final c = input[j];
        if (c == '>' || c == '/' || c == '=' || _isSpace(c)) break;
        j++;
      }
      final name = input.substring(nameStart, j).toLowerCase();
      while (j < input.length && _isSpace(input[j])) {
        j++;
      }
      var value = '';
      if (j < input.length && input[j] == '=') {
        j++;
        while (j < input.length && _isSpace(input[j])) {
          j++;
        }
        if (j >= input.length) return null;
        final quote = input[j];
        if (quote == '"' || quote == "'") {
          final close = input.indexOf(quote, j + 1);
          if (close < 0) return null;
          value = input.substring(j + 1, close);
          j = close + 1;
        } else {
          final start = j;
          while (j < input.length && !_isSpace(input[j]) && input[j] != '>') {
            j++;
          }
          value = input.substring(start, j);
        }
      }
      attributes.putIfAbsent(name, () => _decodeEntities(value));
    }
  }

  void _startTag(String name, Map<String, String> attributes) {
    if (_suppressed) {
      if (name == suppressing) suppressDepth++;
      if (_rawTextElements.contains(name)) _skipRawText(name);
      return;
    }
    if (_subtreeElements.contains(name)) {
      drops.add(
        WebworkSanitizationDrop(
          WebworkSanitizationDropKind.elementWithContent,
          name,
        ),
      );
      suppressing = name;
      suppressDepth = 1;
      return;
    }
    if (name == 'plaintext') {
      drops.add(
        WebworkSanitizationDrop(
          WebworkSanitizationDropKind.elementWithContent,
          name,
        ),
      );
      i = input.length;
      return;
    }
    if (name == 'iframe') {
      _iframe(attributes);
      _skipRawText(name);
      return;
    }
    if (_rawTextElements.contains(name)) {
      drops.add(
        WebworkSanitizationDrop(
          WebworkSanitizationDropKind.elementWithContent,
          name,
        ),
      );
      _skipRawText(name);
      return;
    }
    if (!webworkEmbedAllowedTags.contains(name)) {
      drops.add(
        WebworkSanitizationDrop(WebworkSanitizationDropKind.element, name),
      );
      return;
    }
    final kept = _keptAttributes(name, attributes);
    if (name == 'img' && !kept.containsKey(_HtmlAttribute.src.name)) return;
    if (_blockElements.contains(name)) text.write('\n');
    out.write('<$name');
    _writeAttributes(kept);
    if (name == 'a' && kept.containsKey(_HtmlAttribute.href.name)) {
      out.write(' rel="noopener noreferrer"');
    }
    out.write('>');
    if (!_voidElements.contains(name)) open.add(name);
  }

  void _endTag(String name) {
    if (_suppressed) {
      if (name == suppressing && --suppressDepth == 0) suppressing = null;
      return;
    }
    final at = open.lastIndexOf(name);
    if (at < 0) return; // Nothing of ours to close; its start was dropped.
    while (open.length > at) {
      final tag = open.removeLast();
      out.write('</$tag>');
    }
    if (_blockElements.contains(name)) text.write('\n');
  }

  /// Moves [i] past the end tag of raw-text element [name] — its content is
  /// never markup, and never shown.
  void _skipRawText(String name) {
    final lower = input.toLowerCase();
    var from = i;
    while (true) {
      final at = lower.indexOf('</$name', from);
      if (at < 0) {
        i = input.length;
        return;
      }
      final after = at + 2 + name.length;
      if (after >= input.length ||
          input[after] == '>' ||
          input[after] == '/' ||
          _isSpace(input[after])) {
        final end = input.indexOf('>', after);
        i = end < 0 ? input.length : end + 1;
        return;
      }
      from = after;
    }
  }

  void _iframe(Map<String, String> attributes) {
    final src = attributes[_HtmlAttribute.src.name];
    final problem = src == null
        ? 'it has no src'
        : webworkEmbedIframeSrcProblem(src, embedHosts: hosts);
    if (problem != null) {
      drops.add(
        WebworkSanitizationDrop(
          WebworkSanitizationDropKind.iframeHost,
          'iframe',
          detail: _truncate(problem),
        ),
      );
      return;
    }
    final kept = _keptAttributes('iframe', attributes);
    out.write('<iframe');
    _writeAttributes(kept);
    out.write(' sandbox="$webworkEmbedIframeSandbox"');
    out.write('></iframe>');
  }

  /// The attributes of [tag] that survive, each checked; every other one is
  /// reported.
  Map<String, String> _keptAttributes(String tag, Map<String, String> raw) {
    final kept = <String, String>{};
    for (final entry in raw.entries) {
      final name = entry.key;
      final value = entry.value;
      // Written by the sanitizer itself, with a fixed value, whatever the
      // input said — so its own output re-sanitizes without a report.
      if (_ownedAttributes[tag]?.contains(name) ?? false) continue;
      final known = _HtmlAttribute.tryParse(name);
      final rule = known == null ? null : _attributeRules[tag]?[known];
      if (rule == null) {
        drops.add(
          WebworkSanitizationDrop(
            name.startsWith('on')
                ? WebworkSanitizationDropKind.eventHandler
                : WebworkSanitizationDropKind.attribute,
            tag,
            attribute: name,
          ),
        );
        continue;
      }
      final checked = rule(value);
      if (checked.value == null) {
        drops.add(
          WebworkSanitizationDrop(
            checked.urlRefused
                ? WebworkSanitizationDropKind.url
                : WebworkSanitizationDropKind.attribute,
            tag,
            attribute: name,
            detail: checked.reason == null ? null : _truncate(checked.reason!),
          ),
        );
        continue;
      }
      kept[name] = checked.value!;
    }
    return kept;
  }

  void _writeAttributes(Map<String, String> attributes) {
    for (final entry in attributes.entries) {
      out.write(
        entry.value.isEmpty && entry.key == _HtmlAttribute.allowfullscreen.name
            ? ' allowfullscreen'
            : ' ${entry.key}="${_escape(entry.value)}"',
      );
    }
  }
}

/// One attribute check: the value to write, or null with why.
typedef _Checked = ({String? value, bool urlRefused, String? reason});

_Checked _keep(String value) => (value: value, urlRefused: false, reason: null);

_Checked _plain(String value) => _keep(value);

_Checked _dimension(String value) =>
    RegExp(r'^\d{1,4}%?$').hasMatch(value.trim())
    ? _keep(value.trim())
    : (value: null, urlRefused: false, reason: 'not a size');

_Checked _boolean(String value) => _keep('');

_Checked _href(String value) =>
    _url(value, const {'http', 'https', 'mailto'}, relative: true);

_Checked _imgSrc(String value) =>
    _url(value, const {'http', 'https'}, relative: false);

_Checked _iframeSrc(String value) => _keep(_cleanUrl(value) ?? value);

_Checked _url(String value, Set<String> schemes, {required bool relative}) {
  final cleaned = _cleanUrl(value);
  if (cleaned == null) {
    return (value: null, urlRefused: true, reason: 'not a well-formed URL');
  }
  final scheme = _schemeOf(cleaned);
  if (scheme == null) {
    if (!relative) {
      return (value: null, urlRefused: true, reason: 'not an absolute URL');
    }
    return _keep(cleaned);
  }
  if (!schemes.contains(scheme)) {
    return (
      value: null,
      urlRefused: true,
      reason: 'the scheme "$scheme:" is not allowed',
    );
  }
  return _keep(cleaned);
}

/// Attributes the sanitizer always writes itself: `rel` on a link,
/// `sandbox` on an iframe. An input value for either is replaced, never kept.
const Map<String, Set<String>> _ownedAttributes = {
  'a': {'rel'},
  'iframe': {'sandbox'},
};

/// The HTML attributes the sanitizer can keep, named by an enum rather than
/// by string literals: `href` is also a D6 §2.3 inline attribute, and the S20
/// seam reads a quoted `'href'` as a delta attribute written by hand. These
/// are HTML attribute names, a different set that happens to share a word.
enum _HtmlAttribute {
  href,
  title,
  src,
  alt,
  width,
  height,
  allowfullscreen;

  static _HtmlAttribute? tryParse(String name) {
    for (final attribute in values) {
      if (attribute.name == name) return attribute;
    }
    return null;
  }
}

/// The allowed attributes per tag, each with its check. A tag with no entry
/// keeps no attribute at all — notably `style`, `class`, `srcdoc` and every
/// `on*` handler are on no list.
final Map<String, Map<_HtmlAttribute, _Checked Function(String)>>
_attributeRules = {
  'a': {_HtmlAttribute.href: _href, _HtmlAttribute.title: _plain},
  'img': {
    _HtmlAttribute.src: _imgSrc,
    _HtmlAttribute.alt: _plain,
    _HtmlAttribute.title: _plain,
    _HtmlAttribute.width: _dimension,
    _HtmlAttribute.height: _dimension,
  },
  'iframe': {
    // Checked against the host list before the element is kept at all.
    _HtmlAttribute.src: _iframeSrc,
    _HtmlAttribute.title: _plain,
    _HtmlAttribute.width: _dimension,
    _HtmlAttribute.height: _dimension,
    _HtmlAttribute.allowfullscreen: _boolean,
  },
};

/// [raw] as a browser's URL parser sees it: leading and trailing C0 controls
/// and spaces gone, tabs and line breaks removed wherever they are. Null for a
/// value still holding a control character or a backslash (which an http
/// parser reads as `/`, the classic host-confusion trick).
String? _cleanUrl(String raw) {
  var value = raw.replaceAll(RegExp(r'[\t\n\r]'), '');
  value = value.replaceAll(RegExp(r'^[\x00-\x20]+|[\x00-\x20]+$'), '');
  if (RegExp(r'[\x00-\x1f\x7f\\]').hasMatch(value)) return null;
  return value;
}

/// The lower-cased scheme of [url], or null for a relative URL. A colon before
/// the first `/`, `?` or `#` with no valid scheme in front of it is treated as
/// a scheme too — "relative" must mean relative.
String? _schemeOf(String url) {
  final match = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.\-]*):').firstMatch(url);
  if (match != null) return match.group(1)!.toLowerCase();
  final stop = url.indexOf(RegExp(r'[/?#]'));
  final head = stop < 0 ? url : url.substring(0, stop);
  return head.contains(':') ? head.substring(0, head.indexOf(':')) : null;
}

bool _isAsciiLetter(String c) =>
    c.isNotEmpty &&
    ((c.codeUnitAt(0) >= 0x41 && c.codeUnitAt(0) <= 0x5a) ||
        (c.codeUnitAt(0) >= 0x61 && c.codeUnitAt(0) <= 0x7a));

bool _isSpace(String c) =>
    c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f';

String _truncate(String value) =>
    value.length <= 80 ? value : '${value.substring(0, 79)}…';

String _escape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

String _collapse(String text) => text
    .split('\n')
    .map((line) => line.replaceAll(RegExp(r'\s+'), ' ').trim())
    .where((line) => line.isNotEmpty)
    .join('\n');

/// Character references in [value] decoded: every numeric one, and the named
/// ones below. An unknown name stays as written — and is then escaped on
/// output, so it shows as typed rather than being guessed at.
String _decodeEntities(String value) {
  if (!value.contains('&')) return value;
  return value.replaceAllMapped(
    RegExp(r'&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);?'),
    (match) {
      final body = match.group(1)!;
      if (body.startsWith('#')) {
        final hex = body.length > 1 && (body[1] == 'x' || body[1] == 'X');
        final code = int.tryParse(
          hex ? body.substring(2) : body.substring(1),
          radix: hex ? 16 : 10,
        );
        if (code == null ||
            code == 0 ||
            code > 0x10ffff ||
            (code >= 0xd800 && code <= 0xdfff)) {
          return '�';
        }
        return String.fromCharCode(code);
      }
      final named = _namedEntities[body];
      if (named == null) return match.group(0)!;
      return named;
    },
  );
}

const Map<String, String> _namedEntities = {
  'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", //
  'nbsp': ' ', 'colon': ':', 'Tab': '\t', 'NewLine': '\n',
  'sol': '/', 'bsol': '\\', 'lpar': '(', 'rpar': ')', 'semi': ';',
  'comma': ',', 'period': '.', 'excl': '!', 'quest': '?', 'num': '#',
  'percnt': '%', 'equals': '=', 'plus': '+', 'lowbar': '_', 'grave': '`',
  'copy': '©', 'reg': '®', 'trade': '™', 'hellip': '…', 'mdash': '—',
  'ndash': '–', 'lsquo': '‘', 'rsquo': '’', 'ldquo': '“', 'rdquo': '”',
  'laquo': '«', 'raquo': '»', 'middot': '·', 'bull': '•', 'deg': '°',
  'times': '×', 'divide': '÷', 'euro': '€', 'pound': '£', 'yen': '¥',
  'cent': '¢', 'sect': '§', 'para': '¶', 'shy': '­',
};

/// [attributes] of a `web_embed` block as the write path stores them (D29
/// §9.3, "sanitized on store"): a valid `html` block's fragment replaced by
/// the sanitizer's output; everything else — an `iframe` block, an invalid
/// block — exactly as it was. Returns null when nothing changed.
({Map<String, Object?> attributes, WebworkSanitizationReport report})?
webworkSanitizeWebEmbedForStore(
  Map<Object?, Object?> attributes, {
  Iterable<String> embedHosts = webworkDefaultEmbedHosts,
}) {
  if (webworkWebEmbedBlockProblem(attributes, embedHosts: embedHosts) != null) {
    return null;
  }
  if (WebworkWebEmbedMode.tryParse(attributes[webworkWebEmbedModeKey]) !=
      WebworkWebEmbedMode.html) {
    return null;
  }
  final html = attributes[webworkWebEmbedHtmlKey] as String;
  final sanitized = webworkSanitizeEmbedHtml(html, embedHosts: embedHosts);
  if (sanitized.html == html) return null;
  return (
    attributes: <String, Object?>{
      for (final entry in attributes.entries) '${entry.key}': entry.value,
      webworkWebEmbedHtmlKey: sanitized.html,
    },
    report: sanitized.report,
  );
}
