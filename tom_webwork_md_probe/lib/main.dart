/// The MD Browser feasibility probes. Route 1 (webwork 02a_woneb4): the Tom
/// AI extension's MD Browser page in Webwork's webview fork, answered by a
/// Dart host. Route 2 (02a_woneb5): the MD Browser component as a Flutter
/// widget (`--dart-define=PROBE_ROUTE=2`, on the web `&route=2`, or the
/// *Route 2* button).
///
/// `flutter run` shows the page with every capability; *Measure* (or
/// `--dart-define=PROBE_AUTO=true`) runs every measurement of route 1 and
/// prints `PROBE_RESULT <json>`. With `--dart-define=PROBE_EXIT=true` a
/// desktop build quits after printing. tool/run_probe.sh drives a platform.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'src/fixtures.dart';
import 'src/measure.dart';
import 'src/page_assets.dart';
import 'src/panel.dart';
import 'src/platform/web_support.dart';
import 'src/route2/route2_home.dart';

const bool _auto = bool.fromEnvironment('PROBE_AUTO');
const bool _exit = bool.fromEnvironment('PROBE_EXIT');
const bool _route2 = String.fromEnvironment('PROBE_ROUTE') == '2';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProbeApp());
}

class ProbeApp extends StatelessWidget {
  const ProbeApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'MD Browser probe',
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true),
    home: _route2 || route2Requested() ? const Route2Home() : const ProbeHome(),
  );
}

class ProbeHome extends StatefulWidget {
  const ProbeHome({super.key});

  @override
  State<ProbeHome> createState() => _ProbeHomeState();
}

class _ProbeHomeState extends State<ProbeHome> implements PanelSurface {
  PageAssets? _assets;
  final List<PanelSlot> _slots = [];
  final Map<PanelSlot, GlobalKey> _keys = {};
  final Map<PanelSlot, Completer<void>> _shown = {};
  StreamSubscription<ParentMessage>? _parent;
  String _status = 'Loading the page…';
  bool _running = false;
  int _next = 0;

  @override
  void initState() {
    super.initState();
    // The web build: the page posts to this window.
    _parent = parentMessages().listen((m) {
      for (final slot in _slots) {
        if (slot.id != m.panel) continue;
        slot.webWindow ??= m.source;
        slot.receive(m.channel, m.json);
      }
    });
    unawaited(_start());
  }

  Future<void> _start() async {
    final assets = await PageAssets.load();
    setState(() {
      _assets = assets;
      _status = 'Page: ${assets.assetBytes ~/ 1024} KiB of files';
    });
    if (_auto || webRunRequested()) {
      unawaited(_measure());
    } else {
      await open({
        'small.md': smallDocument,
        'review.md': reviewDocument,
      }, 'review.md');
    }
  }

  Future<void> _measure() async {
    if (_running || _assets == null) return;
    setState(() {
      _running = true;
      _status = 'Measuring…';
    });
    for (final slot in [..._slots]) {
      await close(slot);
    }
    final result = await ProbeRunner(this, _assets!).run();
    setState(() {
      _running = false;
      final errors = (result['errors'] as List).length;
      _status = 'Done: ${errors == 0 ? 'no errors' : '$errors errors'}';
    });
    if (_exit && !kIsWeb) await SystemNavigator.pop();
  }

  @override
  Future<PanelSlot> open(Map<String, String> documents, String shown) async {
    final id = 'panel${_next++}';
    late PanelSlot slot;
    slot = PanelSlot(
      id: id,
      html: composeFor(_assets!, id),
      host: hostFor(documents, shown, () => slot),
    );
    final built = Completer<void>();
    setState(() {
      _slots.add(slot);
      _keys[slot] = GlobalKey();
      _shown[slot] = built;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!built.isCompleted) built.complete();
    });
    await built.future;
    // A webview the platform could not create never reports: fail the step.
    await slot.created.timeout(const Duration(minutes: 2));
    return slot;
  }

  @override
  Future<void> close(PanelSlot slot) async {
    setState(() {
      _slots.remove(slot);
      _keys.remove(slot);
      _shown.remove(slot);
    });
    await slot.dispose();
  }

  @override
  (Offset, double)? screenOrigin(PanelSlot slot) {
    final box = _keys[slot]?.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return null;
    return (
      box.localToGlobal(Offset.zero),
      MediaQuery.of(context).devicePixelRatio,
    );
  }

  @override
  Size panelSize(PanelSlot slot) {
    final box = _keys[slot]?.currentContext?.findRenderObject() as RenderBox?;
    return box?.size ?? Size.zero;
  }

  @override
  void dispose() {
    unawaited(_parent?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                const SizedBox(width: 8),
                Expanded(child: Text(_status, overflow: TextOverflow.ellipsis)),
                TextButton(
                  onPressed: _running ? null : _measure,
                  child: const Text('Measure'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const Route2Home()),
                  ),
                  child: const Text('Route 2'),
                ),
              ],
            ),
            Expanded(
              child: _slots.isEmpty
                  ? const Center(child: Text('No panel'))
                  : Row(
                      children: [
                        for (final slot in _slots)
                          Expanded(
                            key: _keys[slot],
                            child: ProbePanelView(
                              key: ValueKey(slot.id),
                              slot: slot,
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
