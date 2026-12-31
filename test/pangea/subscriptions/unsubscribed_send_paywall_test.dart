import 'package:flutter/foundation.dart';

import 'unsubscribed_send_cases.dart';

/// Where the purchase prompt is allowed, the first Send still shows it.
void main() =>
    defineUnsubscribedSendTest(TargetPlatform.macOS, showsPaywall: true);
