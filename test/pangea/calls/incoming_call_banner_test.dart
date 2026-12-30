import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/calls/call_notification.dart';
import 'package:fluffychat/routes/chat/calls/call_session.dart' as call_ui;
import 'package:fluffychat/routes/chat/calls/incoming_call_banner.dart';
import 'package:fluffychat/routes/chat/calls/ios_call_screen.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';

import 'package:fluffychat/routes/chat/calls/call_service.dart'
    show RejoinOffer;

/// Skips `initMatrix()` — push, notification listeners and the Pangea
/// controller are all irrelevant here and none of them stand up under
/// `flutter test`. The banner only wants `Matrix.of(context).callService`.
class _TestMatrixState extends MatrixState {
  @override
  // ignore: must_call_super
  void initState() {}

  /// Answering starts a stand-in for the call, which tests can fail.
  @override
  void answerRing(IncomingCallNotification ring) =>
      activeCall.value = _AnsweredCall(ring.event);
}

/// The call an answer starts, reduced to what the ring prompt reads of it.
class _AnsweredCall extends ChangeNotifier implements call_ui.CallSession {
  _AnsweredCall(this._ring);

  final Event _ring;
  bool _failed = false;

  void fail() {
    _failed = true;
    notifyListeners();
  }

  @override
  bool get isFailed => _failed;

  bool ended = false;
  final _released = Completer<void>();

  void releaseMedia() => _released.complete();

  @override
  void endCall() => ended = true;

  @override
  Future<void> get mediaReleased => _released.future;

  @override
  String? get notificationEventId => _ring.eventId;

  @override
  Room get room => _ring.room;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Stands in for the iOS call screen: rings are fed in through [receive], and
/// what the app asks of the call screen is recorded.
class _FakeCallScreen extends IosCallScreen {
  _FakeCallScreen() : super.forTesting();

  /// `uuid:reason` for each call the app took off the call screen.
  final ended = <String>[];

  @override
  Future<void> listen() async {}

  @override
  Future<void> end(String uuid, CallScreenEndReason reason) async =>
      ended.add('$uuid:${reason.name}');

  @override
  Future<void> setVideo(String uuid, bool video) async {}

  final audio = <String>[];

  @override
  Future<void> takeAudioSession() async => audio.add('take');

  @override
  Future<void> returnAudioSession() async => audio.add('return');

  bool microphone = true;
  final toldMicrophoneOff = <String>[];

  @override
  Future<bool> microphoneAllowed() async => microphone;

  @override
  Future<void> tellMicrophoneOff(
    L10n l10n, {
    required String account,
    required String roomId,
    required String eventId,
  }) async => toldMicrophoneOff.add(eventId);
}

class _TestMatrix extends Matrix {
  const _TestMatrix({
    required super.clients,
    required super.store,
    required super.child,
  });

  @override
  MatrixState createState() => _TestMatrixState();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const me = '@test:fakeServer.notExisting';
  const caller = '@friend:fakeServer.notExisting';
  const roomId = '!call:fakeServer.notExisting';

  late Client client;
  late SharedPreferences store;

  setUpAll(() async {
    // Avatar reads BotName.byEnvironment, which needs GetStorage and dotenv.
    final tempDir = await Directory.systemTemp.createTemp('call_banner');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {
        'BOT_NAME': 'pangeabot',
        'SYNAPSE_URL': 'https://fakeServer.notExisting',
      },
    );
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    MatrixState.pangeaController = FakePangeaController();
  });

  setUp(() async {
    client = await getTestClient();
  });

  tearDown(() async {
    await client.dispose();
  });

