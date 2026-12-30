import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

extension AccountEmailExtension on Client {
  /// This account's email address, read from the homeserver, or null when it
  /// has none.
  Future<String?> get accountEmail async {
    final identifiers = await getAccount3PIDs();
    return identifiers
        ?.firstWhereOrNull(
          (identifier) => identifier.medium == ThirdPartyIdentifierMedium.email,
        )
        ?.address;
  }
}
