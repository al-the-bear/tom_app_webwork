/// The D3 §3 cache — how much it may hold, whether it is sealed, and the
/// button that empties it.
///
/// Device settings, like the diagnostics log and unlike every §1.2 group: a
/// quota that suits one machine's disk says nothing about another's.
///
/// **Absent when the host keeps no cache on disk** — the browser root, which
/// has no secret store to keep a cache key in and so persists no cache.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../app_state.dart';
import '../cache_controller.dart';
import 'settings_scope.dart';

const _mebibyte = 1 << 20;

/// A byte count as a person reads one.
String webworkCacheSize(int bytes) {
  if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(1)} GiB';
  if (bytes >= _mebibyte) return '${(bytes / _mebibyte).toStringAsFixed(1)} MiB';
  if (bytes >= 1 << 10) return '${(bytes / (1 << 10)).toStringAsFixed(1)} KiB';
  return '$bytes B';
}

class WebworkCacheSettingsSection extends StatelessWidget {
  const WebworkCacheSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = WebworkAppState.of(context).cache;
    if (controller == null) return const SizedBox.shrink();
    return _CacheFields(controller: controller);
  }
}

class _CacheFields extends StatefulWidget {
  final WebworkCacheController controller;

  const _CacheFields({required this.controller});

  @override
  State<_CacheFields> createState() => _CacheFieldsState();
}

class _CacheFieldsState extends State<_CacheFields> {
  late final TextEditingController _quota;
  bool? _persisted;
  String? _problem;
  Future<int>? _held;

  @override
  void initState() {
    super.initState();
    _quota = TextEditingController(text: _quotaText());
    widget.controller.addListener(_refresh);
    _held = widget.controller.heldBytes?.call();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refresh);
    _quota.dispose();
    super.dispose();
  }

  String _quotaText() =>
      '${widget.controller.settings.quotaBytes ~/ _mebibyte}';

  void _refresh() {
    if (!mounted) return;
    setState(() {
      _held = widget.controller.heldBytes?.call();
    });
  }

  Future<void> _apply(WebworkCacheSettings next) async {
    final landed = await widget.controller.apply(next);
    if (mounted) setState(() => _persisted = landed);
  }

  Future<void> _commitQuota() async {
    final mebibytes = int.tryParse(_quota.text.trim());
    if (mebibytes == null || mebibytes < 1) {
      setState(() => _problem = 'A whole number of MiB, at least 1.');
      return;
    }
    setState(() => _problem = null);
    await _apply(
      widget.controller.settings.copyWith(quotaBytes: mebibytes * _mebibyte),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = widget.controller.settings;
    return Column(
      key: const Key('webwork-settings-cache'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const WebworkSettingsHeading('Cache'),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: Text(
            'What has been read from a remote location is kept on this device, '
            'so it opens without being fetched again and opens without a '
            'network.',
            style: theme.textTheme.bodySmall,
          ),
        ),
        if (widget.controller.location case final location?)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: SelectableText(
              location,
              key: const Key('webwork-settings-cache-location'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (_held != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: FutureBuilder<int>(
              future: _held,
              builder: (context, held) => Text(
                held.hasData
                    ? 'Holding ${webworkCacheSize(held.data!)} of '
                        '${webworkCacheSize(settings.quotaBytes)}.'
                    : 'Measuring…',
                key: const Key('webwork-settings-cache-held'),
                style: theme.textTheme.bodySmall,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: TextField(
            key: const Key('webwork-settings-cache-quota'),
            controller: _quota,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              isDense: true,
              labelText: 'Limit (MiB)',
              helperText: 'The least recently used files are dropped first.',
              helperMaxLines: webworkSettingsHelpLines,
              errorText: _problem,
            ),
            onSubmitted: (_) => _commitQuota(),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonal(
              key: const Key('webwork-settings-cache-apply'),
              onPressed: _commitQuota,
              child: const Text('Apply'),
            ),
          ),
        ),
        SwitchListTile(
          key: const Key('webwork-settings-cache-encrypted'),
          dense: true,
          value: settings.encrypted,
          title: const Text('Encrypt cached files'),
          subtitle: const Text(
            'Encrypted documents are always cached encrypted. This seals the '
            'rest as well, under a key kept in this device\'s keychain. '
            'Without it, cached files are protected by the disk encryption '
            'of the device (FileVault, BitLocker, LUKS). Changing this '
            'empties the cache.',
          ),
          onChanged: (on) => _apply(settings.copyWith(encrypted: on)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('webwork-settings-cache-clear'),
              onPressed: widget.controller.clear == null
                  ? null
                  : widget.controller.clearCache,
              icon: const Icon(Icons.delete_sweep_outlined, size: 16),
              label: const Text('Empty the cache'),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
          child: Text(
            'Nothing is lost by emptying it: changes that have not been sent '
            'yet are kept separately.',
            style: theme.textTheme.bodySmall,
          ),
        ),
        if (_persisted == false)
          ListTile(
            key: const Key('webwork-settings-cache-unsaved'),
            dense: true,
            leading: Icon(
              Icons.warning_amber_outlined,
              color: theme.colorScheme.tertiary,
            ),
            title: const Text('Applied, but not saved'),
            subtitle: const Text(
              'The device settings file could not be written. These settings '
              'are in effect now and will reset when the app restarts.',
            ),
          ),
        const Divider(height: 16),
      ],
    );
  }
}
