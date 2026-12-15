import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_database.dart';
import '../get_test_client.dart';

OneConstructUse _use(String lemma, ConstructUseTypeEnum type) =>
    OneConstructUse(
      useType: type,
      lemma: lemma,
      form: lemma,
      constructType: ConstructTypeEnum.vocab,
      category: 'NOUN',
      xp: type.pointValue,
      metadata: ConstructUseMetaData(
        roomId: '!room:test',
        eventId: r'$event',
        timeStamp: DateTime(2026, 12, 15),
      ),
    );

/// After a message is sent the chat shows how many new words it collected. A
/// flagged word left as written now records a use at 0 XP (#10060), and it is
/// not one of them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a flagged word left as written is not a newly collected word',
    () async {
      final client = await getTestClient();
      addTearDown(client.dispose);
      final sent = [
        _use('perro', ConstructUseTypeEnum.wa),
        _use('gatto', ConstructUseTypeEnum.ignIGC),
      ];
      final service = _Service(client, sent);

      expect(
        await service.getNewConstructCount(sent, ConstructTypeEnum.vocab, 'es'),
        1,
      );
    },
  );
}

/// A store that holds [_stored] and nothing else.
class _Service extends AnalyticsDataService {
  _Service(super.client, this._stored)
    : super(databaseBuilder: (_) => Completer<AnalyticsDatabase>().future) {
    initCompleter.complete();
  }

  final List<OneConstructUse> _stored;

  @override
  Set<ConstructIdentifier> get blockedConstructs => const {};

  @override
  Future<Map<ConstructIdentifier, ConstructUses>> getConstructUses(
    List<ConstructIdentifier> ids,
    String language,
  ) async => {
    for (final id in ids)
      id: ConstructUses(
        constructType: id.type,
        lemma: id.lemma,
        category: id.category,
        uses: [
          for (final use in _stored)
            if (use.identifier == id) use,
        ],
      ),
  };
}
