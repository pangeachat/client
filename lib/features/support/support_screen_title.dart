import 'package:fluffychat/features/navigation/panel_types_enum.dart';
import 'package:fluffychat/features/navigation/token_params/settings_token.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/routes/world/settings_page_enum.dart';

/// The words on the button that opens the screen a support answer is about.
abstract class SupportScreenTitle {
  static const String _world = 'world';

  /// The visible title of the screen product analytics calls [screen]
  /// (`ScreenNames`), or a plain "Open" for a name this version of the app
  /// does not know.
  static String of(String? screen, L10n l10n) {
    if (screen == null) return l10n.open;
    if (screen == _world) return l10n.world;
    final separator = screen.indexOf(':');
    final type = PanelTypesEnum.fromString(
      separator < 0 ? screen : screen.substring(0, separator),
    );
    final page = separator < 0 ? null : screen.substring(separator + 1);
    return switch (type) {
      null => l10n.open,
      PanelTypesEnum.settingspage => SettingsPageEnum.fromParam(
        page == null ? null : SettingsTokenParam.parse(page),
      ).title(l10n),
      PanelTypesEnum.analytics => switch (page) {
        'vocab' => l10n.vocab,
        'grammar' => l10n.grammar,
        'level' => l10n.level,
        'sessions' => CanDoTerm.plural,
        _ => type.displayName(l10n),
      },
      PanelTypesEnum.addcoursepage => switch (page) {
        'browse' => l10n.browsePublicCourses,
        'own' => l10n.startOwn,
        'private' => l10n.joinWithCode,
        _ => type.displayName(l10n),
      },
      _ => type.displayName(l10n),
    };
  }
}
