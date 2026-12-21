import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/pangea/extensions/send_failure_report_extension.dart';
import 'get_test_client.dart';

/// `sendEvent` returns null without the cause, so the reports for a message
/// or reaction that failed to send (CLIENT-EMM, CLIENT-FB6) read the SDK's
/// record of the failure: its type and errcode or status, never its message.
void main() {
  late Client client;
  late Room room;

  setUp(() async {
    client = await getTestClient();
    // FakeMatrixApi refuses sends to any room but its one writable room.
    room = Room(id: '!refusing:fakeServer.notExisting', client: client);
    client.rooms.add(room);
  });
  tearDown(() async {
    await client.dispose();
  });

  Map<String, Object?> reportFor(Object error) {
    room.lastSendEventFailure = (txid: 'txid', error: error);
    return room.sendFailureData('txid');
  }

  test('reports the errcode of a send the homeserver refused', () async {
    final eventId = await room.sendEvent({
      'msgtype': MessageTypes.Text,
      'body': 'hello',
    }, txid: 'refusedtxid');

    expect(eventId, isNull);
    expect(room.sendFailureData('refusedtxid'), {
      'sendError': 'MatrixException',
      'errcode': 'M_UNRECOGNIZED',
    });
  });

  test('reports nothing it cannot tie to this send', () {
    expect(room.sendFailureData('txid'), {'sendError': 'unrecorded'});
    room.lastSendEventFailure = (txid: 'other', error: TimeoutException(''));
    expect(room.sendFailureData('txid'), {'sendError': 'unrecorded'});
    expect(room.sendFailureData(null), {'sendError': 'unrecorded'});
  });

  test('reports the status of an unexpected response', () {
    expect(
      reportFor(
        Exception('http error response (status 502, content-type text/html)'),
      ),
      {'sendError': 'http error response', 'status': 502},
    );
  });

  test('reports a network failure or timeout by type only', () {
    expect(reportFor(http.ClientException('learner text')), {
      'sendError': 'ClientException',
    });
    expect(reportFor(TimeoutException('learner text')), {
      'sendError': 'TimeoutException',
    });
  });

  test('never reports the message of another error', () {
    final report = reportFor(const FormatException('learner text'));
    expect(report.keys, ['sendError']);
    expect(report.values.join(), isNot(contains('learner text')));
  });
}
