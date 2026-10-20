import 'package:flutter/widgets.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// The host-IO commands the shell chrome (icon bar, phone overlay cluster,
/// hamburger drawer) invokes. The standalone app host implements them with real
/// file IO + native pickers; tests can supply a fake. When no implementation is
/// provided the corresponding buttons are disabled.
///
/// Membership here is decided by *what a command needs*, not by what it is
/// about: everything below reaches a file the shell cannot reach on its own.
/// That is why the D9 §6.2 iCalendar import belongs alongside the
/// document-lifecycle three despite being a content operation — the picker is
/// the only part of it the shell cannot do.
///
/// By the same rule, **switching between open documents is not here**: the
/// W9 switcher (`showWebworkDocumentSwitcher`) needs nothing but the open
/// documents, and its "open another document…" row calls [openDocument].
///
/// And by the same rule, **saving is not here** — and Save as is, because it needs
/// a place the open document does not name. A save writes to a locator the
/// open document already carries, through backends the shell's own lifecycle
/// controller holds, so there is no part of it a host is the only one able to
/// do. It lives in `runWebworkSave` instead, which is what makes "every save
/// reports its D1 §8.4 conflicts" a property of the shell rather than a promise
/// each host has to remember to keep — a host could otherwise implement this
/// interface correctly by every visible measure and still never tell the user
/// that a save had overwritten a colleague's section.
///
/// Implementations own the UI flow of the commands that remain (pickers, the
/// create dialog W10, the key prompt W11, the close-dirty dialog) — the shell
/// only triggers the command with the current [BuildContext].
abstract class WebworkShellActions {
  /// New document: run the create dialog, then create + open it.
  Future<void> newDocument(BuildContext context);

  /// Open document: pick a locator, then open it (running the key flow for
  /// KDBX targets).
  Future<void> openDocument(BuildContext context);

  /// Save as… (D4 §4.4, W14): convert the open document at [locator] — the
  /// active tab's when null — to another format or place.
  ///
  /// Here because of the one part a host alone can do: say **where** the
  /// converted copy goes. Everything else — the W14 dialog, the W13 strip
  /// warning, the P8 key step, the conversion, moving the open document and
  /// following references in the other open documents — is the shell's
  /// `runWebworkSaveAs`, which a host calls with its own location picker. A
  /// host that cannot place a document says so instead.
  ///
  /// [locator] is the document the command was invoked *on*: the Explorer's
  /// row menu converts the document of the row that was pressed, which need
  /// not be the one the active tab shows.
  Future<void> saveDocumentAs(BuildContext context, {String? locator});

  /// Import an `.ics` into the open calendar section (D9 §6.2): pick or paste
  /// the source, review the warnings report, then apply.
  Future<void> importICalendar(BuildContext context);

  /// Export the open calendar section as an `.ics` (D9 §6.2): choose the scope,
  /// then write the file.
  ///
  /// Here for the same reason the import is, and *only* that reason: the
  /// encode, the scope choice and the aggregation are all the shell's, and
  /// reaching a destination the open document does not name is the one part a
  /// host is the only one able to do.
  Future<void> exportICalendar(BuildContext context);

  /// Print or export the section (D5 §8): choose the cut, the target and the
  /// chrome, then send the one rendering to a printer or to a file.
  ///
  /// [sectionId] is the node the command was invoked *on* — the Explorer's
  /// context menu prints the row that was right-clicked, which is routinely not
  /// the section the active tab is showing. Null means the active tab's own
  /// section, which is what the icon bar means.
  ///
  /// Here because both targets leave the process: one reaches a printer, the
  /// other a destination the open document does not name.
  Future<void> printSection(BuildContext context, {String? sectionId});

  /// Copy the section as rich text (D5 §7) — HTML and plain text together.
  ///
  /// Here for the narrower of the two reasons: the shell can place the plain
  /// flavor itself, and placing *only* that is precisely the shortcut §7
  /// forbids, so the whole act belongs to whoever can place both.
  Future<void> copyWithFormatting(BuildContext context, {String? sectionId});
}

/// D4 §6.1 / W2 — the Explorer's storage-location browser: the D3 §1.2
/// `locations` group as rows, each opening a document from that place.
///
/// A host capability, by [WebworkShellActions]' own membership rule: the group
/// lives in the settings container, and picking a document inside a location
/// is the host's picker. It is a **separate** interface that a host's actions
/// also implement, rather than two more members of [WebworkShellActions],
/// because a host that keeps no locations — Tom Forge, every test fake — has
/// nothing truthful to answer with, and `implements` inherits no bodies. The
/// Explorer lists rows only when the bound actions are one; its ⊕ needs
/// nothing but [WebworkShellActions.openDocument].
abstract interface class WebworkLocationBrowser {
  /// The registered locations, in the group's order. Read on every build of
  /// the Explorer, so a location registered by an open shows at once.
  List<WebworkStorageLocation> get registeredLocations;

