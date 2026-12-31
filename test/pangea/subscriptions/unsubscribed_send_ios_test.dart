import 'package:flutter/foundation.dart';

import 'unsubscribed_send_cases.dart';

/// No purchase prompt is allowed on iOS here, so Send sends the message.
void main() =>
    defineUnsubscribedSendTest(TargetPlatform.iOS, showsPaywall: false);
