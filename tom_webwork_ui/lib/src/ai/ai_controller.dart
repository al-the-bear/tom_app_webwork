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
/// `tom_webwork_ai`, which the shell may not name, and it carries nothing but
/// its sentence — every transport's reason is already in it. The composition
/// root therefore maps the selector's stream down to that message. The stream is already deduplicated to one notice per episode by the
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
/// The D13 §8 install action, as the shell sees it (spec_ai_integration §2.3).
///
/// A packaged desktop build does not ship Anthropic's Claude Agent SDK — it is
/// proprietary, and the payload it would ship in is GPL — so the standalone
/// transport's server is installed by the user, from the app. The installer
/// lives in `tom_webwork_ai`, which the shell may not name (S26), so the
/// composition root hands it down as three plain members, the way it hands down
/// [WebworkAiController.retryAvailability].
class WebworkAiServerInstall {
  /// Whether the gate is shut because the server is not installed — the one
  /// condition under which Install is offered. Must be free to read: the
  /// indicator asks on every rebuild.
  final bool Function() isNeeded;

  /// The page that explains what Install downloads, under whose terms, and
  /// why Webwork does not ship it.
  final String explanationUrl;

  /// Runs the install, reporting progress line by line. Resolves to null on
  /// success, or to the sentence explaining the failure. Never throws.
  final Future<String?> Function(void Function(String line) onProgress) run;

  const WebworkAiServerInstall({
    required this.isNeeded,
    required this.explanationUrl,
    required this.run,
  });
}

class WebworkAiController extends ChangeNotifier {
  WebworkAiController({
    WebworkAiProvider? provider,
    Stream<String>? notices,
    this.diagnostics = const WebworkNullDiagnostics(),
    this.discoverWorkspaces,
    this.discoverNode,
    this.persistSettings,
    this.persistAgentToolSettings,
    this.retryAvailability,
    this.serverInstall,
    WebworkAiSettings settings = WebworkAiSettings.defaults,
    WebworkAgentToolSettings agentToolSettings =
        WebworkAgentToolSettings.defaults,
  }) : _provider = provider ?? const WebworkUnavailableAiProvider(),
       _settings = settings,
       _agentToolSettings = agentToolSettings {
    if (notices != null) {
      _noticeSubscription = notices.listen(_onNotice);
    }
  }

  /// Asks which VS Code CLI servers are answering right now, or null when this
  /// build has no hosted transport to ask about.
  ///
  /// A callback, for the reason the provider itself is one: the scan lives in
  /// `tom_vscode_scripting_api` by way of `tom_webwork_ai`, and the shell may
  /// name neither (S26). Null is a real answer — the browser build starts no
  /// local process, so there is nothing to discover and the settings section
  /// is absent rather than empty.
  final Future<List<WebworkAiWorkspaceCandidate>> Function()?
  discoverWorkspaces;

  /// Runs the Node search the standalone transport runs — honouring
  /// `ai.nodePath` as [settings] states it — and answers what it found, or
  /// null when this build has no standalone transport (D13 §9, woneqrb4).
  ///
  /// A callback for the S26 reason [discoverWorkspaces] is one: the search
  /// over this machine lives behind `tom_webwork_io.dart`, and which Node the
  /// app runs on is the composition root's decision. A function of the
  /// settings rather than of the stored ones, so the panel's Discover shows
  /// what the path the user just typed would do.
  final Future<WebworkNodeResolution> Function(WebworkAiSettings settings)?
  discoverNode;

  /// Writes the D3 §1.2 `ai` group, answering whether it landed.
  ///
  /// A callback rather than a settings store, for the reason
  /// `WebworkSyncController.persistSettings` is one: D3 §1.1 makes the
  /// settings location a deployment decision. `false` is the case that matters
  /// — §1.3 permits no plaintext copy, so before any P8 key exists there is
  /// nowhere to put them, and the edit is live but will not survive a restart.
  final Future<bool> Function(WebworkAiSettings settings)? persistSettings;

  /// Writes the D35 §10 `agentTools` group, answering whether it landed — the
  /// same deployment-decision callback as [persistSettings].
  final Future<bool> Function(WebworkAgentToolSettings settings)?
  persistAgentToolSettings;

  /// Asks the transports again whether one can serve, answering whether one
  /// can now (D13 §8's explicit retry).
  ///
  /// A callback for the S26 reason [discoverWorkspaces] is one: the selector
  /// that performs it lives in `tom_webwork_ai`, which the shell may not name.
  /// Null is a real answer — a build with nothing to retry — and the status
  /// indicator then states the reason without offering an action it cannot
  /// perform.
  final Future<bool> Function()? retryAvailability;

