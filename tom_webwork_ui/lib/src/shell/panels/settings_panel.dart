/// The Settings page (shell §5 / W15): two tabs, one per D3 §1.1 scope,
/// opened as a page in the editing area; the side panel shows its contents.
///
/// - **This device** edits `device.webwork.yaml` — the appearance override,
///   the cache with what this device kept for each location, the layout
///   reset, the log and the formula backend. A build that keeps no device
///   file (the browser) says so at the top of the tab.
/// - **My settings (synced)** edits `settings.webwork.kdbx` — one section per
///   D3 §1.2 group, led by the storage banner because it decides what every
///   section below can promise.
///
/// Each tab is an **open registry** of sections, and a group's section is the
/// only place in the shell that knows the group exists — the same shape the
/// settings *container* has (seam S23). Adding a group is adding an entry to
/// the panel's section list for its scope, never editing this panel's
/// plumbing. A section whose group has nothing to
/// configure on this build is absent rather than empty.
///
/// Every heading states its scope (`WebworkSettingsScopeTag`), and a device
/// value shadowing a user value carries the override badge on both fields.
///
/// "My settings" opens first: it holds most of what a person comes here for,
/// and the storage banner at its top is the one fact that qualifies every
/// other line.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../../ai/ai_controller.dart';
import '../../collaboration/annotation_controller.dart';
import '../../collaboration/backend_migration_panel.dart';
import '../../collaboration/backend_prose.dart';
import '../app_state.dart';
import '../preferences_controller.dart';
import '../shell_actions.dart';
import 'account_settings_sections.dart';
import 'cache_settings_section.dart';
import 'agent_tools_settings_section.dart';
import 'device_settings_sections.dart';
import 'location_settings_sections.dart';
import 'scripting_settings_section.dart';
import 'settings_scope.dart';
import 'settings_navigator.dart';
import 'settings_storage_banner.dart';

/// What the identity section says under *Display name*.
///
/// D3 §1.2: an annotation shows its author's **id**, for every author and on
/// every backend. Webwork can resolve its own display name and nobody else's
/// — a remote annotation carries an id, and there is no directory to turn it
/// into a name — so showing the local name would put "Alexis K" on one row
/// and `dana` on the next. The name is kept in the settings for a surface
/// that can name everyone.
const String webworkDisplayNameHelp =
    'Kept in your settings and shown only here. Every annotation shows its '
    "author's id, yours included, because Webwork knows no one else's name.";

/// One section of the Settings page: its id, the title the table of
/// contents shows (null for a section the contents does not list — a header
/// or a banner), and the widget.
typedef WebworkSettingsEntry = ({String id, String? title, Widget section});

/// The Settings page (D4 §5, W15): two tabs, one per D3 §1.1 scope, laid out
/// with the room a page has — two columns from [twoColumnsFrom] lp on, one
/// below.
///
/// Drawn as a tab in the editing area ([WebworkSettingsTab]) and by a host
/// that gives it a page of its own (Forge's configuration panel). The side
/// panel and the phone's drawer show [WebworkSettingsContents] instead,
/// which opens this page and scrolls it to a section.
class WebworkSettingsPanel extends StatefulWidget {
  const WebworkSettingsPanel({super.key});

  /// The width from which the sections are laid out in two columns.
  static const double twoColumnsFrom = 900;

  /// The "This device" tab — D3 §1.1 device keys.
  static const List<WebworkSettingsEntry> _deviceSections = [
    (id: 'device-scope', title: null, section: WebworkDeviceScopeHeader()),
    (
      id: 'appearance',
      title: 'Appearance',
      section: WebworkAppearanceSettingsSection(),
    ),
    (id: 'cache', title: 'Cache', section: WebworkCacheSettingsSection()),
    (
      id: 'device-locations',
      title: 'Kept for each location',
      section: WebworkDeviceLocationsSettingsSection(),
    ),
    (id: 'layout', title: 'Layout', section: WebworkLayoutSettingsSection()),
    (id: 'ai-trail', title: 'AI trail', section: WebworkAiTrailSettingsSection()),
    (id: 'logs', title: 'Logs', section: WebworkDiagnosticsSettingsSection()),
    (
      id: 'formula',
      title: 'Formula evaluation',
      section: WebworkFormulaBackendSettingsSection(),
    ),
  ];

  /// The "My settings (synced)" tab — the D3 §1.2 groups.
  static const List<WebworkSettingsEntry> _userSections = [
    // First, because it decides what every section below can promise.
    (id: 'storage', title: null, section: WebworkSettingsStorageBanner()),
    (id: 'identity', title: 'Identity', section: WebworkIdentitySettingsSection()),
    (
      id: 'preferences',
      title: 'Preferences',
      section: WebworkPreferencesSettingsSection(),
    ),
    (id: 'locations', title: 'Locations', section: WebworkLocationsSettingsSection()),
    (id: 'tokens', title: 'Tokens', section: WebworkTokensSettingsSection()),
    (id: 'keys', title: 'Keys', section: WebworkKeysSettingsSection()),
    (id: 'sync', title: 'Sync', section: WebworkSyncSettingsSection()),
    (
      id: 'collaboration',
      title: 'Collaboration',
      section: WebworkCollaborationSettingsSection(),
    ),
    (id: 'ai', title: 'AI', section: WebworkAiSettingsSection()),
    (id: 'scripting', title: 'Scripting', section: WebworkScriptingSettingsSection()),
    (
      id: 'agent-tools',
      title: 'Agent tools',
      section: WebworkAgentToolsSettingsSection(),
    ),
  ];

  /// The sections of [scope]'s tab.
  static List<WebworkSettingsEntry> sectionsOf(WebworkSettingsScope scope) =>
      switch (scope) {
        WebworkSettingsScope.device => _deviceSections,
        WebworkSettingsScope.synced => _userSections,
      };

  @override
  State<WebworkSettingsPanel> createState() => _WebworkSettingsPanelState();
}

