/// Structural violations found while reading or writing a container
/// (spec_core_model §8.3).
///
/// Distinct from [StateError] on purpose: a format exception says *the artifact
/// is wrong*, which a UI can report against the file, whereas a state error says
/// *this program is wrong*.
class WebworkFormatException implements Exception {
  final String message;

  /// The container, file or entry the violation was found in, when known.
  final String? location;

  const WebworkFormatException(this.message, {this.location});

  @override
  String toString() => location == null
      ? 'WebworkFormatException: $message'
      : 'WebworkFormatException: $message (in $location)';
}
