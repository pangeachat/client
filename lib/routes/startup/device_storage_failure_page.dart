import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/authentication/device_storage_exception.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// What launch shows instead of the signed-out screen while the device's
/// storage stops the stored accounts from starting
/// (session-lifetime.instructions.md). Try again, or coming back to the app
/// after freeing space, runs startup again.
class DeviceStorageFailurePage extends StatefulWidget {
  final DeviceStorageException failure;

  /// Runs startup again. Throws [DeviceStorageException] while the device's
  /// storage still stops it.
  final Future<void> Function(DeviceStorageException failure) retry;

  const DeviceStorageFailurePage({
    super.key,
    required this.failure,
    required this.retry,
  });

  @override
  State<DeviceStorageFailurePage> createState() =>
      _DeviceStorageFailurePageState();
}

class _DeviceStorageFailurePageState extends State<DeviceStorageFailurePage> {
  static const double _iconSize = 48;

  late final ValueNotifier<DeviceStorageException> _failure = ValueNotifier(
    widget.failure,
  );
  final ValueNotifier<bool> _retrying = ValueNotifier(false);
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // On coming back from another app, such as the one that freed space. The
    // app becoming active as the page first shows is no reason to try again.
    _lifecycle = AppLifecycleListener(onShow: _retry);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _failure.dispose();
    _retrying.dispose();
    super.dispose();
  }

  Future<void> _retry() async {
    if (_retrying.value) return;
    _retrying.value = true;
    try {
      await widget.retry(_failure.value);
      // Started. The app replaces this page, which stays busy until then so
      // that nothing starts the accounts a second time.
      return;
    } on DeviceStorageException catch (failure) {
      if (mounted) _failure.value = failure;
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
    if (mounted) _retrying.value = false;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: FluffyThemes.columnWidth,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ValueListenableBuilder(
                    valueListenable: _failure,
                    builder: (context, failure, _) => Semantics(
                      container: true,
                      liveRegion: true,
                      child: Column(
                        children: [
                          Icon(
                            failure.outOfSpace
                                ? Icons.sd_card_alert_outlined
                                : Icons.error_outline,
                            size: _iconSize,
                            color: theme.colorScheme.error,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            failure.outOfSpace
                                ? l10n.deviceOutOfStorageTitle
                                : l10n.deviceStorageFailedTitle,
                            style: theme.textTheme.titleLarge,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            failure.outOfSpace
                                ? l10n.deviceOutOfStorageBody(l10n.tryAgain)
                                : l10n.deviceStorageFailedBody(l10n.tryAgain),
                            style: theme.textTheme.bodyMedium,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  ValueListenableBuilder(
                    valueListenable: _retrying,
                    builder: (context, retrying, _) => FilledButton(
                      onPressed: retrying ? null : _retry,
                      child: retrying
                          ? SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator.adaptive(
                                strokeWidth: 2,
                                semanticsLabel: l10n.loadingPleaseWait,
                              ),
                            )
                          : Text(l10n.tryAgain),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