class _WebworkSettingsPanelState extends State<WebworkSettingsPanel>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: 2,
    vsync: this,
    initialIndex: _indexOf(WebworkSettingsScope.synced),
  );
  WebworkSettingsNavigator? _navigator;

  /// The page width, at text scale 1, from which both tab labels fit side
  /// by side; narrower (or at a larger text scale) the tabs scroll.
  static const double _labelsFitFrom = 360;

  static int _indexOf(WebworkSettingsScope scope) =>
      scope == WebworkSettingsScope.device ? 0 : 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final navigator = WebworkAppState.maybeOf(context)?.settingsNavigator;
    if (identical(navigator, _navigator)) return;
    _navigator?.removeListener(_follow);
    _navigator = navigator?..addListener(_follow);
    if (navigator != null) {
      _tabs.index = _indexOf(navigator.scope);
      _follow();
    }
  }

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (_tabs.indexIsChanging) return;
      _navigator?.showScope(_tabs.index == 0
          ? WebworkSettingsScope.device
          : WebworkSettingsScope.synced);
    });
  }

  /// Shows the tab and the section the table of contents asked for.
  void _follow() {
    final navigator = _navigator;
    if (navigator == null || !mounted) return;
    final index = _indexOf(navigator.scope);
    if (_tabs.index != index) _tabs.animateTo(index);
    final id = navigator.pendingSection;
    if (id != null) _reveal(navigator, id, attempts: 30);
  }

  /// Scrolls section [id] into view once it is built. A section of the other
  /// tab is built only when the tab's switch has settled, so this looks again
  /// on the next frames, a bounded number of times.
  void _reveal(WebworkSettingsNavigator navigator, String id,
      {required int attempts}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || navigator.pendingSection != id) return;
      final target = navigator.keyFor(id).currentContext;
      if (target == null) {
        if (attempts > 0) {
          _reveal(navigator, id, attempts: attempts - 1);
          WidgetsBinding.instance.scheduleFrame();
        }
        return;
      }
      navigator.revealed(id);
      unawaited(Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 200),
      ));
    });
  }

  @override
  void dispose() {
    _navigator?.removeListener(_follow);
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
        key: const Key('webwork-settings-panel'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Text(
              'Settings',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          // On a page too narrow for both labels at the user's text size (a
          // phone at a large scale) the tabs scroll rather than cutting a
          // label to "My settin…".
          LayoutBuilder(
            builder: (context, constraints) {
              final scroll = constraints.maxWidth <
                  _labelsFitFrom * MediaQuery.textScalerOf(context).scale(1);
              return TabBar(
                key: const Key('webwork-settings-tabs'),
                controller: _tabs,
                isScrollable: scroll,
                tabAlignment: scroll ? TabAlignment.start : null,
                tabs: const [
                  Tab(
                    key: Key('webwork-settings-tab-device'),
                    child: _TabLabel('This device', Icons.computer_outlined),
                  ),
                  Tab(
                    key: Key('webwork-settings-tab-user'),
                    child: _TabLabel('My settings', Icons.sync),
                  ),
                ],
              );
            },
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _ScopedTab(
                  key: const Key('webwork-settings-device'),
                  scope: WebworkSettingsScope.device,
                  navigator: _navigator,
                ),
                _ScopedTab(
                  key: const Key('webwork-settings-user'),
                  scope: WebworkSettingsScope.synced,
                  navigator: _navigator,
                ),
              ],
            ),
          ),
        ],
      );
}

/// The Settings area of the side panel and the phone's drawer (D4 §5): the
/// page's table of contents. Choosing an entry opens the page in the
/// editing area — or reveals it where it is open — and scrolls to that
/// section. In the phone's drawer ([closesDrawer]) it then closes the
/// drawer, so the page it opened is what the phone shows, full screen.
class WebworkSettingsContents extends StatelessWidget {
  const WebworkSettingsContents({super.key, this.closesDrawer = false});

  final bool closesDrawer;

  void _open(BuildContext context, WebworkSettingsScope scope, String? id) {
    final app = WebworkAppState.of(context);
    app.workspace.openSettings();
    if (id == null) {
      app.settingsNavigator.showScope(scope);
    } else {
      app.settingsNavigator.reveal(scope, id);
    }
    if (closesDrawer) unawaited(Navigator.of(context).maybePop());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget group(WebworkSettingsScope scope, String label, IconData icon) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              key: Key('webwork-settings-contents-${scope.name}'),
              dense: true,
              leading: Icon(icon, size: 18),
              title: Text(label, style: theme.textTheme.titleSmall),
              onTap: () => _open(context, scope, null),
            ),
            for (final entry in WebworkSettingsPanel.sectionsOf(scope))
              if (entry.title case final title?)
                ListTile(
                  key: Key('webwork-settings-contents-${entry.id}'),
                  dense: true,
                  contentPadding: const EdgeInsets.only(left: 48, right: 16),
                  title: Text(title),
                  onTap: () => _open(context, scope, entry.id),
                ),
          ],
        );
    return ListView(
      key: const Key('webwork-settings-contents'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text('Settings', style: theme.textTheme.titleSmall),
        ),
        group(WebworkSettingsScope.synced, 'My settings', Icons.sync),
        group(WebworkSettingsScope.device, 'This device',
            Icons.computer_outlined),
      ],
    );
  }
}

/// A tab's name and the scope's icon, ellipsized before it overflows a
/// narrow host.
class _TabLabel extends StatelessWidget {
  final String text;
  final IconData icon;

  const _TabLabel(this.text, this.icon);

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(child: Text(text, overflow: TextOverflow.ellipsis)),
      const SizedBox(width: 4),
      Icon(icon, size: 14),
    ],
  );
}

/// One tab: its sections, each heading labelled with the tab's scope, in one
/// column or — from [WebworkSettingsPanel.twoColumnsFrom] on — two.
///
/// Columns in a scroll view rather than a lazy list: a tab holds a dozen
/// sections of very different heights, some of which grow when a read
/// completes, and a lazy list's estimated extent then overshoots the real one
/// — the end of the tab is where a scroll lands and the list springs back.
/// Laying all of them out once costs nothing at this size.
///
/// Two columns split the sections in reading order: the first half down the
/// left, the rest down the right. A section that leads the tab (a scope
/// header, the storage banner) spans both.
class _ScopedTab extends StatelessWidget {
  final WebworkSettingsScope scope;
  final WebworkSettingsNavigator? navigator;

  const _ScopedTab({super.key, required this.scope, this.navigator});

  Widget _keyed(WebworkSettingsEntry entry) => KeyedSubtree(
        key: navigator?.keyFor(entry.id),
        child: entry.section,
      );

  @override
  Widget build(BuildContext context) {
    final entries = WebworkSettingsPanel.sectionsOf(scope);
    return WebworkSettingsScopeTag(
      scope: scope,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide =
              constraints.maxWidth >= WebworkSettingsPanel.twoColumnsFrom;
          final Widget body;
          if (!wide) {
            body = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final e in entries) _keyed(e)],
            );
          } else {
            final lead = [for (final e in entries) if (e.title == null) e];
            final rest = [for (final e in entries) if (e.title != null) e];
            final half = (rest.length / 2).ceil();
            Widget column(Iterable<WebworkSettingsEntry> part) => Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [for (final e in part) _keyed(e)],
                  ),
                );
            body = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final e in lead) _keyed(e),
                Row(
                  key: Key('webwork-settings-columns-${scope.name}'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    column(rest.take(half)),
                    const SizedBox(width: 24),
                    column(rest.skip(half)),
                  ],
                ),
              ],
            );
          }
          return SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              vertical: 8,
              horizontal: wide ? 16 : 0,
            ),
            child: body,
          );
        },
      ),
    );
  }
}

/// The D3 §1.2 `identity` group — who authored content is attributed to.
///
/// The one place in the product where a person says who they are, and the only
/// consumer of the group's `displayName`. Both fields are editable because they
/// are not interchangeable and the difference is invisible anywhere else: the
/// **id** is what travels into every D11 annotation envelope and what a §7.2
/// merge shows for *who*, so a rename must not touch it; the **display name**
/// is local prose. The section says which is which, because a user who renames
/// the wrong one will not find out until somebody reads a merge view.
///
/// Absent when the shell has no annotation controller — there is nothing to
/// attribute and nowhere to keep the answer.
class WebworkIdentitySettingsSection extends StatelessWidget {
  const WebworkIdentitySettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final annotations = WebworkAppState.of(context).annotations;
    if (annotations == null) return const SizedBox.shrink();
    return _IdentityFields(controller: annotations);
  }
}

class _IdentityFields extends StatefulWidget {
  final WebworkAnnotationController controller;

  const _IdentityFields({required this.controller});

  @override
  State<_IdentityFields> createState() => _IdentityFieldsState();
}

class _IdentityFieldsState extends State<_IdentityFields> {
  late final TextEditingController _id;
  late final TextEditingController _name;

  /// Null until a write has been attempted — the same three-state rule the
  /// sync section's warning follows, so "not saved yet" and "refused" are not
  /// one message.
  bool? _persisted;