  /// The D13 §8 install action, or null for a build with nothing to install
  /// (the browser root; a build wired to an editor only).
  final WebworkAiServerInstall? serverInstall;

  bool _retrying = false;
  bool _disposed = false;
  bool _installing = false;
  final List<String> _installLog = [];
  String? _installFailure;
  bool _installSucceeded = false;

  /// Whether the user can install the AI server now: AI is switched on, the
  /// gate is shut because the server is not installed, and no install is
  /// running. A field read plus one callback that is itself a field read.
  bool get needsServerInstall =>
      !_installing &&
      switchFor(null).isOn &&
      !isAvailable &&
      (serverInstall?.isNeeded() ?? false);

  /// Whether an [installServer] is running.
  bool get isInstalling => _installing;

  /// The install's output so far (the last 200 lines), for the notice that
  /// shows it moving.
  List<String> get installLog => List.unmodifiable(_installLog);

  /// Why the last install failed, or null.
  String? get installFailure => _installFailure;

  /// Whether the last install finished successfully.
  bool get installSucceeded => _installSucceeded;

  /// Installs the AI server, **because the user asked** — it downloads
  /// third-party software under third-party terms, so nothing calls this on
  /// its own initiative. Answers whether it succeeded; the outcome is also
  /// logged (D3 §7.1), so an install that failed while nobody watched the
  /// dialog leaves a trace.
  Future<bool> installServer() async {
    final install = serverInstall;
    if (install == null || _installing) return false;
    _installing = true;
    _installFailure = null;
    _installSucceeded = false;
    _installLog.clear();
    notifyListeners();
    String? failure;
    try {
      failure = await install.run((line) {
        _installLog.add(line);
        if (_installLog.length > 200) _installLog.removeAt(0);
        if (!_disposed) notifyListeners();
      });
    } on Object catch (e) {
      failure = 'The install failed unexpectedly: ${e.runtimeType}.';
    } finally {
      _installing = false;
    }
    _installFailure = failure;
    _installSucceeded = failure == null;
    diagnostics.log(
      WebworkDiagnosticEvent(
        operation: failure == null ? 'ai.install.succeeded' : 'ai.install.failed',
        level: failure == null
            ? WebworkDiagnosticLevel.info
            : WebworkDiagnosticLevel.warn,
        fields: {'reason': ?failure},
      ),
    );
    if (!_disposed) notifyListeners();
    return failure == null;
  }

  /// Whether a [retry] is in flight.
  bool get isRetrying => _retrying;

  /// What the D4 §3 status line shows about AI, or null when it shows nothing
  /// (woneprpd106).
  ///
  /// Null in three cases, each for a reason. AI is available — nothing to say.
  /// The user switched it off — their decision, which the settings section
  /// already states; an indicator repeating it on every screen would nag about
  /// a choice. The build configured no provider — a build decision (D13 §8:
  /// "not configured" accuses nothing), which is the browser root; a
  /// permanent indicator there would be a defect report about a design.
  /// Otherwise it is the retained [unavailableReason], which is the whole
  /// point: the reason is on screen rather than behind a hover.
  String? get statusReason {
    if (!switchFor(null).isOn) return null;
    final reason = unavailableReason;
    if (reason == null || reason == webworkAiNotConfiguredReason) return null;
    return reason;
  }

