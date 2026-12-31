import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:fluffychat/l10n/l10n.dart';

/// The app's copy in English, there on the first frame. The real delegate
/// loads it over a frame, during which nothing under it is built.
class SyncL10n extends LocalizationsDelegate<L10n> {
  const SyncL10n(this._english);

  final L10n _english;

  /// The delegates for a test's app; await it before the first pump.
  static Future<List<LocalizationsDelegate<dynamic>>> delegates() async => [
    SyncL10n(await L10n.delegate.load(const Locale('en'))),
    ...L10n.localizationsDelegates.where((d) => d.type != L10n),
  ];

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<L10n> load(Locale locale) => SynchronousFuture(_english);

  @override
  bool shouldReload(SyncL10n old) => false;
}