  @override
  void initState() {
    super.initState();
    final identity = widget.controller.identity;
    _id = TextEditingController(
      text: identity.isUnknown ? '' : identity.authorId,
    );
    _name = TextEditingController(text: identity.displayName);
  }

  @override
  void dispose() {
    _id.dispose();
    _name.dispose();
    super.dispose();
  }

  /// Commits both fields as one identity.
  ///
  /// An empty id falls back to the sentinel rather than being stored as `''`:
  /// D11 §1.2 makes `author` REQUIRED and the group's own default is a
  /// sentinel, so an empty string would be a second spelling of "unknown" for a
  /// merge to disagree about.
  Future<void> _commit() async {
    final id = _id.text.trim();
    final landed = await widget.controller.applyIdentity(
      TomIdentity(
        displayName: _name.text.trim(),
        authorId: id.isEmpty ? TomIdentity.unknownAuthorId : id,
      ),
    );
    if (mounted) setState(() => _persisted = landed);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      key: const Key('webwork-settings-identity'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const WebworkSettingsHeading('Identity'),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: TextField(
            key: const Key('webwork-settings-identity-id'),
            controller: _id,
            decoration: const InputDecoration(
              isDense: true,
              labelText: 'Author id',
              helperText:
                  'Stamped on everything you write. Changing it does '
                  'not rename what you have already written.',
              helperMaxLines: webworkSettingsHelpLines,
            ),
            onSubmitted: (_) => _commit(),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: TextField(
            key: const Key('webwork-settings-identity-name'),
            controller: _name,
            decoration: const InputDecoration(
              isDense: true,
              labelText: 'Display name',
              // Said where it is set (D3 §1.2): the one place a user could
              // conclude the field is broken is the one place that can tell
              // them it is not.
              helperText: webworkDisplayNameHelp,
              helperMaxLines: webworkSettingsHelpLines,
            ),
            onSubmitted: (_) => _commit(),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonal(
              key: const Key('webwork-settings-identity-apply'),
              onPressed: _commit,
              child: const Text('Apply'),
            ),
          ),
        ),
        // Same rule as the sync group's: shown only after a write was actually
        // refused, because D3 §1.3 permits no plaintext settings copy and there
        // is nowhere to keep this until a P8 key exists.
        if (_persisted == false)
          ListTile(
            key: const Key('webwork-settings-identity-unsaved'),
            dense: true,
            leading: Icon(
              Icons.warning_amber_outlined,
              color: theme.colorScheme.tertiary,
            ),
            title: const Text('Applied, but not saved'),
            subtitle: const Text(
              'The settings file needs a key. This identity is in effect now '
              'and will reset when the app restarts.',
            ),
          ),
        const Divider(height: 16),
      ],
    );
  }
}

/// The D3 §1.2 roaming `preferences` group — the theme, and the categories a
/// new document starts with.
///
/// "Roaming" is the whole point: these follow the person between devices, so
/// they live in the settings container rather than in device settings. Both
/// fields were read and honoured before they could be set, which is a worse
/// state than not having them — the effect is visible and its cause is not.
///
/// Unlike every other section here it reaches no feature controller, because
/// the group's consumer is the composition **root**: the theme is applied to
/// the `MaterialApp` above this tree. [WebworkPreferencesController] is where
/// the two meet.
class WebworkPreferencesSettingsSection extends StatelessWidget {
  const WebworkPreferencesSettingsSection({super.key});

  @override
  Widget build(BuildContext context) =>
      _PreferenceFields(controller: WebworkAppState.of(context).preferences);
}

class _PreferenceFields extends StatefulWidget {
  final WebworkPreferencesController controller;

  const _PreferenceFields({required this.controller});

  @override
  State<_PreferenceFields> createState() => _PreferenceFieldsState();
}

class _PreferenceFieldsState extends State<_PreferenceFields> {
  late final TextEditingController _categories;

  /// Null until a write has been attempted — the same three-state rule the
  /// identity and sync sections follow, so "not saved yet" and "refused" are
  /// not one message.
  bool? _persisted;

  @override
  void initState() {
    super.initState();
    _categories = TextEditingController(
      text: widget.controller.preferences.canonicalCategories.join(', '),
    );
  }

  @override
  void dispose() {
    _categories.dispose();
    super.dispose();
  }

  Future<void> _apply(WebworkRoamingPreferences next) async {
    final landed = await widget.controller.apply(next);
    if (mounted) setState(() => _persisted = landed);
  }

  /// The theme applies on selection rather than on an Apply press.
  ///
  /// A theme is the one preference whose effect *is* the feedback: the screen
  /// changes, so a button between the choice and the change would only delay
  /// the answer to "what does this look like". The categories field keeps its
  /// button, because a half-typed list is not a thing to commit on every
  /// keystroke.
  Future<void> _selectTheme(WebworkThemeMode? mode) async {
    if (mode == null) return;
    await _apply(widget.controller.preferences.copyWith(themeMode: mode));
  }

  Future<void> _commitCategories() async {
    final categories = [
      for (final part in _categories.text.split(','))
        if (part.trim().isNotEmpty) part.trim(),
    ];
    await _apply(
      widget.controller.preferences.copyWith(defaultCategories: categories),
    );
    if (!mounted) return;
    // Echoed back canonicalized, so the user sees the set that was stored
    // rather than the order they happened to type. D1 §5.1 treats these as a
    // set, and two devices adding the same two categories in opposite orders
    // must not present a merge conflict over nothing.
    _categories.text = widget.controller.preferences.canonicalCategories.join(
      ', ',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final device = WebworkAppState.of(context).device;
    return ListenableBuilder(
      listenable: Listenable.merge([widget.controller, device]),
      builder: (context, _) {
        final preferences = widget.controller.preferences;
        final overridden = device.themeOverride;
        return Column(
          key: const Key('webwork-settings-preferences'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const WebworkSettingsHeading('Preferences'),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: DropdownButtonFormField<WebworkThemeMode>(
                key: const Key('webwork-settings-theme'),
                initialValue: preferences.themeMode,
                isExpanded: true,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Theme',
                ),
                items: [
                  for (final mode in WebworkThemeMode.values)
                    DropdownMenuItem(
                      value: mode,
                      child: Text(webworkThemeModeLabel(mode)),
                    ),
                ],
                onChanged: _selectTheme,
              ),
            ),
            // D3 §1.1 / D4 §5: the device theme shadows this one here, and
            // the badge is on the overridden field too — this is where a user
            // changes the theme and sees nothing happen.
            if (overridden case final mode?)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                child: Row(
                  children: [
                    const WebworkSettingsOverrideBadge(
                      key: Key('webwork-settings-theme-overridden'),
                      explanation: 'Set under This device → Appearance.',
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'This device uses ${webworkThemeModeLabel(mode)}.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: TextField(
                key: const Key('webwork-settings-default-categories'),
                controller: _categories,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Default categories',
                  helperText:
                      'Comma-separated. Applied to the root of a new '
                      'document; nothing already written changes.',
                  helperMaxLines: webworkSettingsHelpLines,
                ),
                onSubmitted: (_) => _commitCategories(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonal(
                  key: const Key('webwork-settings-preferences-apply'),
                  onPressed: _commitCategories,
                  child: const Text('Apply'),
                ),
              ),
            ),
            if (_persisted == false)
              ListTile(
                key: const Key('webwork-settings-preferences-unsaved'),
                dense: true,
                leading: Icon(
                  Icons.warning_amber_outlined,
                  color: theme.colorScheme.tertiary,
                ),
                title: const Text('Applied, but not saved'),
                subtitle: const Text(
                  'The settings file needs a key. These preferences are in '
                  'effect now and will reset when the app restarts.',
                ),
              ),
            const Divider(height: 16),
          ],
        );
      },
    );
  }
}

