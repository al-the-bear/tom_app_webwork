/// Route 2's screen: one or more MD Browser views side by side, a status
/// line and *Measure*. With `--dart-define=PROBE_AUTO=true` (or the web
/// build's `?tom_md_probe_web=1&route=2`) it measures at once and prints the
/// result in `PROBE_RESULT_PART` lines.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../fixtures.dart';
import '../platform/web_support.dart';
import 'md_browser_view.dart';
import 'md_spec_yaml.dart';
import 'md_spec_yaml_view.dart';
import 'route2_runner.dart';

const bool _auto = bool.fromEnvironment('PROBE_AUTO');
const bool _exit = bool.fromEnvironment('PROBE_EXIT');

/// What the runner needs from the screen.
abstract interface class Route2Surface {
  /// Shows one view per controller (none: no view) and waits for the frame.
  Future<List<ScrollController>> show(List<MdBrowserController> controllers);

  /// The screen's device pixel ratio and the bottom inset (the keyboard).
  (double dpr, double bottomInset) metrics();
}

class Route2Home extends StatefulWidget {
  const Route2Home({super.key});

  @override
  State<Route2Home> createState() => _Route2HomeState();
}

class _Route2HomeState extends State<Route2Home> implements Route2Surface {
  List<MdBrowserController> _views = [];
  List<ScrollController> _scrolls = [];
  String _status = 'Route 2: the MD Browser component in Flutter';
  bool _running = false;

  @override
  void initState() {
    super.initState();
    final c = MdBrowserController()..load('$smallDocument\n$reviewDocument');
    _views = [c];
    _scrolls = [ScrollController()];
    if (_auto || webRunRequested()) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    }
  }

  Future<void> _measure() async {
    if (_running) return;
    setState(() {
      _running = true;
      _status = 'Measuring…';
    });
    final result = await Route2Runner(this).run();
    if (!mounted) return;
    setState(() {
      _running = false;
      final errors = (result['errors'] as List).length;
      _status = 'Done: ${errors == 0 ? 'no errors' : '$errors errors'}';
    });
    if (_exit && !kIsWeb) await SystemNavigator.pop();
  }

  /// Probe 3: the TomSpecs YAML sample as its rendition, decisions written
  /// back into the YAML in memory.
  Future<void> _openYaml() async {
    final assets = await mdLoadSpecAssets();
    if (!mounted) return;
    if (assets == null) {
      setState(() => _status = 'No assets/spec: run tool/copy_spec.sh');
      return;
    }
    final session = MdSpecYamlSession(
      MdSpecYamlDocument.load(assets.$1, assets.$2),
    );
    setState(() => _status = 'TomSpecs YAML through its rendition (in memory)');
    await show([session.controller]);
  }

  @override
  Future<List<ScrollController>> show(
    List<MdBrowserController> controllers,
  ) async {
    final old = _scrolls;
    setState(() {
      _views = controllers;
      _scrolls = [for (final _ in controllers) ScrollController()];
    });
    await WidgetsBinding.instance.endOfFrame;
    for (final s in old) {
      s.dispose();
    }
    return _scrolls;
  }

  @override
  (double, double) metrics() {
    final view = View.of(context);
    return (
      view.devicePixelRatio,
      view.viewInsets.bottom / view.devicePixelRatio,
    );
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
                  onPressed: _running ? null : _openYaml,
                  child: const Text('YAML sample'),
                ),
                TextButton(
                  onPressed: _running ? null : _measure,
                  child: const Text('Measure'),
                ),
              ],
            ),
            Expanded(
              child: _views.isEmpty
                  ? const Center(child: Text('No view'))
                  : Row(
                      children: [
                        for (var i = 0; i < _views.length; i++)
                          Expanded(
                            child: MdBrowserView(
                              key: ObjectKey(_views[i]),
                              controller: _views[i],
                              scrollController: _scrolls[i],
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
