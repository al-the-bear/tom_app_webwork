/// Comment ids for tests that name their comments by a short label.
///
/// D11 §1.2 makes a comment `id` a UUID and the codec refuses anything else
/// on read, so a test that writes `'c1'` through a store and reads it back
/// would be testing a file Webwork refuses. [cid] keeps the label readable at
/// the call site and stores a UUID: deterministic (v5), so the same label is
/// the same id in every test and across a store's write and read.
library;

import 'package:uuid/uuid.dart';

String cid(String label) =>
    const Uuid().v5(Namespace.url.value, 'webwork-test-comment:$label');
