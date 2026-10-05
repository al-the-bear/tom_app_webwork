import '../model/appointment.dart';
import '../model/board_projection.dart';
import '../model/dataset.dart';
import '../model/document.dart';
import '../model/ref_resolver.dart';
import '../model/password.dart';
import '../model/rich_text.dart';
import '../model/script.dart';
import '../model/section.dart';
import '../model/sheet.dart';
import '../model/todo_list.dart';
import '../model/web_embed.dart';
import 'serialized_block.dart';

/// Everything a content type may need to project one section's body.
///
/// A section is not always enough: a kanban body stores *conditions*, and the
/// cards it renders are recomputed from the whole document (D8 §6). Passing
/// the document to every projection rather than to the one that needs it keeps
/// the registry a single uniform table — the alternative is two kinds of
/// projection and a visitor that knows which is which, which is the switch
/// this design exists to avoid.
class WebworkProjectionContext {
  final WebworkSection section;
  final WebworkDocument document;

  /// How a cross-document `$ref` resolves — the same port the visitor uses, so
  /// a projection that has to follow a reference (a D25 relation column, say)
  /// asks the one thing that knows, rather than a map somebody assembled.
  final WebworkDocumentResolver resolver;

  /// Reference date for anything relative (board `due` windows, §5.2).
  final DateTime? today;

  /// Where a projection reports something the **caller** has to be told.
  ///
  /// The visitor already collects warnings and the §8 flows already surface
  /// them, but until `woneprpc21` only the visitor could produce one — so a
  /// *type* that had something to say could only say it by emitting content or
  /// by saying nothing, and saying nothing is what the §7 registry's totality
  /// exists to prevent. The first caller is the dataset projection, which omits
  /// computed columns it cannot evaluate; D21's missing-asset placeholder is
  /// the next.
  ///
  /// A const no-op default rather than a nullable field, for the reason
  /// `WebworkNullDiagnostics` is one: no projection should carry a null check
  /// at a report site, and forgetting to bind a sink must not change what the
  /// program does.
  final void Function(String message) warn;

  /// The iframe hosts a D29 `web_embed` may show — the D3 §1.2
  /// `publishing.embedHosts` setting, [webworkDefaultEmbedHosts] when the
  /// caller has none. The rich-text projection sanitizes every embed against
  /// it on render.
  final List<String> embedHosts;

  const WebworkProjectionContext({
    required this.section,
    required this.document,
    this.resolver = const WebworkNoExternalDocuments(),
    this.today,
    this.warn = _ignoreProjectionWarning,
    this.embedHosts = webworkDefaultEmbedHosts,
  });
}

void _ignoreProjectionWarning(String message) {}

/// A content type's own rendering of a section **body** into the D5 §7 IR.
///
/// The headline is not part of it: the visitor emits the headline, because
/// only the visitor knows the §6 host level it has to be rebased to.
///
/// Projections are **scope-free** — they emit *local* heading levels and
/// *local* indents, and the visitor composes them with the host's. A
/// projection that already knew its host level could not be reused at a
/// different one, which is precisely what an embed needs.
typedef WebworkSectionProjection = List<WebworkSerializedBlock> Function(
    WebworkProjectionContext context);

/// The per-type body projections the §7 visitor delegates to — the table that
/// makes "the visitor owns no per-type formatting" structural rather than a
/// convention. The visitor holds function references; it cannot switch on a
/// type because it never sees one.
///
/// Mirrors `webworkDefaultSectionTextExtractors` deliberately: same shape, same
/// override story, one more reason a content type has exactly one place to put
/// its rendering.
///
/// **Totality is the point.** The map covers all nine [WebworkSectionType]
/// values. A missing entry would not be a compile error — it would be a
/// section that silently prints as nothing — so the visitor treats a lookup
/// miss as a programming error rather than as an empty body.
Map<WebworkSectionType, WebworkSectionProjection> webworkDefaultSectionProjections() =>
    {
      WebworkSectionType.text: const WebworkRichTextCodec().projectBody,
      WebworkSectionType.spreadsheet: const WebworkSheetCodec().projectBody,
      WebworkSectionType.todo: const WebworkTodoCodec().projectBody,
      WebworkSectionType.kanban: webworkProjectBoardBody,
      WebworkSectionType.calendar: const WebworkCalendarCodec().projectBody,
      WebworkSectionType.password: const WebworkPasswordCodec().projectBody,
      WebworkSectionType.script: const WebworkScriptCodec().projectBody,
      WebworkSectionType.container: _projectContainer,
      WebworkSectionType.dataset: const WebworkDatasetCodec().projectBody,
      WebworkSectionType.unknown: _projectOpaque,
    };

/// D6 §1: an opaque section prints as the placeholder it renders as — a
/// marker naming the type this build does not know, never an empty body that
/// reads as "this section says nothing", and never the raw fragment.
List<WebworkSerializedBlock> _projectOpaque(WebworkProjectionContext context) {
  final type = context.section.typeName;
  context.warn('Section "${context.section.headline}" is of the type "$type", '
      'which this build does not know; it is shown as a placeholder.');
  return [
    WebworkMarkerBlock(
      WebworkMarkerKind.unsupportedContent,
      webworkUnsupportedTypeLabel(type),
    ),
  ];
}

/// The placeholder text of an opaque section of [typeName] (D6 §1) — one
/// sentence for the print, the renderer and the explorer alike.
String webworkUnsupportedTypeLabel(String typeName) =>
    '[unsupported section type "$typeName"]';

/// §7: "container → its children". A container has no body of its own; its
/// children are the visitor's traversal, not a projection.
List<WebworkSerializedBlock> _projectContainer(
        WebworkProjectionContext context) =>
    const [];
