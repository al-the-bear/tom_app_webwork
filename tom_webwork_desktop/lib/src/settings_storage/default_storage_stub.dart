import 'package:tom_core_storage/tom_core_storage.dart';

/// No default off a filesystem: a browser build names the storage its
/// settings container sits on (D3 §1.1), so reaching this is a caller's error.
TomStorage webworkDefaultSettingsStorage() => throw UnsupportedError(
      'This platform has no local filesystem: pass the storage the settings '
      'container sits on.',
    );