  /// Retries the transports once, if this build can (D13 §8).
  ///
  /// Refused while one is in flight rather than queued: a second probe
  /// answers the same question a second later and costs a port scan. The
  /// listeners hear about the start and the end, so the indicator can show
  /// that it is trying.
  Future<void> retry() async {
    final again = retryAvailability;
    if (again == null || _retrying) return;
    _retrying = true;
    notifyListeners();
    try {
      await again();
    } finally {
      _retrying = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Where a §8 unavailability episode is recorded (D3 §7.1).
  ///
  /// The notice itself is consumed on display, so without this an episode that
  /// happened while nobody was watching the screen leaves no trace at all.
  final WebworkDiagnostics diagnostics;

  WebworkAiProvider _provider;
  String? _pendingNotice;
  StreamSubscription<String>? _noticeSubscription;
  WebworkAiSettings _settings;
  List<WebworkAiWorkspaceCandidate>? _candidates;
  bool _discovering = false;
  WebworkNodeResolution? _nodeDiscovery;
  bool _discoveringNode = false;
  bool? _settingsPersisted;

  WebworkAiProvider get provider => _provider;

  set provider(WebworkAiProvider value) {
    if (identical(_provider, value)) return;
    _provider = value;
    notifyListeners();
  }

  /// The §8 gate, and the only one.
  ///
  /// Free to read — a plain conjunction over fields, no probing and no
  /// allocation — because the editor asks it on every rebuild. A gate that
  /// cost a round trip would make the discipline unaffordable and therefore
  /// unobserved.
  /// The D13 §9 master switch is read through [switchFor] rather than from a
  /// field of its own, so there is **one** place that decides whether AI is
  /// switched off. It used to be a free-standing bool with a setter that no
  /// composition root ever called: the gate ANDed a constant `true`, and the
  /// switch a user is promised did not exist. A second copy of the answer here
  /// would pass every test that asked about a document and quietly disagree
  /// about the app.
  bool get isAvailable =>
      switchFor(null).isOn &&
      _provider.isAvailable &&
      _provider.capabilities.canComplete;

  /// The D13 §4.2 switch for one document — the AND of the global setting, the
  /// folder rule covering [locator]'s folder, and the document's own opt-out.
  ///
  /// Separate from [isAvailable] because the two answer different questions and
  /// a caller usually needs both: reachability is a property of the machine,
  /// the switch is a decision. Keeping them apart is also what lets the surface
  /// say *which* one is standing in the way.
  ///
  /// A null document is the app-wide question rather than a document that opted
  /// out — a caller with no document in hand gets the global answer.
  ///
  /// [locator] is where the document is open from: a document does not know
  /// its own location, and the folder layer is keyed by location. The folder
  /// is derived by the one rule that already says which folder a document sits
  /// in (D11 §4.1, `WebworkAnnotationScope.forDocument`), so "this folder" means
  /// the same thing to a collaboration store and to an AI rule.
  WebworkAiSwitch switchFor(WebworkDocument? document, {String? locator}) =>
      webworkAiSwitchFor(
        settings: _settings,
        folder: locator == null
            ? null
            : WebworkAnnotationScope.forDocument(locator).folder,
        preferences: document?.preferences,
      );

  /// The §8 gate **for a document**: reachable, and not switched off by any
  /// layer.
  bool isAvailableFor(WebworkDocument? document, {String? locator}) =>
      isAvailable && switchFor(document, locator: locator).isOn;

  /// Whether the §6 semantic affordance may exist at all: the provider can
  /// embed **and** the user has `ai.semanticSearch` on (D13 §9).
  ///
  /// False for every wave-1 provider (D-WONEPRP8-5). The §6 amendment makes the
  /// no-embed branch *the* wave-1 branch rather than a fallback, so the correct
  /// behaviour is an absent affordance, not a present one that degrades — and
  /// the setting, which defaults off, cannot change that on its own.
  bool get canEmbed =>
      isAvailable &&
      _provider.capabilities.canEmbed &&
      _settings.semanticSearch;

  /// D13 §4.2's **context resolver** over [base]: every document whose
  /// effective AI state is off is withheld.
  ///
  /// Every §5 point and the agent run build their context through this, so a
  /// `$ref` from an allowed document into an opted-out one contributes
  /// nothing to the prompt — not its text, not its headline — and is listed
  /// as excluded in the context metadata instead. The verdict is asked per
  /// lookup, through the same [switchFor] the gate uses, so "AI is off for
  /// this document" means one thing whether the document is the focus or the
  /// target of a reference.
  WebworkWithholdingResolver contextResolver(WebworkDocumentResolver base) =>
      WebworkWithholdingResolver(
        base,
        admits: (document, locator) =>
            switchFor(document, locator: locator).isOn,
      );

  /// The D35 §10 effective state for the agent surface on one document: the
  /// D13 §4.2 AND with `agentTools.enabled` conjoined (never an exception to
  /// it).
  @visibleForTesting
  WebworkAiSwitch agentSwitchFor(WebworkDocument? document, {String? locator}) =>
      webworkAiSwitchFor(
        settings: _settings,
        folder: locator == null
            ? null
            : WebworkAnnotationScope.forDocument(locator).folder,
        preferences: document?.preferences,
        agentTools: _agentToolSettings,
      );

  /// Whether the agent action exists at all (D35 §7.3, §10): the provider can
  /// use tools and `agentTools.enabled` is on. Absent rather than disabled
  /// otherwise — never a control that fails when pressed. Whether the §8 gate
  /// is open is a separate question, asked by the menu the action sits in.
  bool get canUseAgentTools =>
      _provider.capabilities.canUseTools && _agentToolSettings.enabled;

  /// [contextResolver] for the agent surface: the same D13 §4.2 withholding
  /// rule, asked through [agentSwitchFor]. An agent run's tools and its prompt
  /// read documents through this one resolver, so a document a tool may not
  /// list is one the prompt does not quote.
  WebworkWithholdingResolver agentContextResolver(
    WebworkDocumentResolver base,
  ) => WebworkWithholdingResolver(
    base,
    admits: (document, locator) =>
        agentSwitchFor(document, locator: locator).isOn,
  );

  /// The D3 §1.2 `ai` group as it currently stands.
  WebworkAiSettings get settings => _settings;

  /// Whether the last [applySettings] reached the settings container.
  ///
  /// Null until an edit has been attempted: "not yet asked" is not the same
  /// answer as "asked and refused", and only the second is worth warning about.
  bool? get settingsPersisted => _settingsPersisted;

  /// The D35 §10 `agentTools` group: the master switch, the default scope, a
  /// tool-driven script run's budgets and the audit retention.
  WebworkAgentToolSettings get agentToolSettings => _agentToolSettings;
  WebworkAgentToolSettings _agentToolSettings;

  /// Whether the last [applyAgentToolSettings] reached the container; null
  /// until one was attempted.
  bool? get agentToolSettingsPersisted => _agentToolSettingsPersisted;
  bool? _agentToolSettingsPersisted;

  /// Adopts the `agentTools` group read at startup, without writing it back.
  void adoptAgentToolSettings(WebworkAgentToolSettings settings) {
    if (_agentToolSettings == settings) return;
    _agentToolSettings = settings;
    notifyListeners();
  }

  /// Adopts a new `agentTools` group, live, and persists it.
  void applyAgentToolSettings(WebworkAgentToolSettings settings) {
    _agentToolSettings = settings;
    notifyListeners();
    final persist = persistAgentToolSettings;
    if (persist == null) {
      _agentToolSettingsPersisted = false;
      return;
    }
    unawaited(persist(settings).then((ok) {
      _agentToolSettingsPersisted = ok;
      notifyListeners();
    }));
  }

  /// A D35 §5.1 invocation **without** script execution, under the current
  /// budgets and default scope — the ordinary entry into the agent tools. One
  /// with script execution is minted only by [showWebworkScriptExecutionGrant].
  ///
  /// [scope] replaces the default scope whole — D31 §2.1's
  /// `{allowedIds, allowedTypes, allowWrite}` — for an action that knows
  /// better than the setting (a run over one selected section).
  WebworkAgentInvocation mintInvocation({WebworkScope? scope}) =>
      WebworkAgentInvocation.mint(
        settings: _agentToolSettings,
        scope: scope,
      );

  /// Adopts settings read at startup, without writing them back.
  ///
  /// Separate from [applySettings] for the reason the sync controller keeps
  /// them separate: hydrating through the persisting path would author a
  /// settings revision on every launch, so a user who never opened the panel
  /// would still be writing to the container.
  void adoptSettings(WebworkAiSettings settings) {
    if (_settings == settings) return;
    _settings = settings;
    notifyListeners();
  }

  /// Adopts a new `ai` group, live, and persists it.
  ///
  /// Applied before it is written: the setting takes effect whether or not
  /// there is anywhere to keep it, and [settingsPersisted] is how the panel
  /// says which of those happened.
  void applySettings(WebworkAiSettings settings) {
    _settings = settings;
    notifyListeners();
    final persist = persistSettings;
    if (persist == null) {
      _settingsPersisted = false;
      return;
    }
    unawaited(persist(settings).then((ok) {
      _settingsPersisted = ok;
      notifyListeners();
    }));
  }

  /// The servers found by the last scan, or null when none has been run.
  ///
  /// Null and empty are different and both are shown differently: null is "we
  /// have not looked", empty is "we looked and VS Code is not running". A
  /// picker that rendered them alike would tell a user their editor is closed
  /// before it had asked.
  List<WebworkAiWorkspaceCandidate>? get candidates => _candidates;

  /// Whether a scan is in flight.
  bool get isDiscovering => _discovering;

  /// Runs a discovery scan and keeps the result.
  ///
  /// Never throws: discovery is a question, and a machine with no editor
  /// running is the ordinary answer rather than a failure. A scan that fails
  /// reports as an empty result, which is what the user would see anyway.
  Future<void> refreshWorkspaces() async {
    final discover = discoverWorkspaces;
    if (discover == null || _discovering) return;
    _discovering = true;
    notifyListeners();
    try {
      _candidates = await discover();
    } on Object {
      _candidates = const [];
    } finally {
      _discovering = false;
      notifyListeners();
    }
  }

  /// What the last Node search found, or null when none has been run.
  WebworkNodeResolution? get nodeDiscovery => _nodeDiscovery;

  /// Whether a Node search is in flight.
  bool get isDiscoveringNode => _discoveringNode;

  /// Runs the Node search over the current settings and keeps the result.
  ///
  /// Never throws: a machine with no Node is the ordinary answer, and the
  /// resolution says so in its own words. A search that fails outright is
  /// kept as nothing found, which is what the user would be told anyway.
  Future<void> refreshNode() async {
    final discover = discoverNode;
    if (discover == null || _discoveringNode) return;
    _discoveringNode = true;
    notifyListeners();
    try {
      _nodeDiscovery = await discover(_settings);
    } on Object {
      _nodeDiscovery = WebworkNodeResolution(
        executable: null,
        version: null,
        looked: const [],
        setting: _settings.nodePath,
        pathEntries: const [],
      );
    } finally {
      _discoveringNode = false;
      notifyListeners();
    }
  }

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

  /// Why AI is unavailable, for the surface that renders the disabled control.
  ///
  /// Distinct from [pendingNotice] in lifetime rather than content: the notice
  /// is shown once and consumed, this answers for as long as the condition
  /// lasts. A user who dismissed the snack bar, or who was elsewhere when it
  /// appeared, still has a greyed-out button to explain.
  String? get unavailableReason => unavailableReasonFor(null);

  /// [unavailableReason], for a document.
  ///
  /// The switch is reported **before** the transport, and deliberately: both
  /// can be off at once, and of the two it is the one the user chose and can
  /// undo. Telling someone who switched AI off that no backend could be reached
  /// sends them to look at their editor.
  String? unavailableReasonFor(WebworkDocument? document, {String? locator}) {
    final state = switchFor(document, locator: locator);
    if (!state.isOn) return state.reason;
    if (isAvailable) return null;
    return _provider.unavailableReason;
  }

  /// The message to show once, or null when there is nothing outstanding.
  String? get pendingNotice => _pendingNotice;

  /// Marks the outstanding notice as shown.
  void clearNotice() {
    if (_pendingNotice == null) return;
    _pendingNotice = null;
    notifyListeners();
  }

  /// Starts one request and streams its answer (D13 §2.1).
  ///
  /// [onText] is told the text received so far after every chunk, so a §5
  /// surface can show the completion as it arrives; nothing is written until
  /// the user accepts the whole of it (§7). [WebworkAiCompletion.cancel] —
  /// which a surface calls when it is closed — cancels the subscription, and
  /// cancelling the subscription is how a transport aborts the remote
  /// completion.
  ///
  /// A failure is logged here, once: the §5 surface that asked shows only
  /// [describeFailure]'s sentence, so the transport id and kind that make a
  /// failure diagnosable have to go to the D3 §7 sink or they go nowhere. A
  /// cancellation is not a failure and is not logged as one.
  WebworkAiCompletion start(
    WebworkAiRequest request, {
    void Function(String textSoFar)? onText,
  }) =>
      WebworkAiCompletion._(this, request, onText);

  /// Runs one request and joins its streamed answer — [start] for a caller
  /// that has nothing to show until it is complete.
  Future<String> run(WebworkAiRequest request) => start(request).done;

  /// The sentence a §5 surface shows for a failed request.
  ///
  /// A [WebworkAiTransportException] is a failure the provider *stated*, and
  /// its `message` is written for a user (§4 rule 3 keeps it free of content
  /// and credentials). Anything else is a failure nobody described, and its
  /// `toString()` is neither safe nor meaningful to show — it names a runtime
  /// type and may carry whatever the error was built from — so it becomes one
  /// generic sentence pointing at the log.
  ///
  /// Neither is phrased as "AI is unavailable": this is one request failing,
  /// and §8 reserves unavailability for the gate.
  String describeFailure(Object error) => switch (error) {
    WebworkAiTransportException(:final message) => message,
    // D13 §12.1: refused, never queued — the sentence names the session.
    WebworkAiSessionBusyException(:final message) => message,
    _ =>
      'The AI request failed. The details were written to the '
          'diagnostics log.',
  };

  void _logFailure(WebworkAiRequest request, Object error) {
    // Structural fields only. The transport's message is safe to log by the
    // same §4 rule-3 contract that makes it safe to show; an unexpected
    // error's text is not, so only its type is recorded.
    diagnostics.log(switch (error) {
      WebworkAiSessionBusyException(:final sessionId) => WebworkDiagnosticEvent(
        operation: 'ai.request.refused',
        level: WebworkDiagnosticLevel.info,
        fields: {'task': request.task.name, 'session': sessionId},
      ),
      WebworkAiTransportException(
        :final kind,
        :final transportId,
        :final message,
      ) =>
        WebworkDiagnosticEvent(
          operation: 'ai.request.failed',
          level: WebworkDiagnosticLevel.warn,
          fields: {
            'task': request.task.name,
            'transport': transportId,
            'kind': kind.name,
            'message': message,
          },
        ),
      _ => WebworkDiagnosticEvent(
        operation: 'ai.request.failed',
        level: WebworkDiagnosticLevel.error,
        fields: {
          'task': request.task.name,
          'error': error.runtimeType.toString(),
        },
      ),
    });
  }

  void _logCancelled(WebworkAiRequest request) => diagnostics.log(
    WebworkDiagnosticEvent(
      operation: 'ai.request.cancelled',
      level: WebworkDiagnosticLevel.info,
      fields: {'task': request.task.name},
    ),
  );

  void _onNotice(String message) {
    // The message is carried as a field rather than decomposed, and that is the
    // one place this path differs from the D11 findings, which carry structured
    // payloads from their producer. A `WebworkAiNotice` is a sentence and
    // nothing else — the selector writes each transport's reason into it —
    // so there is no structure to restore here. §7.1's redaction rule still holds by
    // construction rather than by care: the sentence is about transport
    // reachability, and no wave-1 transport carries a credential the shell
    // could interpolate — the hosted one never sees a key and the standalone
    // child inherits it from the environment.
    diagnostics.log(
      WebworkDiagnosticEvent(
        operation: 'ai.unavailable',
        level: WebworkDiagnosticLevel.warn,
        fields: {'reason': message},
      ),
    );
    _pendingNotice = message;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_noticeSubscription?.cancel());
    super.dispose();
  }
}

/// The error a cancelled [WebworkAiCompletion] ends with.
///
/// Its own type so a surface can tell "the user closed it" from "it failed":
/// the first needs no sentence at all, the second needs
/// [WebworkAiController.describeFailure]'s.
class WebworkAiRequestCancelled implements Exception {
  const WebworkAiRequestCancelled();

