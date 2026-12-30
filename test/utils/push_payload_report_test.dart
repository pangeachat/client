import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/utils/push_helper.dart';

void main() {
  setUp(ErrorHandler.resetReportedOnceKeysForTest);

  test('additional data that does not parse is reported, and dropped', () {
    final parsed = FluffyChatPushPayload.fromString(
      'client|!room:server|\$event|{not json',
    );

    expect(parsed.roomId, '!room:server');
    expect(parsed.additionalData, isEmpty);
    expect(
      ErrorHandler.reportedOnceKeysForTest,
      contains(FluffyChatPushPayload.payloadAdditionalDataReportKey),
    );
  });

  test('additional data that parses is not reported', () {
    final parsed = FluffyChatPushPayload.fromString(
      FluffyChatPushPayload(
        'client',
        '!room:server',
        '\$event',
        additionalData: {'type': 'course_ping'},
      ).toString(),
    );

    expect(parsed.additionalData, {'type': 'course_ping'});
    expect(ErrorHandler.reportedOnceKeysForTest, isEmpty);
  });
}
