import 'package:flutter/foundation.dart';

import 'unsubscribed_send_cases.dart';

/// No purchase prompt is allowed on Android here, so Send sends the message.
void main() =>
    defineUnsubscribedSendTest(TargetPlatform.android, showsPaywall: false);
