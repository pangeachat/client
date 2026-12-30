import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/authentication/device_storage_check.dart';
import 'package:fluffychat/pangea/common/utils/self_describing_error.dart';

/// The device's storage stopped a stored account from starting at launch.
/// Launch then shows the storage screen instead of the signed-out screen
/// (session-lifetime.instructions.md).
class DeviceStorageException implements SelfDescribingError {
  final Object error;
  final StackTrace stackTrace;

  /// Decides which text the learner reads.
  final bool outOfSpace;

  /// The accounts whose database may have lost its session. The next try
  /// restores them from their session backup even when their database reads
  /// as signed out.
  final Set<String> clientNamesToRestore;

  const DeviceStorageException(
    this.error,
    this.stackTrace, {
    required this.outOfSpace,
    required this.clientNamesToRestore,
  });

  @override
  Map<String, dynamic> get reportData => {
    ...DeviceStorageCheck.reportDataOf(error),
    'out_of_space': outOfSpace,
    'restore_from_backup': clientNamesToRestore.isNotEmpty,
  };

  @override
  SentryLevel? get reportLevel => null;

  @override
  String toString() =>
      "The device's storage stopped a stored account from starting";
}
