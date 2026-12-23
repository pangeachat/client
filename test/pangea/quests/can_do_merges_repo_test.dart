import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:fluffychat/features/quests/repo/can_do_merges_repo.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';

/// Which Can-Dos the CMS says were merged into another (client#10088).
void main() {
  // The merged row names the new one's stable id. Sessions, courses and
  // activities name Can-Dos by row id.
  const rows = [
    {
      'id': 'old-row',
      'merged_into': 'new-stable',
      'res': {'stable_id': 'old-stable'},
    },
    {
      'id': 'new-row',
      'merged_into': null,
      'res': {'stable_id': 'new-stable'},
    },
  ];

  tearDown(CanDoMergesRepo.resetForTest);

  test('a merged Can-Do is read as the row its merge names', () async {
    var reads = 0;
    CanDoMergesRepo.debugReadRows = () async {
      reads++;
      return rows;
    };
    var told = 0;
    void onRead() => told++;
    CanDoMergesRepo.merges.addListener(onRead);
    addTearDown(() => CanDoMergesRepo.merges.removeListener(onRead));

    expect(await CanDoMergesRepo.read(), isTrue);
    expect(await CanDoMergesRepo.read(), isTrue);

    expect(CanDoMergesRepo.merges.value.currentOf('old-row'), 'new-row');
    expect(CanDoMergesRepo.merges.value.currentOf('new-row'), 'new-row');
    expect(reads, 1);
    expect(told, 1);
  });

  test('a read that fails leaves every id as it is, and is tried again '
      'later', () async {
    var fails = true;
    var reads = 0;
    CanDoMergesRepo.debugReadRows = () async {
      reads++;
      return fails ? throw Exception('offline') : rows;
    };
    final start = DateTime.utc(2026, 12, 22);
    CanDoMergesRepo.now = () => start;

    expect(await CanDoMergesRepo.read(), isFalse);
    expect(CanDoMergesRepo.merges.value.currentOf('old-row'), 'old-row');

    fails = false;
    expect(await CanDoMergesRepo.read(), isFalse);
    expect(reads, 1);
    CanDoMergesRepo.now = () => start.add(const Duration(hours: 1));
    expect(await CanDoMergesRepo.read(), isTrue);
    expect(CanDoMergesRepo.merges.value.currentOf('old-row'), 'new-row');
  });

  // The merges leave the CMS once every environment has moved (cms#589), and
  // the stars wait for this read.
  test('a CMS that no longer keeps merges has none to follow', () async {
    CanDoMergesRepo.debugReadRows = () async =>
        throw PangeaHttpException.fromResponse(
          http.Response(
            '{"errors":[{"message":"The following path cannot be queried: '
            'merged_into"}]}',
            400,
            request: http.Request(
              'GET',
              Uri.parse('https://cms.test/cms/api/learning-objectives'),
            ),
          ),
        );

    expect(await CanDoMergesRepo.read(), isTrue);
    expect(CanDoMergesRepo.merges.value.currentOf('old-row'), 'old-row');
  });
}
