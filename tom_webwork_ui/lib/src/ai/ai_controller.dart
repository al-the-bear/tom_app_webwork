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
/// **Notices arrive as plain strings.** `WebworkAiNotice` lives in
/// `tom_webwork_ai`, which the shell may not name, and its `perTransport` map
/// is diagnostic detail that belongs where the transports are. The composition
/// root therefore maps the selector's stream down to the message it wants
/// shown. The stream is already deduplicated to one notice per episode by the
/// selector, so the shell shows what arrives rather than deciding when an
/// episode started — which is what keeps "once per episode, not once per
/// rebuild" a property of the design instead of a rule the widget layer has to
/// remember.
///
/// **Not every notice is a failure.** A transport that was reached can still
/// have something to say — a workspace pin matching two VS Code windows is the
/// wave-1 case — and it arrives here while the gate is OPEN. That is why the
/// snack bar carries no error styling: it is one neutral sentence either way,
/// and a benign fact dressed as an error would be read as "AI is off".
class WebworkAiController extends ChangeNotifier {
  WebworkAiController({
    WebworkAiProvider? provider,
    Stream<String>? notices,
    this.diagnostics = const WebworkNullDiagnostics(),
    bool enabled = true,
  })  : _provider = provider ?? const UnavailableWebworkAiProvider(),
        _enabled = enabled {
    if (notices != null) {
      _noticeSubscription = notices.listen(_onNotice);
    }
  }

  /// Where a §8 unavailability episode is recorded (D3 §7.1).
  ///
  /// The notice itself is consumed on display, so without this an episode that
  /// happened while nobody was watching the screen leaves no trace at all.
  final WebworkDiagnostics diagnostics;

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

  void _onNotice(String message) {
    // The message is carried as a field rather than decomposed, and that is the
    // one place this path differs from the D11 findings, which carry structured
    // payloads from their producer. The structured facts here live in
    // `WebworkAiNotice.perTransport`, in a package the shell may not
    // name (S26), and are already flattened to a sentence by the composition
    // root before they arrive. §7.1's redaction rule still holds by
    // construction rather than by care: the sentence is about transport
    // reachability, and no wave-1 transport carries a credential the shell
    // could interpolate — the hosted one never sees a key and the standalone
    // child inherits it from the environment. Restoring the structure would
    // mean widening the port the root maps *through*, which is D13's call and
    // not this controller's.
    diagnostics.log(WebworkDiagnosticEvent(
      operation: 'ai.unavailable',
      level: WebworkDiagnosticLevel.warn,
      fields: {'reason': message},
    ));
    _pendingNotice = message;
    notifyListeners();
  }

  @override
  void dispose() {
    _noticeSubscription?.cancel();
    super.dispose();
  }
}
