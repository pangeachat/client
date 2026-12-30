import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/widgets/local_notifications_extension.dart';

/// CLIENT-EV5: Chrome on Android refuses `new Notification(...)`. That refusal
/// is a known browser limit and is not reported; anything else the constructor
/// throws still is. The constructor itself only runs in a browser, so this
/// pins the classification.
void main() {
  test("Chrome on Android's refusal is recognised", () {
    final refusal = Exception(
      "TypeError: Failed to construct 'Notification': Illegal constructor. "
      'Use ServiceWorkerRegistration.showNotification() instead.',
    );
    expect(isNotificationConstructorRefusal(refusal), isTrue);
  });

  test('any other failure is not', () {
    expect(
      isNotificationConstructorRefusal(
        Exception("Failed to construct 'Notification': invalid icon URL"),
      ),
      isFalse,
    );
    expect(isNotificationConstructorRefusal(StateError('boom')), isFalse);
  });
}
