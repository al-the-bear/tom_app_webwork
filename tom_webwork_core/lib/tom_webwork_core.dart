/// Webwork core document model + plaintext YAML bundle serialization.
///
/// This entry point is the **plaintext path**: it must never import
/// `package:kdbx` (GPL-3.0). The KDBX serializer lives behind the separate
/// `package:tom_webwork_core/tom_webwork_kdbx.dart` entry point — that seam is what
/// keeps the plaintext path kdbx-free (strategy §2.1, constraint 4).
library;

export 'src/ai/ai_provider.dart';
export 'src/ai/context_assembler.dart';
export 'src/categories/category_resolver.dart';
export 'src/ical/icalendar.dart';
export 'src/model/appointment.dart';
export 'src/model/collaboration.dart';
export 'src/model/document.dart';
export 'src/model/recurrence.dart';
export 'src/model/ref.dart';
export 'src/model/section.dart';
export 'src/model/slug.dart';
export 'src/model/todo.dart';
export 'src/model/todo_index.dart';
export 'src/model/todo_list.dart';
export 'src/ops/extract.dart';
export 'src/ops/integrate.dart';
export 'src/search/search.dart';
export 'src/search/section_text.dart';
export 'src/storage/document_codec.dart';
export 'src/storage/document_format.dart';
export 'src/storage/document_store.dart';
export 'src/storage/local_storage.dart';
export 'src/storage/recording_medium.dart';
export 'src/storage/storage.dart';
export 'src/storage/token_source.dart';
export 'src/store/bundle_medium.dart';
export 'src/store/bundle_store.dart';
export 'src/store/merge.dart';
export 'src/toc/toc.dart';
export 'src/yaml/section_codec.dart';
export 'src/yaml/yaml_writer.dart';