/// What the sync settings say about a plaintext bundle before it is synced
/// (D28 §10): sync encrypts nothing, so a bundle on a remote is exactly as
/// private as the remote.
///
/// Said per target, and only for the bundle forms. A `.webwork.kdbx`
/// container is ciphertext wherever it is stored, so the sentence would be
/// false there — and a warning shown about every document is one nobody reads.
const webworkPlaintextSyncStatement =
    'Plaintext bundle: anyone who can read the repository can read it. '
    'A .webwork.kdbx container is stored encrypted.';

/// Whether [locator] names a plaintext bundle — a folder bundle or a ZIP
/// bundle, the forms D28 §10 says a reader of the remote can read.
///
/// False for a KDBX container, and false for a locator that names no
/// document format at all: a target is a locator **prefix**, and a prefix
/// such as `github:acme/docs/` covers documents of every form, so nothing
/// true can be said about it until a document is named.
bool webworkIsPlaintextSyncTarget(String locator) {
  try {
    return !WebworkDocumentFormat.fromLocator(locator).isEncrypted;
  } on FormatException {
    return false;
  }
}

/// The D3 §1.2 `sync` group (D28 §11).
class WebworkSyncSettingsSection extends StatelessWidget {
  const WebworkSyncSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final sync = app.sync;
    final settings = sync.settings;
    final theme = Theme.of(context);

    if (!sync.isSyncing) {
      return const Column(
        key: Key('webwork-settings-sync-unavailable'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WebworkSettingsHeading('Sync'),
          ListTile(
            dense: true,
            subtitle: Text('This workspace has no sync target.'),
          ),
        ],
      );
    }

    void apply(WebworkSyncSettings next) => sync.applySettings(next);

    return Column(
      key: const Key('webwork-settings-sync'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 16),
        const WebworkSettingsHeading('Sync'),
        SwitchListTile(
          key: const Key('webwork-settings-sync-enabled'),
          dense: true,
          title: const Text('Sync in the background'),
          subtitle: Text(
            settings.enabled
                ? 'Polling every ${settings.pollInterval.inSeconds}s'
                : 'Manual "Sync now" only',
          ),
          value: settings.enabled,
          onChanged: (value) => apply(settings.copyWith(enabled: value)),
        ),
        _PollIntervalField(settings: settings, onChanged: apply),
        _TargetsField(settings: settings, onChanged: apply),
        _DirectionList(settings: settings, onChanged: apply),
        _BackoffFields(settings: settings, onChanged: apply),
        // Shown only after a write was actually refused. D3 §1.2 keeps settings
        // in an encrypted container and §1.3 permits no plaintext copy, so
        // before any P8 key exists there is nowhere to put them — the edit is
        // live and will not survive a restart, which the user is entitled to
        // know rather than discover next launch.
        if (sync.settingsPersisted == false)
          ListTile(
            key: const Key('webwork-settings-sync-unsaved'),
            dense: true,
            leading: Icon(
              Icons.warning_amber_outlined,
              color: theme.colorScheme.tertiary,
            ),
            title: const Text('Applied, but not saved'),
            subtitle: const Text(
              'The settings file needs a key. These values are in effect now '
              'and will reset when the app restarts.',
            ),
          ),
        if (settings.relayAccount != null)
          ListTile(
            dense: true,
            title: const Text('Relay account'),
            // Read-only on purpose: the content-blind relay is D28 §7, a wave-3
            // feature. The value is round-tripped rather than stripped so a
            // file configured by a later build is not quietly downgraded by
            // this one, but this build has nothing to point it at.
            subtitle: Text('${settings.relayAccount} (configured elsewhere)'),
          ),
      ],
    );
  }
}

class _PollIntervalField extends StatefulWidget {
  final WebworkSyncSettings settings;
  final ValueChanged<WebworkSyncSettings> onChanged;

  const _PollIntervalField({required this.settings, required this.onChanged});

  @override
  State<_PollIntervalField> createState() => _PollIntervalFieldState();
}

class _PollIntervalFieldState extends State<_PollIntervalField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.settings.requestedPollInterval.inSeconds.toString(),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit(String raw) {
    final seconds = int.tryParse(raw.trim());
    if (seconds == null) return;
    widget.onChanged(
      widget.settings.copyWith(pollInterval: Duration(seconds: seconds)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final clamped = widget.settings.pollIntervalWasClamped;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: TextField(
        key: const Key('webwork-settings-sync-poll'),
        controller: _controller,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          isDense: true,
          labelText: 'Poll interval (seconds)',
          // The floor is applied silently by the model, so the only place a
          // user can find out it happened is here.
          helperText: clamped
              ? 'Below the ${WebworkSyncSettings.minPollInterval.inSeconds}s '
                    'floor — polling every '
                    '${widget.settings.pollInterval.inSeconds}s'
              : null,
          helperMaxLines: webworkSettingsHelpLines,
        ),
        onSubmitted: _submit,
      ),
    );
  }
}

class _TargetsField extends StatefulWidget {
  final WebworkSyncSettings settings;
  final ValueChanged<WebworkSyncSettings> onChanged;

  const _TargetsField({required this.settings, required this.onChanged});

  @override
  State<_TargetsField> createState() => _TargetsFieldState();
}

class _TargetsFieldState extends State<_TargetsField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.settings.targets.join(', '),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit(String raw) {
    final targets = raw
        .split(',')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toSet();
    widget.onChanged(widget.settings.copyWith(targets: targets));
  }

  /// The typed targets that name a plaintext bundle — read from the field as
  /// it stands, so the statement is on screen **before** the target is
  /// submitted and enabled (D28 §10), not after.
  List<String> get _plaintextTargets => [
    for (final part in _controller.text.split(','))
      if (webworkIsPlaintextSyncTarget(part.trim())) part.trim(),
  ];

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('webwork-settings-sync-targets'),
            controller: _controller,
            decoration: const InputDecoration(
              isDense: true,
              labelText: 'Enabled targets (locator prefixes)',
              helperText: 'Empty means every location',
              helperMaxLines: webworkSettingsHelpLines,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: _submit,
          ),
          for (final target in _plaintextTargets)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '$target — $webworkPlaintextSyncStatement',
                key: Key('webwork-settings-sync-plaintext-target-$target'),
                style: style,
              ),
            ),
        ],
      ),
    );
  }
}

/// The rate-limit backoff (D3 §1.2 `sync.backoff`), collapsed by default.
///
/// **Exposed rather than left file-only, and the reason is where the file
/// is.** The `sync` group lives in `settings.webwork.kdbx`, an encrypted
/// container whose key is minted per device and held in the platform secret
/// store (D3 §1.4). Nobody hand-edits that file, so "settings-file-only" would
/// mean "unreachable" — and the person who needs these numbers is by
/// definition already in trouble, on an account the defaults were not
/// measured on.
///
/// The case against exposing them is real and is answered in the control
/// rather than by hiding it: lowering a fallback mostly earns a *longer* block,
/// so the block says so, validation refuses an inverted pair, and the measured
/// defaults are one button away.
class _BackoffFields extends StatefulWidget {
  final WebworkSyncSettings settings;
  final ValueChanged<WebworkSyncSettings> onChanged;

  const _BackoffFields({required this.settings, required this.onChanged});

  @override
  State<_BackoffFields> createState() => _BackoffFieldsState();
}

