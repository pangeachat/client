/// The answer of a loading dialog the user left while its work went on.
class StillLoadingException implements Exception {
  const StillLoadingException();

  @override
  String toString() => 'The loading dialog was left before the work ended';
}