  @override
  String toString() => 'WebworkAiRequestCancelled';
}

/// One completion in flight (D13 §2.1): the text received so far, the whole
/// answer when it ends, and the way to stop it.
class WebworkAiCompletion {
  WebworkAiCompletion._(
    WebworkAiController controller,
    this.request,
    void Function(String textSoFar)? onText,
  ) {
    // A caller that only cancels never reads [done]; its error must not
    // surface as unhandled.
    _done.future.ignore();
    try {
      _subscription = controller.provider.complete(request).listen(
        (chunk) {
          _text.write(chunk);
          onText?.call(_text.toString());
        },
        onError: (Object error) {
          controller._logFailure(request, error);
          _finish(error: error);
        },
        onDone: () => _finish(),
        cancelOnError: true,
      );
    } on Object catch (error) {
      controller._logFailure(request, error);
      _finish(error: error);
    }
    _onCancel = () => controller._logCancelled(request);
  }

  final WebworkAiRequest request;
  final StringBuffer _text = StringBuffer();
  final Completer<String> _done = Completer<String>();
  StreamSubscription<String>? _subscription;
  void Function()? _onCancel;

  /// The text received so far.
  String get text => _text.toString();

  /// The whole answer, or the failure — [WebworkAiRequestCancelled] when it
  /// was cancelled.
  Future<String> get done => _done.future;

  /// Stops the request. A no-op once it has ended.
  void cancel() {
    if (_done.isCompleted) return;
    final subscription = _subscription;
    _subscription = null;
    _finish(error: const WebworkAiRequestCancelled());
    _onCancel?.call();
    // Takes effect when called; the transport aborts the remote completion
    // on the subscription's cancel.
    if (subscription != null) unawaited(subscription.cancel());
  }

  void _finish({Object? error}) {
    if (_done.isCompleted) return;
    _subscription = null;
    if (error == null) {
      _done.complete(_text.toString());
    } else {
      _done.completeError(error);
    }
  }
}
