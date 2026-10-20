/// Human-readable part/entry naming: `<headline-slug>--<short-id>`.
///
/// File and entry names embed the section headline so humans can identify
/// sections by name, while references stay UUID-stable — the filename is
/// never the identity.
library;

import 'package:tom_basics/utilities.dart';

/// Canonical section file name inside a bundle:
/// `<headline-slug>--<short-id>.webwork.yaml`.
String webworkSectionFileName(String uuid, String headline) =>
    '${tomSlugify(headline)}--${tomShortId(uuid)}.webwork.yaml';
