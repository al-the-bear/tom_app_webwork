/// D5 §7 seams S21 and S22: the published IR handed to a backend this build
/// does not have, and the programmatic report of which backends it does.
///
/// **S21.** The §8 page stream is a published intermediate: a backend nobody
/// anticipated — D23's office writers, D29's static-site generator — consumes
/// it without being able to start a walk (S10: nothing outside this directory
/// names the visitor). [webworkRenderBackendStream] is the entrance such a
/// backend is handed, beside `webworkRenderPrint` and the slide-list's
/// `webworkSlideList`; it returns the stream for its target and nothing
/// rendered from it, because the rendering is the backend's.
///
/// **S22.** A caller decides link-vs-warning from a report, not by probing.
/// [WebworkExportBackendAvailability] is that report — target → available, and
/// the reason when not. The §8 print flow reads it for its two destinations;
/// a D23/D29 backend reports into the same shape for its targets.
library;

import '../model/document.dart';
import '../model/password_exclusion.dart';
import '../model/ref_resolver.dart';
import '../model/section.dart';
import '../model/web_embed.dart';
import 'print_job.dart';
import 'serialize_visitor.dart';

/// The targets whose **IR** this build publishes and whose backend a later
/// wave supplies (S21).
///
/// A separate enum rather than [WebworkSerializeTarget], whose other members
/// already have their entrances (`webworkRenderPrint`, `webworkRenderClipboard`,
/// `webworkRenderContext`, `webworkSlideList`): a second way to reach the
/// print profile is the second profile S10 exists to prevent.
enum WebworkBackendTarget {
  /// DOCX/XLSX/ODT/ODS (D23).
  office,

  /// Static-site generation (D29).
  htmlSite;

  /// The visitor profile target this backend's stream is walked under.
  WebworkSerializeTarget get serializeTarget => switch (this) {
        WebworkBackendTarget.office => WebworkSerializeTarget.office,
        WebworkBackendTarget.htmlSite => WebworkSerializeTarget.htmlSite,
      };
}

/// The §7 stream of [rootId] for [target] — the published IR (S21).
///
/// The same visitor, projections and S9 password exclusion as every other
/// entrance; only the profile's target differs. [today] anchors anything
/// relative in a projection (a board's `due` window). [embedHosts] is the D3
/// §1.2 `publishing.embedHosts` a `web_embed` is sanitized against on render.
WebworkSerializedStream webworkRenderBackendStream({
  required WebworkDocument document,
  required String rootId,
  required WebworkBackendTarget target,
  WebworkSerializeScope scope = WebworkSerializeScope.subtree,
  WebworkDocumentResolver resolver = const WebworkNoExternalDocuments(),
  DateTime? today,
  List<String> embedHosts = webworkDefaultEmbedHosts,
}) =>
    WebworkSerializeVisitor().serialize(
      document,
      rootId,
      profile: WebworkSerializeProfile(
        scope: scope,
        target: target.serializeTarget,
        today: today,
        embedHosts: embedHosts,
      ),
      resolver: resolver,
    );

/// Why [section] may not be the root of a publish, or null when it may
/// (D29 §11).
///
/// A password section is never published. The visitor already keeps one out
/// of every stream it reaches by traversal, but a publish *rooted* at one
/// would be an explicit selection — the one case in which the §8 print shows a
/// password's Title — and a site is public. So the wave-4 publish flow asks
/// this before it starts, and refuses at author time rather than emitting a
/// site whose only page is a marker.
String? webworkPublishRootRefusal(WebworkSection section) =>
    webworkWithholdsPasswordContent(section)
        ? 'A password section cannot be published: a published site is '
            'public, and password sections never leave the document.'
        : null;

/// One target's line of a [WebworkExportBackendAvailability] report.
class WebworkExportAvailability {
  final bool available;

  /// Why the target is unavailable — for the warning a caller shows in place
  /// of a link (D29 D-D29-6). Null when [available].
  final String? reason;

  const WebworkExportAvailability.available()
      : available = true,
        reason = null;

  const WebworkExportAvailability.unavailable(String this.reason)
      : available = false;

  @override
  String toString() =>
      available ? 'available' : 'unavailable ($reason)';
}

/// Which export backends this build and host can reach, per target (S22).
///
/// Total over the target enum: every member has a line, so "not in the report"
/// is never a third answer a caller has to interpret.
class WebworkExportBackendAvailability<T extends Enum> {
  final Map<T, WebworkExportAvailability> _targets;

  /// [targets] must name every member of [values].
  WebworkExportBackendAvailability(
    List<T> values,
    Map<T, WebworkExportAvailability> targets,
  ) : _targets = Map.unmodifiable({
          for (final target in values)
            target: targets[target] ??
                (throw ArgumentError.value(
                    targets, 'targets', 'has no line for ${target.name}')),
        });

  /// The §8 destinations, from what the host can do: a printer path, a way to
  /// write a file.
  static WebworkExportBackendAvailability<WebworkPrintTarget> forPrint({
    required bool canPrint,
    required bool canWriteFiles,
  }) =>
      WebworkExportBackendAvailability(WebworkPrintTarget.values, {
        WebworkPrintTarget.printer: canPrint
            ? const WebworkExportAvailability.available()
            : const WebworkExportAvailability.unavailable(
                'this host has no print path'),
        WebworkPrintTarget.htmlFile: canWriteFiles
            ? const WebworkExportAvailability.available()
            : const WebworkExportAvailability.unavailable(
                'this host cannot write files'),
      });

  /// The later-wave backends: their IR is published, their writers are not
  /// in this build.
  static WebworkExportBackendAvailability<WebworkBackendTarget> forBackends() =>
      WebworkExportBackendAvailability(WebworkBackendTarget.values, {
        WebworkBackendTarget.office: const WebworkExportAvailability.unavailable(
            'office export (D23) is not in this build'),
        WebworkBackendTarget.htmlSite:
            const WebworkExportAvailability.unavailable(
                'static-site publishing (D29) is not in this build'),
      });

  /// Every target and its line, in enum order.
  Map<T, WebworkExportAvailability> get targets => _targets;

  /// [target]'s line.
  WebworkExportAvailability of(T target) => _targets[target]!;

  bool isAvailable(T target) => of(target).available;

  /// The available targets, in enum order.
  Set<T> get available => {
        for (final entry in _targets.entries)
          if (entry.value.available) entry.key,
      };

  bool get anyAvailable => _targets.values.any((line) => line.available);
}