class _BackoffFieldsState extends State<_BackoffFields> {
  late final _throttle = TextEditingController();
  late final _block = TextEditingController();
  late final _jitter = TextEditingController();
  String? _problem;

  TomBackoffPolicy get _policy => widget.settings.backoff;

  @override
  void initState() {
    super.initState();
    _show(_policy);
  }

  @override
  void didUpdateWidget(_BackoffFields old) {
    super.didUpdateWidget(old);
    // A change from elsewhere — restoring the defaults, a settings reload —
    // must be what the fields show, not the last thing typed.
    if (old.settings.backoff != _policy) _show(_policy);
  }

  void _show(TomBackoffPolicy policy) {
    _throttle.text = policy.throttleFallback.inSeconds.toString();
    _block.text = policy.blockFallback.inMinutes.toString();
    _jitter.text = policy.jitterPercent.toString();
  }

  @override
  void dispose() {
    _throttle.dispose();
    _block.dispose();
    _jitter.dispose();
    super.dispose();
  }

  void _submit([String? _]) {
    final throttle = int.tryParse(_throttle.text.trim());
    final block = int.tryParse(_block.text.trim());
    final jitter = int.tryParse(_jitter.text.trim());
    if (throttle == null || block == null || jitter == null) {
      setState(() => _problem = 'Each value must be a whole number');
      return;
    }
    final next = TomBackoffPolicy(
      throttleFallback: Duration(seconds: throttle),
      blockFallback: Duration(minutes: block),
      jitterPercent: jitter,
    );
    final problem = next.problem;
    setState(
      () => _problem = problem == null
          ? null
          : '${problem[0].toUpperCase()}${problem.substring(1)}',
    );
    if (problem != null) return;
    widget.onChanged(widget.settings.copyWith(backoff: next));
  }

