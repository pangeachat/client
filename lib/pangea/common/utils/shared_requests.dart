/// Lets callers that ask for the same thing at the same time share one
/// request, so whatever it saves is saved once.
class SharedRequests<T> {
  final Map<String, Future<T>> _running = {};

  /// Joins the request running for [key], or starts [request].
  ///
  /// A request that saves its result without waiting for the save hands the
  /// save to `saving`. Callers get the result at once, and the request stays
  /// shared until the save ends and the saved copy can be found. A failed
  /// request is dropped before its callers hear of it, so they can retry.
  Future<T> run(
    String key,
    Future<T> Function(void Function(Future<void>) saving) request,
  ) {
    final running = _running[key];
    if (running != null) return running;

    Future<void>? save;
    void finish() {
      if (save == null) {
        _running.remove(key);
      } else {
        // Not awaited, and a failed save still surfaces as an uncaught error.
        save!.whenComplete(() => _running.remove(key));
      }
    }

    final shared = request((saving) => save = saving);
    _running[key] = shared;
    // The callers hold [shared] itself, so they still get its error.
    shared.then<void>((_) => finish(), onError: (_, _) => finish());
    return shared;
  }
}