  /// Opens a document from [locator], a registered location: the host's own
  /// way of picking inside it, then `runWebworkOpen`.
  Future<void> openFrom(BuildContext context, String locator);

  /// D3 §6 "Forget this repo/location": `runWebworkForgetLocation` over every
  /// trace the host keeps for [locator] — it asks first — answering whether
  /// the location was forgotten.
  ///
  /// One member for every surface that offers it: the `locations` picker and
  /// both Settings tabs (D4 §5) forget through the same scrub, so a location
  /// forgotten from one is gone from all of them.
  Future<bool> forgetLocation(BuildContext context, String locator);

  /// Writes [location] into the `locations` group, replacing whatever was
  /// held for its locator — a place the Settings area's Add chose, or a row
  /// whose display name was edited (D4 §5, W15's ✎).
  ///
  /// Answers whether it was **persisted**, on the registry's own terms
  /// (`WebworkLocationRegistry.register`): the location is registered for the
  /// session either way, and only the caller with somewhere to say "not
  /// saved" says it. Here rather than on the registry because the registry
  /// is the host's — on the desktop it exists only once the settings
  /// container is open — and this is the one write the shell makes to it.
  Future<bool> registerLocation(WebworkStorageLocation location);
}

/// A host that can put up its place picker for the Settings area's Add
/// (D4 §5, W15): the same choosing New and Open run, stopped at the place.
///
/// Its own interface, like `WebworkKeyFilePicker`, because the capability is
/// the host's and not every [WebworkLocationBrowser] has it — a test host
/// lists places it cannot choose — and the Settings area offers Add only
/// where the bound actions are one. The desktop root offers a folder on this
/// computer or a GitHub repository; the browser root a repository alone
/// (D3 §5).
abstract interface class WebworkLocationPicker {
  /// A place to register — never a document — with the display name the
  /// host would give it (the folder's own name, `owner/repo[/folder]` for a
  /// repository), which the Settings area lets the user change before
  /// registering. Null when the user chose none.
  Future<WebworkStorageLocation?> pickLocation(BuildContext context);
}

/// A host that can put up the platform's file dialog for an executable: the
/// Node.js the AI settings section lets a user point at (D13 §9
/// `ai.nodePath`, woneqrb4).
///
/// Its own interface, like `WebworkKeyFilePicker`, because the capability is
/// the host's and not every host has it — the browser root has no file
/// dialog that yields a path — and the section offers the button only where
/// the bound actions are one; the path stays typeable either way.
abstract interface class WebworkExecutablePicker {
  /// The chosen executable's path, or null when the user chose none.
  Future<String?> pickExecutable(BuildContext context);
}

/// D34 §4.5 — which formula backend this device evaluates with.
///
/// A diagnostic choice a composition root offers when it links more than one
/// backend (the shell may not name the interpreter-backed one, S26). Exactly
/// one backend is active per process, chosen at composition time (§4.1), so a
/// change is **recorded for the next start** rather than applied: switching
/// under open sheets would leave two backends answering at once.
abstract interface class WebworkFormulaBackendChoice {
  /// The backend this process evaluates with — `native` or `d4rt`.
  String get active;

  /// The backend the next start will use, as device settings record it.
  String get selected;

  /// Records [id] for the next start. Answers whether it was recorded.
  Future<bool> select(String id);
}

/// The D3 §7.1 device-local log, as the shell sees it.
///
/// **Not a member of [WebworkShellActions]**, and the reason is that
/// interface's own membership rule rather than tidiness: everything there is a
/// command the chrome invokes with a `BuildContext`, and this is a *fact* the
/// shell reports plus one command over it. Folding it in would also have meant
/// every fake in every widget test implementing three members about a log it
/// has nothing to do with — `implements` inherits no bodies, so a default would
/// have bought nothing.
///
/// Null on [WebworkAppState.diagnosticsLog] means this build keeps no file,
/// which is the browser's truthful answer: a rolling file is not a thing a tab
/// has.
abstract interface class WebworkDiagnosticsLog {
  /// Where the live file is. Read live rather than captured, because D3 §7.1
  /// puts the location in device settings and those are read after the first
  /// frame — so the path a root starts with is not always the one it keeps.
  String get path;

  /// Why logging stopped, or null while it is working.
  ///
  /// Distinct from [WebworkAppState.diagnosticsLog] being null, which means the
  /// build keeps no log at all. A path with a failure beside it is a build that
  /// meant to and cannot — a full disk, a read-only directory — and that is a
  /// different sentence for the reader.
  String? get failure;

  /// Shows [path] in the platform's file manager.
  Future<void> reveal();

  /// The least severe level the file keeps — `info` unless this device
  /// states otherwise (D3 §7.1).
  TomDiagnosticLevel get level;

  /// Applies [level] at once and records it in device settings beside the
  /// path, so it survives a restart.
  ///
  /// Answers whether it was recorded. Applied either way: turning on verbose
  /// output to chase a problem should work on this run even when the device
  /// file cannot be written, and the section says which of the two happened.
  Future<bool> setLevel(TomDiagnosticLevel level);
}
