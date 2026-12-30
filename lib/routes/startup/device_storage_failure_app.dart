import 'package:flutter/material.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/authentication/device_storage_exception.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/startup/device_storage_failure_page.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/theme_builder.dart';

/// The whole app while the device's storage stops launch. The main app needs
/// the stored accounts' clients, so this stands in for it, with its theme and
/// languages, until [retry] starts them.
class DeviceStorageFailureApp extends StatelessWidget {
  final DeviceStorageException failure;
  final Future<void> Function(DeviceStorageException failure) retry;

  const DeviceStorageFailureApp({
    super.key,
    required this.failure,
    required this.retry,
  });

  @override
  Widget build(BuildContext context) => ThemeBuilder(
    builder: (context, themeMode, primaryColor) => MaterialApp(
      title: AppSettings.applicationName.value,
      themeMode: themeMode,
      theme: FluffyThemes.buildTheme(context, Brightness.light, primaryColor),
      darkTheme: FluffyThemes.buildTheme(
        context,
        Brightness.dark,
        primaryColor,
      ),
      localizationsDelegates: FluffyChatApp.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: DeviceStorageFailurePage(failure: failure, retry: retry),
    ),
  );
}
