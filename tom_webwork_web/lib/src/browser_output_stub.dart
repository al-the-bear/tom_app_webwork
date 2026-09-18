/// The off-web half of `browser_output.dart`'s conditional import.
///
/// Reached only where there is no browser: a `flutter test` of this package on
/// the VM. "This process could not" is the accurate answer for both, and it is
/// the same value the browser halves return when the user or the platform
/// refuses, so each caller has one case to handle rather than two.
library;

Future<String?> printHtmlInBrowserImpl(String jobTitle, String html) async =>
    null;

Future<bool> placeBothFlavorsInBrowserImpl({
  required String html,
  required String text,
}) async =>
    false;
