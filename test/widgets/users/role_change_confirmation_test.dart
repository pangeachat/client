import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/widgets/users/member_actions.dart';

/// admin-dash#584 — making someone a course owner warns that owners can remove
/// admins and make other owners, not the plain admin warning.
void main() {
  late L10n l10n;

  setUpAll(() async {
    l10n = await L10n.delegate.load(const Locale('en'));
  });

  String? confirm(int newPower, int currentPower) => roleChangeConfirmation(
    l10n,
    newPower: newPower,
    currentPower: currentPower,
  );

  test('making an owner shows the owner warning', () {
    expect(
      confirm(
        SpaceConstants.powerLevelOfOwner,
        SpaceConstants.powerLevelOfAdmin,
      ),
      l10n.makeOwnerDescription,
    );
    expect(
      confirm(SpaceConstants.powerLevelOfOwner, 0),
      l10n.makeOwnerDescription,
    );
  });

  test('making an admin shows the admin warning', () {
    expect(
      confirm(SpaceConstants.powerLevelOfAdmin, 0),
      l10n.makeAdminDescription,
    );
  });

  test('demoting an owner shows the remove-owner warning', () {
    expect(
      confirm(
        SpaceConstants.powerLevelOfAdmin,
        SpaceConstants.powerLevelOfOwner,
      ),
      l10n.removeOwnerDescription,
    );
    expect(
      confirm(0, SpaceConstants.powerLevelOfOwner),
      l10n.removeOwnerDescription,
    );
  });

  test('demoting an admin shows the remove-admin warning', () {
    expect(
      confirm(
        SpaceConstants.powerLevelOfModerator,
        SpaceConstants.powerLevelOfAdmin,
      ),
      l10n.removeAdminDescription,
    );
  });

  test('a change below admin asks nothing', () {
    expect(confirm(SpaceConstants.powerLevelOfModerator, 0), isNull);
  });
}
