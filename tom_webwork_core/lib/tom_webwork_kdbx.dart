/// Webwork KDBX container serialization (`.webwork.kdbx`, AuthPass on-disk
/// format via `package:kdbx`, GPL-3.0).
///
/// This is the **only** library entry point that pulls in `kdbx` — importing
/// `package:tom_webwork_core/tom_webwork_core.dart` alone keeps a consumer on the
/// plaintext path, kdbx-free.
library;

export 'package:kdbx/kdbx.dart'
    show
        Credentials,
        KdbxFile,
        KdbxFormat,
        KdbxInvalidKeyException,
        MergeContext,
        ProtectedValue;

export 'src/kdbx/kdbx_collaboration_store.dart';
export 'src/kdbx/kdbx_document_codec.dart';
export 'src/kdbx/kdbx_settings_store.dart';
export 'src/kdbx/kdbx_store.dart';
export 'src/kdbx/kdbx_token_store.dart';
export 'src/kdbx/key_provider.dart';
export 'src/kdbx/settings_container.dart';
export 'src/kdbx/settings_groups.dart';
export 'src/kdbx/uuid_convert.dart';
