/// A read the app declined to send because the device is offline
/// ([ConnectionStatusController.deviceOffline]): no server could answer it,
/// so waiting out its timeout would only delay the same failure.
///
/// Never reported to Sentry ([ErrorHandler.shouldReport]): the connection
/// banner already tells the user, and an offline device reports nothing
/// (connection-status.instructions.md, "Reporting to the team").
class DeviceOfflineException implements Exception {
  const DeviceOfflineException();

  @override
  String toString() => 'DeviceOfflineException: the device is offline';
}
