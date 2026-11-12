import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';

/// The desktop hosts' default: the local filesystem (D3 §1.1).
TomStorage webworkDefaultSettingsStorage() => const TomLocalFileSystemStorage();