  Widget _field(Key key, TextEditingController controller, String label) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: TextField(
          key: key,
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(isDense: true, labelText: label),
          onSubmitted: _submit,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ExpansionTile(
      key: const Key('webwork-settings-sync-backoff'),
      dense: true,
      title: const Text('Rate-limit backoff (advanced)'),
      subtitle: Text(
        _policy.isDefault
            ? 'Measured defaults'
            : 'Custom: ${_policy.throttleFallback.inSeconds}s / '
                  '${_policy.blockFallback.inMinutes} min / '
                  '${_policy.jitterPercent}%',
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text(
            'How long to pause a GitHub backend when it rate-limits without '
            'saying for how long. Shorter waits usually earn a longer block: '
            'change these only if the defaults are measurably wrong for this '
            'account.',
            style: theme.textTheme.bodySmall,
          ),
        ),
        _field(
          const Key('webwork-settings-sync-backoff-throttle'),
          _throttle,
          'Throttle wait (seconds)',
        ),
        _field(
          const Key('webwork-settings-sync-backoff-block'),
          _block,
          'Block wait (minutes)',
        ),
        _field(
          const Key('webwork-settings-sync-backoff-jitter'),
          _jitter,
          'Spread (percent, added)',
        ),
        if (_problem != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text(
              _problem!,
              key: const Key('webwork-settings-sync-backoff-problem'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          children: [
            TextButton(
              key: const Key('webwork-settings-sync-backoff-defaults'),
              onPressed: _policy.isDefault
                  ? null
                  : () {
                      setState(() => _problem = null);
                      widget.onChanged(
                        widget.settings.copyWith(
                          backoff: TomBackoffPolicy.defaults,
                        ),
                      );
                    },
              child: const Text('Restore measured defaults'),
            ),
            TextButton(
              key: const Key('webwork-settings-sync-backoff-apply'),
              onPressed: _submit,
              child: const Text('Apply'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Per-document direction (D28 §11), one row per open document.
///
/// Only open documents are listed: a direction is a per-locator override and a
/// locator the user cannot currently see is one they cannot meaningfully judge.
/// Overrides for closed documents survive untouched — [_apply] edits one key.
/// The words the settings say for [direction] — never the enum's identifier.
String _syncDirectionLabel(TomSyncDirection direction) =>
    switch (direction) {
      TomSyncDirection.twoWay => 'Both ways',
      TomSyncDirection.pullOnly => 'Receive only',
      TomSyncDirection.pushOnly => 'Send only',
    };

class _DirectionList extends StatelessWidget {
  final WebworkSyncSettings settings;
  final ValueChanged<WebworkSyncSettings> onChanged;

  const _DirectionList({required this.settings, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final locators = app.workspace.documents.keys.toList()..sort();
    if (locators.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            'Direction',
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
        // A column rather than a ListTile with a trailing dropdown: the side
        // panel is narrow, and at a large text scale a trailing control takes
        // the whole width and the tile cannot lay out.
        for (final locator in locators)
          Padding(
            key: Key('webwork-settings-sync-direction-$locator'),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  locator,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                // D28 §10, said where each open document's sync is set. The
                // handle's own format, which is what its save will write.
                if (!(app.workspace.handleFor(locator)?.format.isEncrypted ??
                    !webworkIsPlaintextSyncTarget(locator)))
                  Text(
                    webworkPlaintextSyncStatement,
                    key: Key('webwork-settings-sync-plaintext-$locator'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                DropdownButton<TomSyncDirection>(
                  isExpanded: true,
                  value: settings.directionFor(locator),
                  items: [
                    for (final direction in TomSyncDirection.values)
                      DropdownMenuItem(
                        value: direction,
                        child: Text(_syncDirectionLabel(direction)),
                      ),
                  ],
                  onChanged: (direction) => direction == null
                      ? null
                      : onChanged(settings.withDirection(locator, direction)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The D3 §1.2 `collaboration` group — D11 §4.2's container-form preference,
/// and a read-only view of §5's backend pin.
///
/// **The form pin is the only editable thing here, and that asymmetry is the
/// design.** D11 §5's amendment makes the backend pin something only a
/// *completed* migration writes, precisely so a settings toggle cannot point a
/// folder at a store holding none of its annotations. So the backend is shown
/// — a user asking "where do my comments go" should not have to guess — and
/// changing it sends them to `WebworkBackendMigrationPanel`, the same panel the
/// Collaboration area offers, through the same `showWebworkBackendMigration`.
///
/// **A pin never converts.** §4.2 resolves a folder's form by discovery first:
/// an existing collaboration file always wins over the preference, because a
/// folder holding an encrypted sidecar and a setting saying plaintext must not
/// grow a second file beside the first. A pin therefore governs the file a
/// folder does not have yet, and on a folder that already has one it does
/// nothing at all until somebody converts. Saying that out loud, and offering
/// the conversion beside it, is the whole of this section's job — a pin that
/// silently did nothing would be worse than no pin.
///
/// The locations listed are the folders currently open **plus** every location
/// already pinned. The second half is not tidiness: a pin whose folder is
/// closed would otherwise be unreachable, and a stale preference nobody can
/// clear is exactly the settings failure D3 §1.2 keeps warning about. Free
/// entry of an arbitrary prefix is deliberately *not* offered — the key is a
/// locator, and a typo produces a pin that matches nothing, which reads
/// identically to no pin at all.
class WebworkCollaborationSettingsSection extends StatelessWidget {
  const WebworkCollaborationSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final annotations = WebworkAppState.of(context).annotations;
    if (annotations == null) return const SizedBox.shrink();
    return _CollaborationFields(controller: annotations);
  }
}

class _CollaborationFields extends StatelessWidget {
  final WebworkAnnotationController controller;

  const _CollaborationFields({required this.controller});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final theme = Theme.of(context);
      final settings = controller.settings;
      final locations = <String>{
        for (final store in controller.stores) store.scope.folder,
        ...settings.forms.keys,
        ...settings.backends.keys,
      }.toList()..sort();

      return Column(
        key: const Key('webwork-settings-collaboration'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 16),
          const WebworkSettingsHeading('Collaboration'),
          if (locations.isEmpty)
            const ListTile(
              key: Key('webwork-settings-collaboration-empty'),
              dense: true,
              subtitle: Text(
                'No folder is open and nothing is pinned. Preferences are '
                'per storage location, so there is nothing to state yet.',
              ),
            )
          else
            for (final location in locations)
              _LocationTile(controller: controller, location: location),
          // Only after a write was actually refused — D3 §1.3 permits no
          // plaintext settings copy, so before a P8 key exists there is
          // nowhere to put one. The pin is live and will not survive a
          // restart, which a user is entitled to know now rather than
          // discover next launch.
          if (controller.settingsPersisted == false)
            ListTile(
              key: const Key('webwork-settings-collaboration-unsaved'),
              dense: true,
              leading: Icon(
                Icons.warning_amber_outlined,
                color: theme.colorScheme.tertiary,
              ),
              title: const Text('Applied, but not saved'),
              subtitle: const Text(
                'The settings file needs a key. These preferences are in '
                'effect now and will reset when the app restarts.',
              ),
            ),
        ],
      );
    },
  );
}

/// One storage location: its form preference, and what its backend is.
class _LocationTile extends StatelessWidget {
  final WebworkAnnotationController controller;
  final String location;

  const _LocationTile({required this.controller, required this.location});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scope = WebworkAnnotationScope(location);
    final pinned = controller.settings.forms[location];
    final actual = controller.collaborationFormOf(scope);
    final backend = controller.backendOf(scope);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            location,
            style: theme.textTheme.bodyMedium,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          // The label above the field, not beside it: the panel is 320 px
          // wide, and at double text scale "Container format:" alone was
          // wider than that (woneqrc7).
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Container format', style: theme.textTheme.labelSmall),
              DropdownButton<WebworkCollaborationForm?>(
                key: Key('webwork-settings-form-$location'),
                isExpanded: true,
                value: pinned,
                items: [
                  const DropdownMenuItem<WebworkCollaborationForm?>(
                    value: null,
                    child: Text('No preference'),
                  ),
                  for (final form in WebworkCollaborationForm.values)
                    DropdownMenuItem<WebworkCollaborationForm?>(
                      value: form,
                      child: Text(webworkCollaborationFormLabel(form)),
                    ),
                ],
                onChanged: (form) => controller.applySettings(
                  controller.settings.withForm(location, form),
                ),
              ),
            ],
          ),
          if (actual != null)
            Text(
              'This folder holds ${webworkCollaborationFormLabel(actual)}.',
              style: theme.textTheme.labelSmall,
            ),
          // The pin alone changes nothing about a file that already exists
          // (§4.2: discovery wins), so where the two disagree the section says
          // so and offers the conversion rather than letting the preference
          // look like it took effect.
          if (actual != null && pinned != null && pinned != actual)
            _ConversionOffer(controller: controller, scope: scope),
          Row(
            children: [
              Expanded(
                child: Text(
                  backend == null
                      ? 'Backend: not open'
                      : 'Backend: ${webworkBackendLabel(backend)}',
                  style: theme.textTheme.labelSmall,
                ),
              ),
              // Read-only here by design (§5): only a completed migration
              // writes the backend pin, so the change is made where the copy
              // and its report are.
              TextButton(
                key: Key('webwork-settings-backend-$location'),
                onPressed: backend == null
                    ? null
                    : () => showWebworkBackendMigration(
                        context,
                        controller,
                        scope,
                        heldSections: _heldIn(context, scope),
                      ),
                child: const Text('Change…'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The open documents' sections in [scope]'s folder, for the §5 panel.
///
/// The app state is resolved now, while [context] is the settings row's, and
/// read later, when the panel asks — so the answer is the open set at that
/// moment rather than at the click.
Set<String> Function() _heldIn(
  BuildContext context,
  WebworkAnnotationScope scope,
) {
  final app = WebworkAppState.of(context);
  return () => app.sectionIdsOpenIn(scope);
}

/// The "your preference does not match the file" row, and the way to settle it.
class _ConversionOffer extends StatelessWidget {
  final WebworkAnnotationController controller;
  final WebworkAnnotationScope scope;

  const _ConversionOffer({required this.controller, required this.scope});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'The preference applies to a file this folder does not have yet. '
            'Its existing annotations stay where they are until they are '
            'converted.',
            key: const Key('webwork-settings-form-mismatch'),
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.tertiary,
            ),
          ),
          if (controller.canConvertCollaborationForm)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: Key('webwork-settings-convert-${scope.folder}'),
                onPressed: () => showWebworkBackendMigration(
                  context,
                  controller,
                  scope,
                  heldSections: _heldIn(context, scope),
                ),
                child: const Text('Convert this folder…'),
              ),
            ),
        ],
      ),
    );
  }
}

/// The D3 §1.2 `ai` group — which VS Code window the hosted transport uses.
///
/// **The choice is offered, never typed**, and that is the whole point of the
/// section. A window reports the basename of its open `.code-workspace` file
/// without the extension, falling back to the workspace's reported name and
/// then to the root folder's basename — so the value is frequently not the
/// folder name a user would guess. Typing it wrong fails as `unreachable`,
/// which reads as "the editor is not running" and sends the user looking in the
/// wrong place entirely.
///
/// Absent when the build has no hosted transport to ask about — the browser
/// root starts no local process, so there is nothing to discover and an empty
/// picker would be a control that can never do anything.
class WebworkAiSettingsSection extends StatelessWidget {
  const WebworkAiSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final ai = WebworkAppState.of(context).ai;
    if (ai.discoverWorkspaces == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: ai,
      builder: (context, _) => _AiFields(ai: ai),
    );
  }
}

class _AiFields extends StatefulWidget {
  const _AiFields({required this.ai});

  final WebworkAiController ai;

  @override
  State<_AiFields> createState() => _AiFieldsState();
}

class _AiFieldsState extends State<_AiFields> {
  /// D13 §9 `ai.nodePath`, as typed. Applied on submit and on focus loss,
  /// not per keystroke: a half-typed path is not a setting, and applying it
  /// would rebuild the transport selector on every character.
  late final TextEditingController _nodePath = TextEditingController(
    text: widget.ai.settings.nodePath ?? '',
  );
  final FocusNode _nodeFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    // Scanned when the section appears rather than on a button press. The
    // question is "what can I choose from", and a picker that starts empty and
    // needs a click to become useful has made the user do the asking.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.ai.refreshWorkspaces());
    });
    _nodeFocus.addListener(() {
      if (!_nodeFocus.hasFocus) _applyNodePath();
    });
  }

  @override
  void dispose() {
    _nodePath.dispose();
    _nodeFocus.dispose();
    super.dispose();
  }

  /// Writes the field into the settings: blank is "discover", which the
  /// group stores as nothing rather than as an executable called "".
  void _applyNodePath() {
    final ai = widget.ai;
    final typed = _nodePath.text.trim();
    final next = typed.isEmpty ? null : typed;
    if (next == ai.settings.nodePath) return;
    ai.applySettings(ai.settings.copyWith(nodePath: next));
  }

  Future<void> _pickNodePath(WebworkExecutablePicker picker) async {
    final ai = widget.ai;
    final chosen = await picker.pickExecutable(context);
    if (chosen == null || !mounted) return;
    _nodePath.text = chosen;
    ai.applySettings(ai.settings.copyWith(nodePath: chosen));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ai = widget.ai;
    final pinned = ai.settings.hostedWorkspace;
    final candidates = ai.candidates;

    // The identities currently answering, deduplicated: two windows on one
    // workspace answer identically (D13 §2.3) and the *setting* cannot tell
    // them apart, so offering the name twice would promise a choice the pin
    // cannot express. Which of them is then used, and that it was ambiguous,
    // is the transport's own notice to give.
    final offered = <String>{
      for (final c in candidates ?? const []) c.identity,
    };

    // A pin that nothing is answering to is KEPT and shown as such. Settings
    // are routinely edited with the editor closed, so dropping it would erase
    // a correct configuration for being momentarily unverifiable — and it is
    // exactly the case the user needs named, because otherwise the failure
    // arrives later as "unreachable".
    final stale =
        pinned != null && candidates != null && !offered.contains(pinned);

    // The field follows the setting when something other than the field
    // changed it — the picker, the settings container being read — but never
    // while the user is typing in it.
    final storedNodePath = ai.settings.nodePath ?? '';
    if (!_nodeFocus.hasFocus && _nodePath.text != storedNodePath) {
      _nodePath.text = storedNodePath;
    }
    final executablePicker = webworkExecutablePickerOf(context);

    // One `RadioGroup` over the whole section rather than a `groupValue` on
    // each tile: the selection is one fact and the tiles are its renderings,
    // and this is the shape Flutter now requires.
    return RadioGroup<String?>(
      groupValue: pinned,
      onChanged: (value) =>
          ai.applySettings(ai.settings.copyWith(hostedWorkspace: value)),
      child: Column(
        key: const Key('webwork-settings-ai'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 16),
          WebworkSettingsHeading(
            'AI',
            trailing: ai.isDiscovering
                ? const SizedBox(
                    key: Key('webwork-settings-ai-scanning'),
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : IconButton(
                    key: const Key('webwork-settings-ai-rescan'),
                    icon: const Icon(Icons.refresh, size: 18),
                    tooltip: 'Look for VS Code windows again',
                    onPressed: ai.refreshWorkspaces,
                  ),
          ),
          SwitchListTile(
            key: const Key('webwork-settings-ai-enabled'),
            dense: true,
            title: const Text('Use AI'),
            subtitle: Text(
              ai.settings.enabled
                  ? 'AI actions are offered where a backend can serve them.'
                  : 'Every AI action is hidden, whether or not one is reachable.',
            ),
            value: ai.settings.enabled,
            onChanged: (value) =>
                ai.applySettings(ai.settings.copyWith(enabled: value)),
          ),
          // D13 §9 `ai.folderEnabled` (woneprpd109): one switch per folder of an
          // open document, plus any location that carries a rule, so a rule on
          // a folder that is closed now can still be seen and removed. Disabled
          // while the global switch is off — that switch already wins.
          for (final folder in _aiFolders(context, ai))
            SwitchListTile(
              key: Key('webwork-settings-ai-folder-$folder'),
              dense: true,
              title: Text(folder),
              subtitle: Text(
                ai.settings.folderEnabled.containsKey(folder)
                    ? 'Rule set here.'
                    : 'No rule here; follows the folder that contains it.',
              ),
              value: ai.settings.enabledForFolder(folder),
              onChanged: ai.settings.enabled
                  ? (allowed) => ai.applySettings(
                      _withFolder(ai.settings, folder, allowed),
                    )
                  : null,
            ),
          RadioListTile<String?>(
            key: const Key('webwork-settings-ai-any'),
            dense: true,
            value: null,
            title: const Text('Whichever VS Code window answers'),
            subtitle: const Text(
              'Right when only one window runs a CLI server.',
            ),
          ),
          for (final identity in offered)
            RadioListTile<String?>(
              key: Key('webwork-settings-ai-workspace-$identity'),
              dense: true,
              value: identity,
              title: Text(identity),
              subtitle: Text(
                _portsFor(identity, candidates!).length > 1
                    ? 'Answering on ports '
                          '${_portsFor(identity, candidates).join(', ')} — two '
                          'windows, and a pin cannot tell them apart'
                    : 'Answering on port ${_portsFor(identity, candidates).single}',
              ),
            ),
          if (stale)
            RadioListTile<String?>(
              key: const Key('webwork-settings-ai-stale'),
              dense: true,
              value: pinned,
              secondary: Icon(
                Icons.help_outline,
                color: theme.colorScheme.tertiary,
              ),
              title: Text(pinned),
              subtitle: const Text(
                'Not answering now. Kept, because settings are often edited '
                'with the editor closed — but AI will be unavailable until a '
                'window reports this workspace.',
              ),
            ),
          if (candidates != null && candidates.isEmpty)
            const ListTile(
              key: Key('webwork-settings-ai-none'),
              dense: true,
              title: Text('No VS Code window is answering'),
              subtitle: Text(
                'The CLI server does not start with the editor: run the Tom '
                'extension\'s "Start CLI Server" command in the window you want '
                'to use, then look again.',
              ),
            ),
          // D13 §9 `ai.nodePath` (woneqrb4): the Node.js the standalone AI
          // server runs on. Absent for a build with no standalone transport —
          // nothing would run on it. Typeable, unlike the workspace pin: a
          // path is something a user can know, and Discover shows what the
          // search finds without it so the override is an informed one.
          if (ai.discoverNode != null) ...[
            const Divider(height: 16),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(
                'Node.js for the AI server',
                style: theme.textTheme.labelMedium,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('webwork-settings-ai-node'),
                      controller: _nodePath,
                      focusNode: _nodeFocus,
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText:
                            'Found automatically: PATH, nvm, Homebrew, '
                            '/usr/local — or a path to node',
                      ),
                      onSubmitted: (_) => _applyNodePath(),
                    ),
                  ),
                  if (executablePicker != null)
                    IconButton(
                      key: const Key('webwork-settings-ai-node-pick'),
                      icon: const Icon(Icons.folder_open, size: 18),
                      tooltip: 'Choose the node executable',
                      onPressed: () => _pickNodePath(executablePicker),
                    ),
                  if (ai.isDiscoveringNode)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(
                        key: Key('webwork-settings-ai-node-discovering'),
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else
                    TextButton(
                      key: const Key('webwork-settings-ai-node-discover'),
                      onPressed: () {
                        _applyNodePath();
                        unawaited(ai.refreshNode());
                      },
                      child: const Text('Discover'),
                    ),
                ],
              ),
            ),
            if (ai.nodeDiscovery case final found?)
              ListTile(
                key: const Key('webwork-settings-ai-node-found'),
                dense: true,
                leading: Icon(
                  found.found ? Icons.check_circle_outline : Icons.help_outline,
                  color: found.found
                      ? theme.colorScheme.primary
                      : theme.colorScheme.tertiary,
                ),
                title: Text(
                  found.found
                      ? 'Node.js found'
                      : 'No Node.js ${found.floor} or newer found',
                ),
                subtitle: Text(found.report),
              ),
          ],
          // Shown only after a write was actually refused — the same rule the
          // sync group keeps, and for the same D3 §1.3 reason.
          if (ai.settingsPersisted == false)
            ListTile(
              key: const Key('webwork-settings-ai-unsaved'),
              dense: true,
              leading: Icon(
                Icons.warning_amber_outlined,
                color: theme.colorScheme.tertiary,
              ),
              title: const Text('This choice is not saved'),
              subtitle: const Text(
                'It applies now, but there is nowhere to keep it until this '
                'workspace has a key for its settings file.',
              ),
            ),
        ],
      ),
    );
  }

  List<int> _portsFor(
    String identity,
    List<WebworkAiWorkspaceCandidate> candidates,
  ) => [
    for (final c in candidates)
      if (c.identity == identity) c.port,
  ]..sort();
}

/// The D3 §7.1 diagnostics log — where it is, how to get at it, and how much
/// it keeps.
///
/// Not a §1.2 settings group: §7.1 puts the location and the level in
/// **device** settings, which describe the machine and are deliberately not
/// synced. The level is the one thing here a user sets — `debug` is how a
/// support request gets verbose output without a rebuild — and `info` stays
/// the default.
///
/// **Absent when the host writes no log**, which is the honest answer for the
/// browser — a rolling file is not a thing a tab has — and for any build that
/// binds only the in-memory ring. A section that offered to reveal a file that
/// does not exist would be worse than none.
class WebworkDiagnosticsSettingsSection extends StatefulWidget {
  const WebworkDiagnosticsSettingsSection({super.key});

