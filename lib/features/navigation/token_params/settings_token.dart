import 'package:fluffychat/features/navigation/token_fields.dart';
import 'package:fluffychat/features/navigation/token_params/token_param.dart';

class SettingsTokenParam extends TokenParam {
  /// The discount page; a gift link's code rides this token's field
  /// (subscriptions.instructions.md § Gift link).
  static const String discountPage = 'subscription/discount';
  static const String _selectedPage = 'subscription/selected';

  /// The read-only Managed by page, pushed from Security so back returns to
  /// it; the managing course's room id rides this token's field (managed-accounts.instructions.md).
  static const String managedPage = 'security/managed';

  /// What the Managed by page was called before it moved under Security.
  static const String _legacyManagedPage = 'managed';

  /// The Chats page, which the Audio page replaced (#9791). Old links and
  /// history entries open Audio, where its settings went.
  static const String _legacyChatPage = 'chat';
  static const String _audioPage = 'audio';

  /// Every page the settings panel shows, besides the ignore list, which
  /// carries a user id after its name, and the two pages that need their
  /// field. Keep in step with the switch in `RightPanelSettingsSubpage`.
  static const Set<String> _pages = {
    'learning',
    'style',
    _audioPage,
    'notifications',
    'devices',
    'subscription',
    'subscription/history',
    discountPage,
    'security',
    'security/password',
    'security/3pid',
    'profile',
    'profile/edit',
  };
  static const String _ignoreListPage = 'security/ignorelist';

  /// Whether the panel has a page by this name. A link to a page that does
  /// not exist (one since removed, or mistyped) opens the menu alone, rather
  /// than a second copy of the menu beside it.
  bool get isKnownPage => switch (subpage) {
    // Without its plan or course these pages have nothing to show.
    _selectedPage => planId != null,
    managedPage => roomId != null,
    _ =>
      _pages.contains(subpage) ||
          subpage == _ignoreListPage ||
          subpage.startsWith('$_ignoreListPage/'),
  };

  /// The page without the person it may name: the ignore list opened to block
  /// someone carries their user id.
  String get pageName =>
      subpage.startsWith('$_ignoreListPage/') ? _ignoreListPage : subpage;

  final String subpage;
  final String? planId;

  /// The managing course's room id on [managedPage].
  final String? roomId;

  /// The promo code a gift link carried into [discountPage]. Never part of
  /// the screen name — see `SettingsPagePanelToken.screenName`.
  final String? promoCode;
  const SettingsTokenParam({
    required this.subpage,
    this.planId,
    this.promoCode,
    this.roomId,
  });

  @override
  bool get isPushed => subpage.contains('/');

  @override
  SettingsTokenParam? get poppedParam => isPushed
      ? SettingsTokenParam(
          subpage: subpage.substring(0, subpage.lastIndexOf('/')),
        )
      : null;

  /// The one field a page may carry after its name.
  String? get _field => switch (subpage) {
    _selectedPage => planId,
    discountPage => promoCode,
    managedPage => roomId,
    _ => null,
  };

  @override
  String build() {
    final field = _field;
    if (field == null) return subpage;
    return TokenFields.join([subpage, TokenFields.encode(field)]);
  }

  factory SettingsTokenParam.parse(String param) {
    final chunks = TokenFields.split(param);
    for (final page in const [_selectedPage, discountPage, managedPage]) {
      // The page name is the whole first chunk: `managed-foo` is not `managed`.
      // The page shipped as `managed` before it moved under Security, so old
      // links and history entries still open it.
      if (chunks.first != page &&
          !(page == managedPage && chunks.first == _legacyManagedPage)) {
        continue;
      }
      final field = chunks.length < 2 ? null : TokenFields.decode(chunks[1]);
      return SettingsTokenParam(
        subpage: page,
        planId: page == _selectedPage ? field : null,
        promoCode: page == discountPage ? field : null,
        roomId: page == managedPage ? field : null,
      );
    }
    if (param == _legacyChatPage) {
      return const SettingsTokenParam(subpage: _audioPage);
    }
    return SettingsTokenParam(subpage: param);
  }

  @override
  bool operator ==(Object other) =>
      other is SettingsTokenParam &&
      other.subpage == subpage &&
      other.roomId == roomId;

  @override
  int get hashCode => Object.hashAll([subpage, roomId]);
}