  /// A direct chat, because only a direct chat rings.
  Room directChat() {
    final room = Room(id: roomId, client: client, membership: Membership.join);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        caller: [roomId],
      },
    );
    return room;
  }

  /// Built by the sender's own serialiser, so this cannot drift from the shape
  /// a real ring actually has.
  Event ring(Room room, {String id = '\$ring', Duration age = Duration.zero}) =>
      Event(
        type: PangeaEventTypes.callNotification,
        content: const CallNotification(
          membershipEventId: '\$membership',
          senderDeviceId: 'CALLERDEVICE',
          video: false,
        ).toContent(DateTime.now().subtract(age)),
        senderId: caller,
        eventId: id,
        originServerTs: DateTime.now().subtract(age),
        room: room,
      );

  /// A decline sent by THIS account — from another of its devices, which is
  /// what answering on a second phone looks like from here.
  Event ownDecline(Room room, {String refersTo = '\$ring'}) => Event(
    type: PangeaEventTypes.callDecline,
    content: {
      'm.relates_to': {'rel_type': 'm.reference', 'event_id': refersTo},
    },
    senderId: me,
    eventId: '\$decline',
    originServerTs: DateTime.now(),
    room: room,
  );

  /// Writes the caller's call membership into room state, or empties it.
  ///
  /// Emptying is exactly what a caller who gives up does: there is no explicit
  /// cancel event, only the membership going away.
  void callerMembership(
    Room room, {
    required bool present,
    String id = r'$mem',
    DateTime? at,
  }) {
    room.setState(
      Event(
        type: EventTypes.GroupCallMember,
        content: {
          'memberships': present
              ? [
                  {'call_id': 'call-id', 'device_id': 'CALLERDEVICE'},
                ]
              : <Map<String, dynamic>>[],
        },
        senderId: caller,
        eventId: id,
        originServerTs: at ?? DateTime.now(),
        room: room,
        stateKey: caller,
      ),
    );
  }

  /// Pumped twice: the banner subscribes in a post-frame callback, so nothing
  /// sent before that frame has run would reach it.
  Future<void> pumpBanner(
    WidgetTester tester, {
    IosCallScreen? callScreen,
  }) async {
    await tester.pumpWidget(
      _TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: IncomingCallBanner(
              callScreenOverride: callScreen,
              child: const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // Switching accounts must leave NOTHING listening to the account the
  // learner walked away from. The ring's own watchers -- its lifetime timer,
  // "has the caller given up", "did another of my devices answer" -- are
  // subscriptions on the OLD account's service, and `_listen` used to cancel
  // the account-level ones by hand and miss those. One teardown, used by
  // every path that puts a ring away, is what stops that drifting again.
  test('an account switch tears the old ring down through _dismiss', () {
    final source = File(
      'lib/routes/chat/calls/incoming_call_banner.dart',
    ).readAsStringSync();
    final start = source.indexOf('void _listen() {');
    expect(start, greaterThan(-1), reason: '_listen must still exist');
    final body = source.substring(start, source.indexOf('\n  }', start));
    expect(
      body.contains('_dismiss();'),
      isTrue,
      reason: 'the switch goes through the one teardown',
    );
    for (final hand in [
      '_stillRinging?.cancel()',
      '_siblingAnswered?.cancel()',
    ]) {
      expect(
        body.contains(hand),
        isFalse,
        reason: 'a second, hand-rolled teardown is how one gets forgotten',
      );
    }
  });

  group('a caller who hangs up and tries again', () {
    testWidgets('gets the prompt pointed at the new call', (tester) async {
      final room = directChat();
      await pumpBanner(tester);

      client.onTimelineEvent.add(ring(room));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('\$ring')), findsOneWidget);

      // The redial. A card still pointing at the first ring answers a call that
      // is already over, and declines it to a caller no longer listening for
      // that one.
      client.onTimelineEvent.add(ring(room, id: '\$redial'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('\$redial')), findsOneWidget);
      expect(find.byKey(const ValueKey('\$ring')), findsNothing);
    });
  });

  group('two rings for one room, replayed out of order', () {
    // The startup replay hands rings over newest-first, so the OLDER one
    // arrives second. Letting any same-room ring replace the one on screen
    // meant a cancelled first attempt overwrote the live redial, and the
    // learner then answered a call that was already over -- the wrong
    // notification id, pointed at a membership nobody holds.
    testWidgets('the older one cannot take the screen', (tester) async {
      final room = directChat();
      await pumpBanner(tester);

      client.onTimelineEvent.add(ring(room, id: '\$redial'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('\$redial')), findsOneWidget);

      client.onTimelineEvent.add(
        ring(room, id: '\$stale', age: const Duration(seconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('\$redial')),
        findsOneWidget,
        reason: 'the live redial keeps the screen',
      );
      expect(find.byKey(const ValueKey('\$stale')), findsNothing);
    });
  });

  group('a call answered on another device', () {
    testWidgets('stops this one offering to answer it', (tester) async {
      final room = directChat();
      await pumpBanner(tester);

      client.onTimelineEvent.add(ring(room));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('\$ring')),
        findsOneWidget,
        reason: 'the prompt is up before anything turns the call down',
      );

      // Turned down on another of this account's phones. The caller is already
      // tearing the call down, so going on offering Answer here offers
      // something that no longer exists.
      client.onTimelineEvent.add(ownDecline(room));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('\$ring')), findsNothing);
    });

    testWidgets('and a ring still in flight cannot put it back', (
      tester,
    ) async {
      final room = directChat();
      await pumpBanner(tester);

      client.onTimelineEvent.add(ownDecline(room));
      await tester.pumpAndSettle();
      // The same ring arriving late — a decline can beat its own notification
      // through the timeline on a second device.
      client.onTimelineEvent.add(ring(room));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('\$ring')), findsNothing);
    });
  });
  group('a caller who gives up before anyone answers', () {
    testWidgets('takes the prompt away with them', (tester) async {
      // Cancelling an unanswered call sends nothing that says so. Without
      // watching the membership, the prompt rang on for the rest of its
      // lifetime and answering it joined a call already walked out of.
      final room = directChat();
      callerMembership(room, present: true);
      await pumpBanner(tester);

      client.onTimelineEvent.add(ring(room));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey(r'$ring')), findsOneWidget);

      callerMembership(room, present: false, id: r'$mem2');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey(r'$ring')),
        findsNothing,
        reason: 'the caller is gone, so there is nothing left to answer',
      );
    });

    testWidgets('but a membership never seen present does not silence it', (
      tester,
    ) async {
      // Room state may not have synced when a ring lands. Treating "not there
      // yet" as "gone" would silence real calls -- the failure that matters
      // most -- so absence only counts after presence was actually observed.
      final room = directChat();
      await pumpBanner(tester);

      client.onTimelineEvent.add(ring(room));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey(r'$ring')), findsOneWidget);

      callerMembership(room, present: false);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey(r'$ring')),
        findsOneWidget,
        reason: 'never seen present, so this proves nothing about the caller',
      );
    });
  });

  group('mounted where the app really mounts it', () {
    /// Production puts this banner in MaterialApp's BUILDER, above the
    /// router's Navigator -- so nothing inside it has an Overlay ancestor.
    /// Every earlier test pumped it under a Scaffold, which does have one,
    /// and that difference hid a crash that reached a real phone: a Tooltip
    /// in the return card threw "No Overlay widget found", the whole banner
    /// subtree failed, and because the RING card lives in the same Stack, an
    /// incoming call could not be answered at all.
    Future<MatrixState> pumpAsProduction(WidgetTester tester) async {
      await tester.pumpWidget(
        _TestMatrix(
          clients: [client],
          store: store,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (context, child) =>
                IncomingCallBanner(child: child ?? const SizedBox.shrink()),
            home: const Scaffold(body: SizedBox.shrink()),
          ),
        ),
      );
      // Twice: the banner subscribes in a post-frame callback, so a ring
      // sent before that frame has run reaches nobody.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      return tester.state<MatrixState>(find.byType(_TestMatrix));
    }

    /// The three rules this banner keeps relearning, asserted on the real
    /// widget tree rather than trusted to review.
    ///
    /// On the CanvasKit web renderer a Material carrying elevation or a clip
    /// repaints its whole region as an opaque grey rectangle whenever a child
    /// changes -- and a hover is a child changing; a Tooltip brings an
    /// overlay that does the same, and up here it has no Overlay to live in
    /// at all. Every grey-box report against this banner (quick replies, the
    /// answer controls, and now the return offer) has been one of these.
    void expectNoGreyBoxRisk(WidgetTester tester, Finder scope) {
      expect(
        find.descendant(of: scope, matching: find.byType(Tooltip)),
        findsNothing,
        reason: 'a Tooltip paints grey on hover, and has no Overlay here',
      );
      expect(
        find.descendant(of: scope, matching: find.byType(AnimatedSize)),
        findsNothing,
        reason: 'its clip repaints grey on any hover',
      );
      final materials = tester
          .widgetList<Material>(
            find.descendant(of: scope, matching: find.byType(Material)),
          )
          .toList();
      // The convention itself, because the states that go grey are not
      // reachable in a widget test: Material's own buttons animate elevation
      // and manage a clip on hover, and every grey-box report against this
      // banner has come from one of them. The banner builds flat controls
      // instead -- a plain Material with an InkWell -- so their ABSENCE is
      // the thing worth asserting.
      // Named precisely: these carry the elevation (and IconButton the ink
      // clip and a tooltip slot) that the grey box comes from. TextButton is
      // deliberately absent -- it brings neither, and the quick replies have
      // shipped on it since the earlier grey was fixed by removing the
      // clipped, elevated Material around them.
      for (final forbidden in [
        find.byType(FilledButton),
        find.byType(ElevatedButton),
        find.byType(IconButton),
      ]) {
        expect(
          find.descendant(of: scope, matching: forbidden),
          findsNothing,
          reason:
              'Material buttons animate elevation and a clip on hover, which '
              'is the grey box; build the control flat, as _FlatAction and '
              '_CircleAction do',
        );
      }
      for (final m in materials) {
        // ELEVATION is the trigger, and elevation WITH a clip is the reported
        // failure verbatim: "a clipped, elevated Material repaints its whole
        // clip region as an opaque grey rectangle". A plain clip with no
        // elevation is just a rounded avatar and has never gone grey, so the
        // rule stays on the thing that actually breaks.
        expect(
          m.elevation,
          0.0,
          reason:
              'an elevated Material repaints its region grey on hover; '
              'clipBehavior=${m.clipBehavior}',
        );
      }
    }

    testWidgets('the return card offers a way OUT, not just a way back', (
      tester,
    ) async {
      // Dismissing used to only hide the banner, leaving our membership
      // standing while the other person watched their reconnecting window
      // run down for someone who had already decided not to return.
      final room = directChat();
      final state = await pumpAsProduction(tester);
      state.rejoinOffer.value = RejoinOffer(
        room: room,
        membershipEventId: r'$anchor',
        since: DateTime.now(),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.descendant(
          of: find.byKey(const ValueKey(r'$anchor')),
          matching: find.byIcon(Icons.call_end),
        ),
        findsOneWidget,
        reason: 'saying no is an answer, and it has to be reachable',
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey(r'$anchor')),
          matching: find.byIcon(Icons.call),
        ),
        findsOneWidget,
        reason: 'and so is coming back',
      );
    });

    testWidgets('the return card risks no grey box', (tester) async {
      final room = directChat();
      final state = await pumpAsProduction(tester);
      state.rejoinOffer.value = RejoinOffer(
        room: room,
        membershipEventId: r'$anchor',
        since: DateTime.now(),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expectNoGreyBoxRisk(tester, find.byKey(const ValueKey(r'$anchor')));
    });

    testWidgets('the ring card risks no grey box either', (tester) async {
      final room = directChat();
      await pumpAsProduction(tester);
      client.onTimelineEvent.add(ring(room));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expectNoGreyBoxRisk(tester, find.byKey(const ValueKey(r'$ring')));
    });

    testWidgets('hovering the return card changes nothing structural', (
      tester,
    ) async {
      // The report was "I hovered and the grey thing came up". A widget test
      // cannot see the renderer's grey, but it CAN prove the hover produces
      // no exception and no new elevated or clipped Material -- which is what
      // the grey actually is.
      final room = directChat();
      final state = await pumpAsProduction(tester);
      state.rejoinOffer.value = RejoinOffer(
        room: room,
        membershipEventId: r'$anchor',
        since: DateTime.now(),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      for (final target in [
        find.byIcon(Icons.call),
        find.byIcon(Icons.close),
        find.byKey(const ValueKey(r'$anchor')),
      ]) {
        if (target.evaluate().isEmpty) continue;
        await gesture.moveTo(tester.getCenter(target));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(tester.takeException(), isNull);
        expectNoGreyBoxRisk(tester, find.byKey(const ValueKey(r'$anchor')));
      }
    });

    testWidgets('the return offer renders with no Overlay in scope', (
      tester,
    ) async {
      final room = directChat();
      final state = await pumpAsProduction(tester);

      state.rejoinOffer.value = RejoinOffer(
        room: room,
        membershipEventId: r'$anchor',
        since: DateTime.now(),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        tester.takeException(),
        isNull,
        reason:
            'anything that needs an Overlay takes the whole banner down, '
            'including the ring card beside it',
      );
      expect(find.byKey(const ValueKey(r'$anchor')), findsOneWidget);
    });

    testWidgets('a ring renders with no Overlay in scope', (tester) async {
      final room = directChat();
      await pumpAsProduction(tester);

      client.onTimelineEvent.add(ring(room));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey(r'$ring')), findsOneWidget);
    });
  });

  // On iOS the call screen is the ring, open app or not, and the prompt
  // stands aside for it -- while still deciding and watching the ring exactly
  // as it does any other (voice-video-calls.instructions.md, "Ringing when the
  // app is closed").
  group('a ring on the iOS call screen', () {
    /// A direct chat the account holds, whose ring the server returns when the
    /// call screen's push names it.
    Room heldChat({Duration age = Duration.zero}) {
      final room = directChat();
      client.rooms.add(room);
      final json = ring(room, age: age).toJson();
      final api = FakeMatrixApi.currentApi!.api['GET']!;
      for (final path in [
        '/client/v3/rooms/$roomId/event/\$ring',
        '/client/v3/rooms/${Uri.encodeComponent(roomId)}/event/'
            '${Uri.encodeComponent('\$ring')}',
      ]) {
        api[path] = (_) => json;
      }
      return room;
    }

    /// The ring is read through the account: its database, which takes real
    /// time, and the fake server, which answers on a fake-clock timer.
    Future<void> settleRead(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
    }

    Future<void> showOnCallScreen(
      WidgetTester tester,
      _FakeCallScreen screen,
    ) async {
      await tester.runAsync(
        () => screen.receive(
          MethodCall('incoming', {
            'uuid': 'CALL-1',
            'roomId': roomId,
            'eventId': '\$ring',
            'account': client.clientName,
          }),
        ),
      );
      await settleRead(tester);
    }

    testWidgets('shows no card of its own', (tester) async {
      final room = heldChat();
      callerMembership(room, present: true);
      final screen = _FakeCallScreen();
      await pumpBanner(tester, callScreen: screen);

      await showOnCallScreen(tester, screen);
      expect(find.byKey(const ValueKey(r'$ring')), findsNothing);
      expect(screen.ended, isEmpty, reason: 'the ring is live, so it stays');
    });

    testWidgets('leaves the call screen when the caller gives up', (
      tester,
    ) async {
      final room = heldChat();
      callerMembership(room, present: true);
      final screen = _FakeCallScreen();
      await pumpBanner(tester, callScreen: screen);
      await showOnCallScreen(tester, screen);

      callerMembership(room, present: false, id: r'$mem2');
      await tester.pumpAndSettle();
      expect(screen.ended, ['CALL-1:remoteEnded']);
    });

    // A phone not in the app has its sync off, and the caller hanging up
    // reaches this device only through sync: the ring went on until its
    // lifetime ran out, long after the missed-call notification (#9558).
    testWidgets('keeps the account syncing until the ring is over', (
      tester,
    ) async {
      final room = heldChat();
      callerMembership(room, present: true);
      final screen = _FakeCallScreen();
      await pumpBanner(tester, callScreen: screen);
      final matrix = tester.state<MatrixState>(find.byType(_TestMatrix));
      expect(matrix.syncKeptForRing, isEmpty);

      await showOnCallScreen(tester, screen);
      expect(matrix.syncKeptForRing, {client});

      callerMembership(room, present: false, id: r'$mem2');
      await tester.pumpAndSettle();
      expect(matrix.syncKeptForRing, isEmpty);
    });

    testWidgets('lets the account stop syncing if the prompt goes away', (
      tester,
    ) async {
      final room = heldChat();
      callerMembership(room, present: true);
      final screen = _FakeCallScreen();
      await pumpBanner(tester, callScreen: screen);
      final matrix = tester.state<MatrixState>(find.byType(_TestMatrix));
      await showOnCallScreen(tester, screen);
      expect(matrix.syncKeptForRing, {client});

      await tester.pumpWidget(
        _TestMatrix(
          clients: [client],
          store: store,
          child: const SizedBox.shrink(),
        ),
      );
      expect(matrix.syncKeptForRing, isEmpty);
    });

    test('a ring keeps a background app syncing, and only a ring does', () {
      bool syncs(AppLifecycleState? state, {required bool ringing}) =>
          MatrixState.syncsIn(state, ringing: ringing);
      expect(syncs(AppLifecycleState.paused, ringing: true), isTrue);
      expect(syncs(AppLifecycleState.inactive, ringing: true), isTrue);
      expect(syncs(AppLifecycleState.paused, ringing: false), isFalse);
      expect(syncs(AppLifecycleState.inactive, ringing: false), isFalse);
      expect(syncs(AppLifecycleState.resumed, ringing: false), isTrue);
      expect(syncs(null, ringing: false), isTrue);
    });

    // A closed app woken by the push has not synced: it still holds the
    // caller's last call, ended. That must not read as this call being over.
    testWidgets('stays up over the caller\'s last call, still unsynced', (
      tester,
    ) async {
      final room = heldChat();
      callerMembership(room, present: false);
      final screen = _FakeCallScreen();
      await pumpBanner(tester, callScreen: screen);

      await showOnCallScreen(tester, screen);
      expect(screen.ended, isEmpty);
    });

    // The push woke an app last synced during the caller's previous call. The
    // end of that call arrives as it catches up, after the ring.
    testWidgets('stays up as the caller\'s last call ends late', (
      tester,
    ) async {
      final room = heldChat();
      callerMembership(room, present: true);
      final screen = _FakeCallScreen();
      await pumpBanner(tester, callScreen: screen);
      await showOnCallScreen(tester, screen);

      callerMembership(
        room,
        present: false,
        id: r'$mem2',
        at: DateTime.now().subtract(const Duration(seconds: 30)),
      );
      await tester.pumpAndSettle();
      expect(screen.ended, isEmpty);
    });

    testWidgets('a ring already over is taken off at once', (tester) async {
      heldChat(age: const Duration(minutes: 2));
      final screen = _FakeCallScreen();
      await pumpBanner(tester, callScreen: screen);

      await showOnCallScreen(tester, screen);
      expect(screen.ended, ['CALL-1:unanswered']);
    });

    // On a locked phone the app's failure screen is out of sight, so a call
    // screen left up would show a call nobody is in -- while the caller rings
    // on to a missed call.
    testWidgets('a call answered there that fails takes it off', (
      tester,
    ) async {
      final room = heldChat();
      callerMembership(room, present: true);
      final screen = _FakeCallScreen();
      await pumpBanner(tester, callScreen: screen);
      await showOnCallScreen(tester, screen);

      await tester.runAsync(
        () => screen.receive(
          MethodCall('answer', {
            'uuid': 'CALL-1',
            'roomId': roomId,
            'eventId': '\$ring',
            'account': client.clientName,
          }),
        ),
      );
      await tester.pump();
      expect(screen.ended, isEmpty, reason: 'the call is coming up');

      final state = tester.state<MatrixState>(find.byType(_TestMatrix));
      (state.activeCall.value! as _AnsweredCall).fail();
      await tester.pump();
      expect(screen.ended, ['CALL-1:failed']);
      expect(
        screen.toldMicrophoneOff,
        isEmpty,
        reason: 'the microphone was allowed, so it is not why',
      );
    });

    testWidgets('a call answered there with the microphone off says so', (
      tester,
    ) async {
      final room = heldChat();
      callerMembership(room, present: true);
      final screen = _FakeCallScreen()..microphone = false;
      await pumpBanner(tester, callScreen: screen);
      await showOnCallScreen(tester, screen);
      await tester.runAsync(
        () => screen.receive(
          MethodCall('answer', {
            'uuid': 'CALL-1',
            'roomId': roomId,
            'eventId': '\$ring',
            'account': client.clientName,
          }),
        ),
      );
      await tester.pump();

      final state = tester.state<MatrixState>(find.byType(_TestMatrix));
      (state.activeCall.value! as _AnsweredCall).fail();
      await tester.pump();
      expect(screen.ended, ['CALL-1:failed']);
      expect(screen.toldMicrophoneOff, [r'$ring']);
    });

    MethodCall answerWithoutMicrophone() =>
        MethodCall('answerWithoutMicrophone', {
          'uuid': 'CALL-1',
          'roomId': roomId,
          'eventId': '\$ring',
          'account': client.clientName,
        });

    bool declineSent() => FakeMatrixApi.calledEndpoints.keys.any(
      (k) => k.contains('/send/${PangeaEventTypes.callDecline}/'),
    );

    // iOS asks for the microphone at its first use and cannot ask with the
    // app out of sight, so the call screen refuses an answer made before any
    // ask. The learner is told how to allow it, and the ring stays up in the
    // app so they can still answer once they have.
    testWidgets('an answer refused for the microphone keeps the ring', (
      tester,
    ) async {
      final room = heldChat();
      callerMembership(room, present: true);
      final screen = _FakeCallScreen();
      await pumpBanner(tester, callScreen: screen);
      await showOnCallScreen(tester, screen);
      final matrix = tester.state<MatrixState>(find.byType(_TestMatrix));
      expect(find.byKey(const ValueKey(r'$ring')), findsNothing);

      await tester.runAsync(() => screen.receive(answerWithoutMicrophone()));
      await tester.pumpAndSettle();

      expect(screen.toldMicrophoneOff, [r'$ring']);
      expect(find.byKey(const ValueKey(r'$ring')), findsOneWidget);
      expect(matrix.activeCall.value, isNull, reason: 'no call was started');
      expect(screen.audio, isEmpty);
      expect(screen.ended, isEmpty, reason: 'the call screen already ended it');
      expect(matrix.syncKeptForRing, isEmpty);
      expect(declineSent(), isFalse, reason: 'the learner did not decline');
    });

    testWidgets('an answer refused while the ring is read keeps the ring', (
      tester,
    ) async {
      final room = heldChat();
      callerMembership(room, present: true);
      final screen = _FakeCallScreen();
      await pumpBanner(tester, callScreen: screen);

      await tester.runAsync(() async {
        // In one turn, so the refusal lands before the ring is read.
        unawaited(
          screen.receive(
            MethodCall('incoming', {
              'uuid': 'CALL-1',
              'roomId': roomId,
              'eventId': '\$ring',
              'account': client.clientName,
            }),
          ),
        );
        await screen.receive(answerWithoutMicrophone());
      });
      await settleRead(tester);

      expect(screen.toldMicrophoneOff, [r'$ring']);
      expect(find.byKey(const ValueKey(r'$ring')), findsOneWidget);
      final matrix = tester.state<MatrixState>(find.byType(_TestMatrix));
      expect(matrix.activeCall.value, isNull);
      expect(screen.ended, isEmpty);
      expect(matrix.syncKeptForRing, isEmpty);
      expect(declineSent(), isFalse);
    });

    // Sync can put the ring up in the app before the call screen's own read
    // is done; the refusal must still outlast that read.
    testWidgets('an answer refused after sync put the ring up keeps it', (
      tester,
    ) async {
      final room = heldChat();
      callerMembership(room, present: true);
      final screen = _FakeCallScreen();
      await pumpBanner(tester, callScreen: screen);
      await tester.runAsync(() async {
        unawaited(
          screen.receive(
            MethodCall('incoming', {
              'uuid': 'CALL-1',
              'roomId': roomId,
              'eventId': '\$ring',
              'account': client.clientName,
            }),
          ),
        );
      });
      client.onTimelineEvent.add(ring(room));
      await tester.pump();
      await tester.runAsync(() => screen.receive(answerWithoutMicrophone()));
      await settleRead(tester);
      await tester.pumpAndSettle();

      expect(screen.toldMicrophoneOff, [r'$ring']);
      expect(find.byKey(const ValueKey(r'$ring')), findsOneWidget);

      callerMembership(room, present: false, id: r'$mem2');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey(r'$ring')), findsNothing);
      expect(screen.ended, isEmpty, reason: 'the call screen already ended it');
    });

    // iOS turns the session off the moment the learner hangs up. LiveKit
    // touching it then, with the call still running, crashed WebRTC.
    testWidgets('a call answered there leaves the audio session to it', (
      tester,
    ) async {
      final room = heldChat();
      callerMembership(room, present: true);
      final screen = _FakeCallScreen();
      await pumpBanner(tester, callScreen: screen);
      await showOnCallScreen(tester, screen);
      await tester.runAsync(
        () => screen.receive(
          MethodCall('answer', {
            'uuid': 'CALL-1',
            'roomId': roomId,
            'eventId': '\$ring',
            'account': client.clientName,
          }),
        ),
      );
      await tester.pump();
      expect(screen.audio, ['take']);

      await tester.runAsync(
        () => screen.receive(
          const MethodCall('end', {
            'uuid': 'CALL-1',
            'roomId': roomId,
            'eventId': '\$ring',
            'answered': true,
          }),
        ),
      );
      await tester.pump();
      final state = tester.state<MatrixState>(find.byType(_TestMatrix));
      final call = state.activeCall.value! as _AnsweredCall;
      expect(call.ended, isTrue);
      expect(screen.audio, ['take'], reason: 'the call still has its media');

      call.releaseMedia();
      await tester.pump();
      expect(screen.audio, ['take', 'return']);
    });

    testWidgets('declining there tells the caller', (tester) async {
      final room = heldChat();
      callerMembership(room, present: true);
      final screen = _FakeCallScreen();
      await pumpBanner(tester, callScreen: screen);
      await showOnCallScreen(tester, screen);

      await tester.runAsync(
        () => screen.receive(
          const MethodCall('end', {
            'uuid': 'CALL-1',
            'roomId': roomId,
            'eventId': '\$ring',
            'answered': false,
          }),
        ),
      );
      await settleRead(tester);
      expect(
        FakeMatrixApi.calledEndpoints.keys.any(
          (k) => k.contains('/send/${PangeaEventTypes.callDecline}/'),
        ),
        isTrue,
      );
      expect(
        screen.ended,
        isEmpty,
        reason: 'the learner already took it off the call screen',
      );
    });

    // The call screen goes up from the push alone, so the learner can act on
    // it before the ring has been read.
    group('acted on while the ring is still being read', () {
      Future<void> send(
        WidgetTester tester,
        _FakeCallScreen screen,
        String m, {
        bool answered = false,
      }) => tester.runAsync(
        () => screen.receive(
          MethodCall(m, {
            'uuid': 'CALL-1',
            'roomId': roomId,
            'eventId': '\$ring',
            'account': client.clientName,
            'answered': answered,
          }),
        ),
      );

      bool declined() => FakeMatrixApi.calledEndpoints.keys.any(
        (k) => k.contains('/send/${PangeaEventTypes.callDecline}/'),
      );

      testWidgets('answered, then hung up: no call, and the caller is told', (
        tester,
      ) async {
        final room = heldChat();
        callerMembership(room, present: true);
        final screen = _FakeCallScreen();
        await pumpBanner(tester, callScreen: screen);

        await send(tester, screen, 'incoming');
        await send(tester, screen, 'answer');
        await send(tester, screen, 'end', answered: true);
        expect(screen.audio, [
          'return',
        ], reason: 'the answer took the audio engine for no call');
        await settleRead(tester);

        final state = tester.state<MatrixState>(find.byType(_TestMatrix));
        expect(state.activeCall.value, isNull, reason: 'they hung up');
        expect(declined(), isTrue);
      });

      testWidgets('answered, and the read finishes: the call starts', (
        tester,
      ) async {
        final room = heldChat();
        callerMembership(room, present: true);
        final screen = _FakeCallScreen();
        await pumpBanner(tester, callScreen: screen);

        await send(tester, screen, 'incoming');
        await send(tester, screen, 'answer');
        await settleRead(tester);

        final state = tester.state<MatrixState>(find.byType(_TestMatrix));
        expect(state.activeCall.value, isNotNull);
        expect(screen.audio, ['take']);
        expect(declined(), isFalse);
      });

      testWidgets('answered, and the ring is already over: audio goes back', (
        tester,
      ) async {
        heldChat(age: const Duration(minutes: 2));
        final screen = _FakeCallScreen();
        await pumpBanner(tester, callScreen: screen);

        await send(tester, screen, 'incoming');
        await send(tester, screen, 'answer');
        await settleRead(tester);

        expect(screen.ended, ['CALL-1:unanswered']);
        expect(screen.audio, ['return']);
      });

      testWidgets('answered, and the ring cannot be found: audio goes back', (
        tester,
      ) async {
        // Held, but the server has no such ring: the read fails.
        client.rooms.add(directChat());
        final screen = _FakeCallScreen();
        await pumpBanner(tester, callScreen: screen);

        await send(tester, screen, 'incoming');
        await send(tester, screen, 'answer');
        await settleRead(tester);

        expect(screen.ended, ['CALL-1:failed']);
        expect(screen.audio, ['return']);
      });

      testWidgets('but not while another call is live', (tester) async {
        final room = heldChat(age: const Duration(minutes: 2));
        final screen = _FakeCallScreen();
        await pumpBanner(tester, callScreen: screen);
        final state = tester.state<MatrixState>(find.byType(_TestMatrix));
        state.activeCall.value = _AnsweredCall(ring(room, id: r'$other'));

        await send(tester, screen, 'incoming');
        await send(tester, screen, 'answer');
        await settleRead(tester);

        expect(screen.ended, ['CALL-1:unanswered']);
        expect(screen.audio, isEmpty, reason: 'the live call still uses it');
      });
    });

    // The app ends the call screen as the caller gives up, and the learner's
    // answer can cross that on its way back.
    group('answered just after the ring went away', () {
      testWidgets('starts no call and gives the audio back', (tester) async {
        final room = heldChat();
        callerMembership(room, present: true);
        final screen = _FakeCallScreen();
        await pumpBanner(tester, callScreen: screen);
        await showOnCallScreen(tester, screen);

        callerMembership(room, present: false, id: r'$mem2');
        await tester.pumpAndSettle();
        expect(screen.ended, ['CALL-1:remoteEnded']);

        await tester.runAsync(
          () => screen.receive(
            MethodCall('answer', {
              'uuid': 'CALL-1',
              'roomId': roomId,
              'eventId': '\$ring',
              'account': client.clientName,
            }),
          ),
        );
        await tester.pump();

        final state = tester.state<MatrixState>(find.byType(_TestMatrix));
        expect(state.activeCall.value, isNull);
        expect(screen.audio, ['return']);
      });
    });
  });
}
