/// Whether a **model** answers behind an AI transport — the probe every live
/// AI suite runs before it spends minutes on a real completion (woneprpd111).
///
/// A separate entry point rather than part of the product barrel: it exists
/// for the live suites of `tom_webwork_ai` and `tom_webwork_app`, and a
/// product build has no reason to link it.
library;

export 'src/live_model_probe.dart';
