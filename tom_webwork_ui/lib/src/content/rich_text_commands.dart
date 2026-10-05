import 'package:flutter/foundation.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// D6 §4: the commands of the single rich-text toolbar, and the seam a
/// rich-text body registers on to receive them.
///
/// The shell icon bar's formatting group is the only formatting UI in the
/// product, and it binds to whichever multi-line rich-text body is being
/// edited. The shell may not name the package that implements one (S26), so
/// the body comes to the shell: it hands over a [WebworkRichTextCommandSink],
/// and the group sends it commands from this closed set.
///
/// The set is D6 §2.2's blocks and §2.3's inline attributes, as far as a
/// command can produce them. A body that cannot perform one refuses by
/// leaving it out of [WebworkRichTextCommandSink.supports].

/// The inline marks of D6 §2.3 that are on or off.
enum WebworkRichTextMark {
  bold(WebworkDeltaAttribute.bold, 'Bold'),
  italic(WebworkDeltaAttribute.italic, 'Italic'),
  underline(WebworkDeltaAttribute.underline, 'Underline'),
  strikethrough(WebworkDeltaAttribute.strikethrough, 'Strikethrough'),
  code(WebworkDeltaAttribute.code, 'Inline code');

  /// The member of the closed D6 §2.3 set this mark is.
  final WebworkDeltaAttribute delta;
  final String label;

  /// The D6 §2.3 attribute name.
  String get attribute => delta.wire;

  const WebworkRichTextMark(this.delta, this.label);
}

/// What a block can be turned into.
enum WebworkRichTextBlock {
  paragraph('Paragraph'),
  heading('Heading'),
  quote('Quote'),
  bulletedList('Bulleted list'),
  numberedList('Numbered list'),
  todoList('Checklist'),

  /// D6 §2.2 `code`: monospaced, literal, never executed. Its `language`
  /// attribute is chosen on the block itself, not by this command — it is a
  /// property of one block, where a command acts on a selection.
  code('Code block');

  final String label;

  const WebworkRichTextBlock(this.label);
}

sealed class WebworkRichTextCommand {
  const WebworkRichTextCommand();
}

/// Turns [mark] on where it is off and off where it is on.
class WebworkToggleMark extends WebworkRichTextCommand {
  final WebworkRichTextMark mark;

  const WebworkToggleMark(this.mark);
}

/// Makes the selection a link to [href], or removes the link when null.
class WebworkSetLink extends WebworkRichTextCommand {
  final String? href;

  const WebworkSetLink(this.href);
}

/// Colours the selected text, or removes the colour when [color] is null.
///
/// `#RRGGBB`. The value is stored as it is given (D6 §2.3 `font_color`) and
/// an export writes it into a style as it is stored, so it has to be a colour
/// both an editor and a stylesheet read the same way.
class WebworkSetTextColor extends WebworkRichTextCommand {
  final String? color;

  const WebworkSetTextColor(this.color);
}

/// Colours behind the selected text, or removes the colour when null.
class WebworkSetBackgroundColor extends WebworkRichTextCommand {
  final String? color;

  const WebworkSetBackgroundColor(this.color);
}

/// Turns the selected blocks into [block]. [level] is read for a heading.
class WebworkSetBlock extends WebworkRichTextCommand {
  final WebworkRichTextBlock block;
  final int level;

  const WebworkSetBlock(this.block, {this.level = 1})
      : assert(level >= 1 && level <= 6);
}

class WebworkIndent extends WebworkRichTextCommand {
  const WebworkIndent();
}

class WebworkOutdent extends WebworkRichTextCommand {
  const WebworkOutdent();
}

/// Puts a divider after the block the selection starts in.
class WebworkInsertDivider extends WebworkRichTextCommand {
  const WebworkInsertDivider();
}

/// Puts a `webwork_page_break` after the block the selection starts in: a
/// labelled divider on screen, a new page in the D5 §8 print rendering.
class WebworkInsertPageBreak extends WebworkRichTextCommand {
  const WebworkInsertPageBreak();
}

/// What the selection is, so a control can show itself as on.
@immutable
class WebworkRichTextState {
  /// The marks every selected run carries.
  final Set<WebworkRichTextMark> marks;

  /// What the block the selection starts in is, or null when it is a block
  /// this command set does not produce.
  final WebworkRichTextBlock? block;

  /// The heading level, when [block] is a heading.
  final int? headingLevel;

  /// Whether the selection holds text, as a link and a colour need.
  final bool hasRange;

  const WebworkRichTextState({
    this.marks = const {},
    this.block,
    this.headingLevel,
    this.hasRange = false,
  });

  static const none = WebworkRichTextState();
}

/// A rich-text body, as the formatting group sees it.
abstract interface class WebworkRichTextCommandSink implements Listenable {
  /// What the selection is now. [Listenable] tells when it has changed.
  WebworkRichTextState get state;

  /// Whether this body performs [command]. A control whose command is not
  /// supported is disabled.
  bool supports(WebworkRichTextCommand command);

  /// Performs [command] on the selection. The body writes what that changes
  /// through the D2 §2.3 mutation API, as it writes typing.
  Future<void> apply(WebworkRichTextCommand command);
}

/// Which body the formatting group commands.
///
/// One, because there is one focused editor. A body registers when it is
/// given a selection and withdraws when it goes away.
///
/// **Blur does not withdraw it.** Using the toolbar means pointing at the
/// toolbar, and a body that withdrew on losing focus would disable every
/// control at the moment one was reached for. It is the rule block selection
/// follows, for the same reason.
class WebworkRichTextFocus extends ChangeNotifier {
  WebworkRichTextCommandSink? _sink;
  String? _locator;
  String? _sectionId;

  /// The registered body, or null.
  WebworkRichTextCommandSink? get sink => _sink;

  /// The registered body when it is the body of [sectionId] in [locator] —
  /// the active tab's — and null otherwise, so a body left registered by a
  /// tab that is no longer in front commands nothing.
  WebworkRichTextCommandSink? sinkFor(String locator, String sectionId) =>
      _locator == locator && _sectionId == sectionId ? _sink : null;

  void register(
    WebworkRichTextCommandSink sink, {
    required String locator,
    required String sectionId,
  }) {
    if (identical(_sink, sink)) return;
    _sink?.removeListener(notifyListeners);
    _sink = sink..addListener(notifyListeners);
    _locator = locator;
    _sectionId = sectionId;
    notifyListeners();
  }

  /// Withdraws [sink]. One that is not the registered body is ignored: a body
  /// going away after another has taken its place must not take that one
  /// with it.
  void withdraw(WebworkRichTextCommandSink sink) {
    if (!identical(_sink, sink)) return;
    sink.removeListener(notifyListeners);
    _sink = null;
    _locator = null;
    _sectionId = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _sink?.removeListener(notifyListeners);
    _sink = null;
    super.dispose();
  }
}
