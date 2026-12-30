import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/navigation/screen_names.dart';
import 'package:fluffychat/features/support/support_screen_title.dart';
import 'package:fluffychat/l10n/l10n_en.dart';

/// The screens a support answer can open. The choreographer holds a copy of
/// this list (pangeachat/.github#1197): a name or path that changes here has
/// to change there, or the button opens the wrong screen or none.
void main() {
  final screens = <String, (String, String?)>{
    'world': ('/', 'World'),
    'chats': ('/?left=chats', 'Chats'),
    'newprivatechat': ('/?left=newprivatechat', 'New direct message'),
    'archive': ('/?left=archive', 'Archive'),
    'addcourse': ('/?left=addcourse', 'Courses'),
    'addcoursepage:browse': ('/?left=addcoursepage:browse', null),
    'addcoursepage:own': ('/?left=addcoursepage:own', null),
    'addcoursepage:private': ('/?left=addcoursepage:private', null),
    'settings': ('/?right=settings', 'Settings'),
    for (final page in [
      'profile',
      'learning',
      'style',
      'audio',
      'notifications',
      'devices',
      'subscription',
      'subscription/history',
      'subscription/discount',
      'security',
      'security/password',
      'security/3pid',
      'security/ignorelist',
    ])
      'settingspage:$page': (
        '/?right=settings,settingspage:${Uri.encodeComponent(page)}',
        null,
      ),
    'analytics:vocab': ('/?right=analytics:vocab', 'Vocab'),
    'analytics:grammar': ('/?right=analytics:grammar', 'Grammar'),
    'analytics:level': ('/?right=analytics:level', 'Level'),
    'analytics:sessions': ('/?right=analytics:sessions', 'Can-Dos'),
  };

  final l10n = L10nEn();
  for (final MapEntry(key: name, value: (path, title)) in screens.entries) {
    test('$name opens from $path', () {
      expect(PRoutes.isAppPath(path), isTrue);
      expect(ScreenNames.forWorkspace(Uri.parse(path)), name);
      final shown = SupportScreenTitle.of(name, l10n);
      printOnFailure(shown);
      if (title != null) expect(shown, title);
      expect(shown, isNot(l10n.open));
      if (name != 'settings') expect(shown, isNot(l10n.settings));
    });
  }
}