  @override
  State<WebworkDiagnosticsSettingsSection> createState() =>
      _DiagnosticsSettingsSectionState();
}

/// What each level keeps, in the words the section uses.
String _logLevelLabel(TomDiagnosticLevel level) => switch (level) {
  TomDiagnosticLevel.error => 'Errors only',
  TomDiagnosticLevel.warn => 'Errors and warnings',
  TomDiagnosticLevel.info => 'Operations (default)',
  TomDiagnosticLevel.debug => 'Everything, for troubleshooting',
};

class _DiagnosticsSettingsSectionState
    extends State<WebworkDiagnosticsSettingsSection> {
  /// Whether the last level set was recorded; null until one is set.
  bool? _saved;

  Future<void> _setLevel(
    WebworkDiagnosticsLog log,
    TomDiagnosticLevel level,
  ) async {
    final saved = await log.setLevel(level);
    if (!mounted) return;
    setState(() => _saved = saved);
  }

  @override
  Widget build(BuildContext context) {
    final log = WebworkAppState.of(context).diagnosticsLog;
    if (log == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final failure = log.failure;
    return Padding(
      key: const Key('webwork-settings-diagnostics'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const WebworkSettingsHeading('Logs', padding: EdgeInsets.zero),
          const SizedBox(height: 4),
          Text(
            'Operations are logged to a rolling file on this device. It '
            'records what was done and where — never document content, and '
            'never a secret.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          SelectableText(log.path, style: theme.textTheme.bodySmall),
          if (failure != null) ...[
            const SizedBox(height: 6),
            Text(
              'Logging stopped: $failure',
              key: const Key('webwork-diagnostics-failure'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 6),
          DropdownButton<TomDiagnosticLevel>(
            key: const Key('webwork-diagnostics-level'),
            // The panel's width, so a label never runs past a phone's edge.
            isExpanded: true,
            value: log.level,
            onChanged: (level) {
              if (level != null) unawaited(_setLevel(log, level));
            },
            items: [
              for (final level in TomDiagnosticLevel.values)
                DropdownMenuItem(
                  key: Key('webwork-diagnostics-level-${level.name}'),
                  value: level,
                  child: Text(_logLevelLabel(level)),
                ),
            ],
          ),
          if (_saved == false)
            Text(
              'Applied, but not saved: this device\'s settings file could not '
              'be written, so the next start uses the level it states.',
              key: const Key('webwork-diagnostics-level-not-saved'),
              style: theme.textTheme.bodySmall,
            ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('webwork-diagnostics-reveal'),
              onPressed: log.reveal,
              icon: const Icon(Icons.folder_open_outlined, size: 16),
              label: const Text('Reveal log'),
            ),
          ),
        ],
      ),
    );
  }
}

/// D34 §4.5 — the formula backend, a developer/diagnostic setting.
///
/// **Absent when the build offers no choice**, which is every build but the
/// desktop one. Native is the default and the label says so; the interpreter
/// is labelled as what it is — a backend that has not passed the promotion
/// gate — so nobody mistakes the switch for a performance option.
class WebworkFormulaBackendSettingsSection extends StatefulWidget {
  const WebworkFormulaBackendSettingsSection({super.key});

  @override
  State<WebworkFormulaBackendSettingsSection> createState() =>
      _FormulaBackendSettingsSectionState();
}

class _FormulaBackendSettingsSectionState
    extends State<WebworkFormulaBackendSettingsSection> {
  /// Whether the last choice was recorded; null until one is made.
  bool? _saved;

  static const _labels = {
    'native': 'Native (default)',
    'd4rt': 'D4rt interpreter (diagnostic)',
  };

  Future<void> _select(WebworkFormulaBackendChoice choice, String id) async {
    final saved = await choice.select(id);
    if (!mounted) return;
    setState(() => _saved = saved);
  }

  @override
  Widget build(BuildContext context) {
    final choice = WebworkAppState.of(context).formulaBackend;
    if (choice == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      key: const Key('webwork-settings-formula-backend'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const WebworkSettingsHeading(
            'Formula evaluation',
            padding: EdgeInsets.zero,
          ),
          const SizedBox(height: 4),
          Text(
            'Both backends compute the same values. The interpreter evaluates '
            'each formula\'s Dart form and is slower; it is here to be '
            'measured. A change takes effect at the next start.',
            style: theme.textTheme.bodySmall,
          ),
          DropdownButton<String>(
            key: const Key('webwork-formula-backend'),
            isExpanded: true,
            value: choice.selected,
            onChanged: (id) {
              if (id != null) unawaited(_select(choice, id));
            },
            items: [
              for (final MapEntry(:key, :value) in _labels.entries)
                DropdownMenuItem(
                  key: Key('webwork-formula-backend-$key'),
                  value: key,
                  child: Text(value),
                ),
            ],
          ),
          if (choice.selected != choice.active)
            Text(
              'This session evaluates with '
              '${_labels[choice.active] ?? choice.active}.',
              key: const Key('webwork-formula-backend-pending'),
              style: theme.textTheme.bodySmall,
            ),
          if (_saved == false)
            Text(
              'Not saved: this device\'s settings file could not be written.',
              key: const Key('webwork-formula-backend-not-saved'),
              style: theme.textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}

/// The executable picker the host behind [context] offers, if any — the AI
/// section's Choose button exists only where this answers.
WebworkExecutablePicker? webworkExecutablePickerOf(BuildContext context) {
  final actions = WebworkAppState.maybeOf(context)?.actions;
  return actions is WebworkExecutablePicker
      ? actions as WebworkExecutablePicker
      : null;
}

/// The folders the AI section offers a rule for: every open document's
/// folder, and every location that already carries a rule.
List<String> _aiFolders(BuildContext context, WebworkAiController ai) {
  final app = WebworkAppState.maybeOf(context);
  return {
    if (app != null)
      for (final locator in app.workspace.documents.keys)
        WebworkAnnotationScope.forDocument(locator).folder,
    ...ai.settings.folderEnabled.keys,
  }.toList()..sort();
}

/// [settings] with [folder] allowed or not, storing a rule only where one is
/// needed: switching a folder back to what its container already says
/// removes its own rule rather than restating the container's.
WebworkAiSettings _withFolder(
  WebworkAiSettings settings,
  String folder,
  bool allowed,
) {
  final inherited = settings.withFolderEnabled(folder, null);
  return inherited.enabledForFolder(folder) == allowed
      ? inherited
      : settings.withFolderEnabled(folder, allowed);
}
