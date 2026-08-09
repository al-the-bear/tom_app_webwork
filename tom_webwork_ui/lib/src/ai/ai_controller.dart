import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The shell's half of D13: the one object every AI affordance reads its gate
/// from, and the one place a model answer is asked for.
///
/// It holds a [WebworkAiProvider] — the **core** port, not a concrete provider
/// — so the shell consumes AI without naming `tom_webwork_ai`, exactly as it
/// consumes content views, annotation stores and storage backends. The
/// composition root supplies the implementation (S26).
///
/// Non-null but *unavailable* by default, for the reason `WebworkSyncController`
/// is non-null but empty: "no AI is wired" is a state the surface can describe
/// truthfully, whereas a nullable controller would only push a null check into
/// every call site on the way to the same answer.
///
/// **Notices arrive as plain strings.** `WebworkAiUnavailableNotice` lives in
/// `tom_webwork_ai`, which the shell may not name, and its `perTransport` map
/// is diagnostic detail that belongs where the transports are. The composition
/// root therefore maps the selector's stream down to the message it wants
/// shown. The stream is already deduplicated to one notice per unavailability
/// episode by the selector, so the shell shows what arrives rather than
/// deciding when an episode started — which is what keeps "once per episode,
/// not once per rebuild" a property of the design instead of a rule the widget
/// layer has to remember.
class WebworkAiController extends ChangeNotifier {
  WebworkAiController({
    WebworkAiProvider? provider,
    Stream<String>? notices,
    this.onEdit,
    bool enabled = true,
  })  : _provider = provider ?? const UnavailableWebworkAiProvider(),
        _enabled = enabled {
    if (notices != null) {
      _noticeSubscription = notices.listen(_onNotice);
    }
  }

  /// Receives the inverse of every accepted AI edit (D13 §7).
  ///
  /// The same sink the six in-place editors already emit to. AI does not get a
  /// private undo path: a local half-stack would be the second write path seam
  /// S8 forbids, which is precisely why the other six deliberately have none.
  final WebworkSectionEditSink? onEdit;

  WebworkAiProvider _provider;
  bool _enabled;
  String? _pendingNotice;
  StreamSubscription<String>? _noticeSubscription;

  WebworkAiProvider get provider => _provider;

  set provider(WebworkAiProvider value) {
    if (identical(_provider, value)) return;
    _provider = value;
    notifyListeners();
  }

  /// The D3 §9 `ai.enabled` effective state.
  bool get enabled => _enabled;

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    notifyListeners();
  }

  /// The §8 gate, and the only one.
  ///
  /// Free to read — a plain conjunction over fields, no probing and no
  /// allocation — because the editor asks it on every rebuild. A gate that
  /// cost a round trip would make the discipline unaffordable and therefore
  /// unobserved.
  bool get isAvailable =>
      _enabled && _provider.isAvailable && _provider.capabilities.canComplete;

  /// Whether the §6 semantic affordance may exist at all.
  ///
  /// False for every wave-1 provider (D-WONEPRP8-5). The §6 amendment makes the
  /// no-embed branch *the* wave-1 branch rather than a fallback, so the correct
  /// behaviour is an absent affordance, not a present one that degrades.
  bool get canEmbed => isAvailable && _provider.capabilities.canEmbed;

  /// Reports that the provider's availability changed underneath the
  /// controller.
  ///
  /// [isAvailable] reads the provider live rather than caching a verdict — the
  /// gate has to be free, and a cache would be a second copy of the answer.
  /// The cost is that nothing notifies when the *provider* changes its mind, so
  /// the composition root says so after it probes. A polling widget would be
  /// the alternative, and it would ask a question that is almost always "no
  /// change".
  void refresh() => notifyListeners();

  /// The message to show once, or null when there is nothing outstanding.
  String? get pendingNotice => _pendingNotice;

  /// Marks the outstanding notice as shown.
  void clearNotice() {
    if (_pendingNotice == null) return;
    _pendingNotice = null;
    notifyListeners();
  }

  /// Runs one request and joins its streamed answer.
  ///
  /// Joined rather than surfaced as a stream because every wave-1 §5 point
  /// previews a *whole* answer before the user accepts it (§7): a token-by-token
  /// preview would be motion without a decision to make.
  Future<String> run(WebworkAiRequest request) async {
    final buffer = StringBuffer();
    await for (final chunk in _provider.complete(request)) {
      buffer.write(chunk);
    }
    return buffer.toString();
  }

  /// Records the inverse of an accepted edit.
  void record(WebworkSectionEdit edit) => onEdit?.call(edit);

  void _onNotice(String message) {
    _pendingNotice = message;
    notifyListeners();
  }

  @override
  void dispose() {
    _noticeSubscription?.cancel();
    super.dispose();
  }
}
