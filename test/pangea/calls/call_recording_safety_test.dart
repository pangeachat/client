import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show MatrixEvent;

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_event.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_pending_store.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_recorder.dart';
import 'package:fluffychat/routes/chat/calls/call_half_in_flight.dart';
import 'package:fluffychat/routes/chat/calls/call_half_reason.dart';
import 'package:fluffychat/routes/chat/calls/call_half_resume.dart';
import 'package:fluffychat/routes/chat/calls/call_transcript_event.dart';
import 'package:fluffychat/routes/chat/calls/call_transcript_outbox.dart';
import 'package:fluffychat/routes/chat/calls/transcript_assembly.dart';
import 'package:fluffychat/routes/chat/calls/transcript_segments.dart';
import 'package:fluffychat/routes/chat/calls/transcript_view.dart';
import 'package:fluffychat/routes/chat/calls/transcript_writer.dart';

const _me = '@alice:example.com';
const _device = 'DEVICEA';
const _room = '!r:example.com';
const _key = '\$membership:example.com';

/// A timer that never fires: the tests drive [CallAudioRecorder.spoolNow].
class _InertTimer implements Timer {
  @override
  void cancel() {}
  @override
  bool get isActive => false;
  @override
  int get tick => 0;
}

/// A store whose mid-call writes all fail, as a full disk would.
class _FailingAppendStore extends InMemoryCallAudioPendingStore {
  int appends = 0;

  /// How many writes succeed before they start failing.
  final int succeedFirst;

  _FailingAppendStore({super.clock, this.succeedFirst = 0});

  @override
  Future<bool> appendRecording(
    PendingCallAudio item,
    int offset,
    Uint8List pcm,
  ) async {
    appends++;
    if (appends <= succeedFirst) {
      return super.appendRecording(item, offset, pcm);
    }
    return false;
  }
}

/// Forwards to an in-memory store and records every mid-call write: where it
/// started, how many bytes, and the record's time.
class _SpyStore extends InMemoryCallAudioPendingStore {
  final writes = <({int offset, int length, DateTime? at})>[];
  var persists = 0;

  _SpyStore({super.clock});

  @override
  Future<bool> persist(PendingCallAudio item, Uint8List wav) {
    persists++;
    return super.persist(item, wav);
  }

  @override
  Future<bool> appendRecording(
    PendingCallAudio item,
    int offset,
    Uint8List pcm,
  ) {
    writes.add((offset: offset, length: pcm.length, at: item.spooledAt));
    return super.appendRecording(item, offset, pcm);
  }
}

/// An upload-state store whose read waits until the test releases it.
class _GatedUploadState extends InMemoryCallAudioUploadStateStore {
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<Map<String, dynamic>?> read(String txnId) async {
    if (!entered.isCompleted) entered.complete();
    await release.future;
    return super.read(txnId);
  }
}

/// A store whose finished-WAV write fails, leaving the in-progress copy.
class _FailingPersistStore extends InMemoryCallAudioPendingStore {
  _FailingPersistStore({super.clock});

  @override
  Future<bool> persist(PendingCallAudio item, Uint8List wav) async => false;
}

/// IndexedDB's three object stores, in memory, with the transactional rules
/// the browser store gives them.
class _PieceRows implements PendingCallAudioRows, PendingCallAudioPieces {
  final records = <String, String>{};
  final wavs = <String, Uint8List>{};
  final pieceMap = <String, Map<int, Uint8List>>{};

  @override
  Future<void> updateRecord(String id, String json) async {
    if (records.containsKey(id)) records[id] = json;
  }

  @override
  Future<String?> getRecord(String id) async => records[id];

  @override
  Future<void> putRecording(String id, String json, Uint8List wav) async {
    records[id] = json;
    wavs[id] = wav;
  }

  @override
  Future<Uint8List?> getWav(String id) async => wavs[id];

  @override
  Future<void> remove(String id) async {
    pieceMap.remove(id);
    wavs.remove(id);
    records.remove(id);
  }

  @override
  Future<List<String>> ids() async => records.keys.toList();

  @override
  Future<void> putPiece(
    String id,
    int offset,
    Uint8List bytes,
    String json,
  ) async {
    final mine = pieceMap.putIfAbsent(id, () => {});
    mine.removeWhere((at, _) => at >= offset);
    if (bytes.isNotEmpty) mine[offset] = bytes;
    records[id] = json;
  }

  @override
  Future<List<(int, Uint8List)>> pieces(String id) async {
    final mine = pieceMap[id] ?? {};
    return [for (final at in mine.keys.toList()..sort()) (at, mine[at]!)];
  }

  @override
  Future<void> removePieces(String id) async => pieceMap.remove(id);

  @override
  Future<bool> settleRecordingIf(
    String id,
    String expected, {
    String? json,
    Uint8List? wav,
  }) async {
    if (records[id] != expected) return false;
    pieceMap.remove(id);
    if (json != null && wav != null) {
      records[id] = json;
      wavs[id] = wav;
    } else {
      records.remove(id);
      wavs.remove(id);
    }
    return true;
  }
}

/// Runs [onPieces] the moment the closing tab has read the pieces, as if
/// another tab changed the record right then.
class _RacingRows implements PendingCallAudioRows, PendingCallAudioPieces {
  final _PieceRows inner;
  final void Function() onPieces;

  _RacingRows(this.inner, this.onPieces);

  @override
  Future<void> updateRecord(String id, String json) =>
      inner.updateRecord(id, json);
  @override
  Future<String?> getRecord(String id) => inner.getRecord(id);
  @override
  Future<void> putRecording(String id, String json, Uint8List wav) =>
      inner.putRecording(id, json, wav);
  @override
  Future<Uint8List?> getWav(String id) => inner.getWav(id);
  @override
  Future<void> remove(String id) => inner.remove(id);
  @override
  Future<List<String>> ids() => inner.ids();
  @override
  Future<void> putPiece(String id, int offset, Uint8List bytes, String json) =>
      inner.putPiece(id, offset, bytes, json);
  @override
  Future<List<(int, Uint8List)>> pieces(String id) async {
    final result = await inner.pieces(id);
    onPieces();
    return result;
  }

  @override
  Future<void> removePieces(String id) => inner.removePieces(id);
  @override
  Future<bool> settleRecordingIf(
    String id,
    String expected, {
    String? json,
    Uint8List? wav,
  }) => inner.settleRecordingIf(id, expected, json: json, wav: wav);
}

/// Phase 0, recording safety: the recording is saved during the call, a call
/// the app did not live to finish is closed and sent on the next launch, and
/// every way a device ends a call without a full half says why.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<({Object e, Map<String, dynamic> data, Map<String, String>? tags})>
  reports;
  setUp(() {
    CallHalfInFlight.resetForTest();
    ErrorHandler.resetReportedOnceKeysForTest();
    resetCallHalfOutcomesForTest();
    reports = [];
    callHalfOutcomeSink = ({required e, s, required data, level, tags}) async =>
        reports.add((e: e, data: data, tags: tags));
  });
  tearDown(resetCallHalfOutcomesForTest);

  final audioTxn = CallAudioContent.txnId(_key, _me, _device);
  final transcriptTxn = CallTranscriptContent.txnId(_key, _me, _device);

  late DateTime now;
  late List<Map<String, dynamic>> sent;
  late List<Uint8List> uploaded;
  setUp(() {
    // The recorder stamps its saved copy with the real clock.
    now = DateTime.now();
    sent = [];
    uploaded = [];
  });

  DateTime clock() => now;

  CallAudioRecorder recorder(
    CallAudioPendingStore store, {
    String? key,
    Duration reanchorInterval = Duration.zero,
  }) {
    final r = CallAudioRecorder(
      senderId: _me,
      deviceId: _device,
      elapsedMs: () => 0,
      retryDelay: Duration.zero,
      reanchorInterval: reanchorInterval,
      periodicTimerFactory: (_, _) => _InertTimer(),
      pendingStore: store,
      roomId: _room,
      spoolTimerFactory: (_, _) => _InertTimer(),
      upload: (bytes, {required filename, required contentType}) async {
        uploaded.add(bytes);
        return Uri.parse('mxc://example.com/blob');
      },
      send: (content, txnId) async {
        sent.add(content);
        return '\$event:example.com';
      },
    );
    r.spoolCallKey = () => key ?? _key;
    r.liveTranscriptSnapshot = (callKey) async {
      ({Map<String, dynamic> content, String txnId})? built;
      await writeCallTranscript(
        send: (content, txnId) async =>
            built = (content: content, txnId: txnId),
        callKey: callKey,
        senderId: _me,
        deviceId: _device,
        segments: const [TranscriptSegment('hola amigo', atMs: 1200)],
        chunksCaptured: 1,
        chunksTranscribed: 1,
        chunksLost: 0,
        chunksRefusedUnsubscribed: 0,
        chunksSuppressed: 0,
        chunksDiscarded: 0,
        keptSpans: const [],
        discardedSpans: const [],
        captureDroppedMs: 0,
        captureRefused: false,
        drainComplete: false,
        reason: CallHalfReason.recoveredPartial,
      );
      return built;
    };
    return r;
  }

  /// [seconds] of 16 kHz mono audio, one frame of 0.1 s at a time.
  Future<void> speak(CallAudioRecorder r, {int seconds = 1}) async {
    for (var i = 0; i < seconds * 10; i++) {
      r.onFrame(Int16List.fromList(List.filled(1600, 1000 + i)));
    }
    await Future<void>.delayed(Duration.zero);
  }

  /// Checks [pcm] holds exactly what [speak] produced for calls of [frames]
  /// 0.1 s frames each: every sample of frame i of a call is 1000 + i.
  void expectSpoken(Uint8List pcm, List<int> frames) {
    final samples = ByteData.sublistView(pcm);
    var at = 0;
    for (final count in frames) {
      for (var i = 0; i < count; i++) {
        for (var j = 0; j < 1600; j++) {
          final v = samples.getInt16(at, Endian.little);
          if (v != 1000 + i) fail('sample at byte $at is $v, not ${1000 + i}');
          at += 2;
        }
      }
    }
    expect(at, pcm.length);
  }

  group('saving during the call', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('call_recording_safety_');
    });
    tearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    FileCallAudioPendingStore fileStore() =>
        FileCallAudioPendingStore(root: () async => dir, clock: clock);

    test('a call killed mid-way is closed into a valid WAV of exactly what '
        'was saved, on a launch after the call went quiet', () async {
      final live = fileStore();
      final r = recorder(live);
      r.onRunStarted(1000, 16000, 1);
      await speak(r, seconds: 2);
      await r.spoolNow();
      await speak(r, seconds: 1);
      await r.spoolNow();
      // Spoken after the last write: lost with the process, by design.
      await speak(r, seconds: 1);

      // While the call is live in this process, a resume never takes it,
      // however long since the last write (a suspended timer, a slow tick).
      final spooledAt = now;
      now = now.add(kSpooledRecordingStaleAfter * 2);
      expect(await live.recover(), isEmpty);
      final name = FileCallAudioPendingStore.nameFor(audioTxn);
      expect(File('${dir.path}/$name.pcm').lengthSync(), 3 * 32000);

      // The process dies. A launch soon after leaves the copy alone: another
      // process could still be in that call.
      now = spooledAt.add(const Duration(seconds: 30));
      expect(await fileStore().recover(), isEmpty);
      expect(File('${dir.path}/$name.pcm').existsSync(), isTrue);

      // Once it has gone quiet, it is closed and handed on.
      now = now.add(kSpooledRecordingStaleAfter);
      final next = fileStore();
      final item = (await next.recover()).single;
      expect(item.status, PendingCallAudio.persisted);
      expect(item.recovered, isTrue);
      expect(item.audioContent['duration_ms'], 3000);
      expect(item.audioContent['truncated'], isTrue);
      expect(item.audioContent['reason'], 'recovered_partial');
      expect(item.liveTranscriptContent?['reason'], 'recovered_partial');
      expect(item.transcriptTxnId, transcriptTxn);

      final wav = (await next.readVerified(item))!;
      expect(wav.length, 44 + 3 * 32000);
      expect(item.audioContent['size'], wav.length);
      final header = ByteData.sublistView(wav);
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(header.getUint32(4, Endian.little), wav.length - 8);
      expect(header.getUint32(24, Endian.little), 16000);
      expect(header.getUint32(40, Endian.little), 3 * 32000);
      expect(String.fromCharCodes(wav.sublist(8, 16)), 'WAVEfmt ');
      expect(header.getUint16(20, Endian.little), 1, reason: 'PCM');
      expect(header.getUint16(22, Endian.little), 1, reason: 'mono');
      expect(header.getUint16(34, Endian.little), 16, reason: '16-bit');
      expect(String.fromCharCodes(wav.sublist(36, 40)), 'data');
      expectSpoken(wav.sublist(44), [20, 10]);
      expect(File('${dir.path}/$name.pcm').existsSync(), isFalse);
    });

    test('only the bytes the record vouches for are closed', () async {
      final live = fileStore();
      final r = recorder(live);
      r.onRunStarted(1000, 16000, 1);
      await speak(r);
      await r.spoolNow();
      // A kill between the bytes and the record that counts them.
      final name = FileCallAudioPendingStore.nameFor(audioTxn);
      File(
        '${dir.path}/$name.pcm',
      ).writeAsBytesSync(List.filled(1001, 7), mode: FileMode.append);

      now = now.add(kSpooledRecordingStaleAfter * 2);
      final next = fileStore();
      final item = (await next.recover()).single;
      expect(item.expectedBytes, 44 + 32000);
      final wav = (await next.readVerified(item))!;
      expect(wav.length, 44 + 32000);
      expect(ByteData.sublistView(wav).getUint32(40, Endian.little), 32000);
      expectSpoken(wav.sublist(44), [10]);
    });

    test('a call that ends normally leaves no in-progress copy behind and '
        'sends the whole recording', () async {
      final store = fileStore();
      final r = recorder(store);
      r.onRunStarted(1000, 16000, 1);
      await speak(r);
      await r.spoolNow();
      await speak(r);
      r.onRunEnded();
      await r.finish(wasCarrier: true, callKey: _key);

      expect(sent.single['duration_ms'], 2000);
      expect(sent.single.containsKey('reason'), isFalse);
      expect(sent.single.containsKey('truncated'), isFalse);
      // Persisting, sending and clearing settle off the hash isolate.
      for (var i = 0; i < 200 && dir.listSync().isNotEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(dir.listSync(), isEmpty);
    });
  });

  group('in a browser', () {
    test('a trim inside a saved piece is overwritten, not lost, when the '
        'recording is closed', () {
      final joined = RowsCallAudioPendingStore.joinPieces([
        (0, Uint8List.fromList(List.filled(1000, 1))),
        (800, Uint8List.fromList(List.filled(100, 2))),
        (900, Uint8List.fromList(List.filled(50, 3))),
      ]);
      expect(joined, hasLength(950));
      expect(joined[799], 1);
      expect(joined[800], 2);
      expect(joined[949], 3);
      expect(
        RowsCallAudioPendingStore.joinPieces([
          (0, Uint8List(10)),
          (20, Uint8List(10)),
        ]),
        hasLength(10),
        reason: 'stops at a gap rather than inventing bytes',
      );
    });

    test('a dead tab\'s recording is closed once it has gone quiet, and not '
        'over a record another tab changed meanwhile', () async {
      final rows = _PieceRows();
      final r = recorder(RowsCallAudioPendingStore(rows, clock: clock));
      r.onRunStarted(1000, 16000, 1);
      await speak(r);
      await r.spoolNow();
      await speak(r);
      await r.spoolNow();

      now = now.add(kSpooledRecordingStaleAfter * 2);
      final item = (await RowsCallAudioPendingStore(
        rows,
        clock: clock,
      ).recover()).single;
      expect(item.recovered, isTrue);
      expect(item.expectedBytes, 44 + 2 * 32000);
      expect(rows.pieceMap[audioTxn], isNull);

      // Another tab's record changes between the read and the close.
      final other = _PieceRows();
      final r2 = recorder(RowsCallAudioPendingStore(other, clock: clock));
      r2.onRunStarted(1000, 16000, 1);
      await speak(r2);
      await r2.spoolNow();
      final raw = other.records[audioTxn]!;
      final racing = _RacingRows(other, () {
        other.records[audioTxn] = '$raw ';
      });
      expect(
        await RowsCallAudioPendingStore(racing, clock: clock).recover(),
        isEmpty,
      );
      expect(other.records[audioTxn], '$raw ');
    });
  });

  group('the generation rule applies to the saved copy', () {
    late _SpyStore store;
    setUp(() => store = _SpyStore(clock: clock));

    Future<List<PendingCallAudio>> afterAKill() async {
      store.restartForTest();
      now = now.add(kSpooledRecordingStaleAfter * 2);
      return store.recover();
    }

    test('a canceled generation leaves nothing recoverable', () async {
      final r = recorder(store);
      r.onRunStarted(1000, 16000, 1);
      await speak(r);
      await r.spoolNow();
      expect(store.spooledPcmForTest(audioTxn), hasLength(32000));

      r.cancelOwnership();
      await r.spoolNow();
      expect(store.spooledPcmForTest(audioTxn), isNull);
      expect(await afterAKill(), isEmpty);
    });

    test('a cancel that lands while the first write is still queued leaves '
        'nothing', () async {
      final r = recorder(store);
      r.onRunStarted(1000, 16000, 1);
      await speak(r);
      final queued = r.spoolNow();
      r.cancelOwnership();
      await queued;
      expect(store.spooledPcmForTest(audioTxn), isNull);
      expect(await afterAKill(), isEmpty);
    });

    test('a cancel that lands while a write is part way through leaves '
        'nothing', () async {
      final r = recorder(store);
      final entered = Completer<void>();
      final release = Completer<void>();
      r.liveTranscriptSnapshot = (callKey) async {
        entered.complete();
        await release.future;
        return null;
      };
      r.onRunStarted(1000, 16000, 1);
      await speak(r);
      final writing = r.spoolNow();
      await entered.future;
      r.cancelOwnership();
      release.complete();
      await writing;
      await r.spoolNow();
      expect(store.spooledPcmForTest(audioTxn), isNull);
      expect(await afterAKill(), isEmpty);
    });

    test('a replacement after a closed generation still saves, and is what a '
        'launch after a kill recovers', () async {
      var timers = 0;
      final tickers = <void Function()>[];
      final timed = CallAudioRecorder(
        senderId: _me,
        deviceId: _device,
        elapsedMs: () => 0,
        retryDelay: Duration.zero,
        reanchorInterval: Duration.zero,
        pendingStore: store,
        roomId: _room,
        spoolTimerFactory: (_, onTick) {
          timers++;
          tickers.add(onTick);
          return _InertTimer();
        },
        upload: (bytes, {required filename, required contentType}) async =>
            Uri.parse('mxc://example.com/blob'),
        send: (content, txnId) async => '\$event:example.com',
      );
      timed.spoolCallKey = () => _key;
      timed.onRunStarted(1000, 16000, 1);
      await speak(timed);
      await timed.spoolNow();
      timed.onRunEnded();
      // Generation A is closed by its preparation...
      await timed.prepare(wasCarrier: true, callKey: _key);
      // ...and a replacement starts afterwards.
      timed.onRunStarted(9000, 16000, 1);
      expect(timers, 2, reason: 'the replacement arms its own save timer');
      for (var i = 0; i < 10; i++) {
        timed.onFrame(Int16List.fromList(List.filled(1600, -3000)));
      }
      await Future<void>.delayed(Duration.zero);
      tickers.last();
      await timed.spoolNow();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await timed.spoolNow();
      final item = (await afterAKill()).single;
      expect(item.recovered, isTrue);
      final wav = (await store.readVerified(item))!;
      expect(wav.length, 44 + 32000);
      final samples = ByteData.sublistView(wav, 44);
      for (var at = 0; at < samples.lengthInBytes; at += 2) {
        if (samples.getInt16(at, Endian.little) != -3000) {
          fail('byte $at is not the replacement generation\'s audio');
        }
      }
    });

    test('a preparation superseded while it waits never finishes the '
        'replacement', () async {
      final r = recorder(store);
      final entered = Completer<void>();
      final release = Completer<void>();
      var snapshots = 0;
      r.liveTranscriptSnapshot = (callKey) async {
        snapshots++;
        if (snapshots == 2) {
          entered.complete();
          await release.future;
        }
        return null;
      };
      r.onRunStarted(1000, 16000, 1);
      await speak(r);
      await r.spoolNow();
      await speak(r);
      // A write is in flight, so preparation waits on it.
      final writing = r.spoolNow();
      await entered.future;
      final preparing = r.finish(wasCarrier: true, callKey: _key);
      await Future<void>.delayed(Duration.zero);
      r.onRunStarted(9000, 16000, 1);
      await speak(r);
      release.complete();
      await writing;
      await preparing;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(
        sent,
        isEmpty,
        reason: 'the still-recording replacement is not sent',
      );
      expect(store.persists, 0);
    });

    test('a superseded generation is not saved under the new one', () async {
      final r = recorder(store);
      r.onRunStarted(1000, 16000, 1);
      await speak(r, seconds: 3);
      await r.spoolNow();
      r.onRunStarted(9000, 16000, 1);
      for (var i = 0; i < 10; i++) {
        r.onFrame(Int16List.fromList(List.filled(1600, -7000 - i)));
      }
      await Future<void>.delayed(Duration.zero);
      await r.spoolNow();
      final saved = ByteData.sublistView(store.spooledPcmForTest(audioTxn)!);
      expect(
        saved.lengthInBytes,
        32000,
        reason: 'only the latest stretch of carrying is ever a candidate',
      );
      for (var at = 0; at < 32000; at += 2) {
        final want = -7000 - at ~/ 3200;
        if (saved.getInt16(at, Endian.little) != want) {
          fail('byte $at holds another generation\'s audio');
        }
      }
    });

    test('a device that was not carrying at hangup leaves nothing', () async {
      final r = recorder(store);
      r.onRunStarted(1000, 16000, 1);
      await speak(r);
      await r.spoolNow();
      await r.finish(wasCarrier: false, callKey: _key);
      await r.spoolNow();
      expect(store.spooledPcmForTest(audioTxn), isNull);
      expect(await afterAKill(), isEmpty);
      expect(sent, isEmpty);
    });

    test('a cancel landing after hangup leaves nothing a later launch would '
        'post, and sends nothing', () async {
      final r = recorder(store);
      r.onRunStarted(1000, 16000, 1);
      await speak(r);
      await r.spoolNow();
      r.onRunEnded();
      await r.prepare(wasCarrier: true, callKey: _key);
      r.cancelOwnership();
      await r.finish(wasCarrier: true, callKey: _key);
      await r.spoolNow();
      expect(sent, isEmpty);
      // The finished WAV's hash settles off the UI thread; give it time to
      // land, then prove nothing is left.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await r.spoolNow();
      expect(await afterAKill(), isEmpty);
    });

    test('a cancel landing while prepare() is still reading writes nothing '
        'and leaves nothing', () async {
      final gate = _GatedUploadState();
      final r = CallAudioRecorder(
        senderId: _me,
        deviceId: _device,
        elapsedMs: () => 0,
        retryDelay: Duration.zero,
        reanchorInterval: Duration.zero,
        pendingStore: store,
        roomId: _room,
        uploadStateStore: gate,
        spoolTimerFactory: (_, _) => _InertTimer(),
        upload: (bytes, {required filename, required contentType}) async =>
            Uri.parse('mxc://example.com/blob'),
        send: (content, txnId) async {
          sent.add(content);
          return '\$event:example.com';
        },
      );
      r.spoolCallKey = () => _key;
      r.onRunStarted(1000, 16000, 1);
      await speak(r);
      await r.spoolNow();
      r.onRunEnded();
      final preparing = r.prepare(wasCarrier: true, callKey: _key);
      await gate.entered.future;
      r.cancelOwnership();
      gate.release.complete();
      await preparing;
      await r.finish(wasCarrier: true, callKey: _key);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await r.spoolNow();
      expect(sent, isEmpty);
      expect(
        store.persists,
        0,
        reason:
            'a canceled generation\'s WAV is never written, not merely '
            'deleted afterwards',
      );
      expect(await afterAKill(), isEmpty);
    });

    test(
      'the same without a mid-call copy: the finished WAV still goes',
      () async {
        final r = recorder(store);
        r.spoolCallKey = null;
        r.onRunStarted(1000, 16000, 1);
        await speak(r);
        r.onRunEnded();
        await r.prepare(wasCarrier: true, callKey: _key);
        r.cancelOwnership();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await r.spoolNow();
        expect(await afterAKill(), isEmpty);
      },
    );

    test('a snapshot from a canceled generation never travels with the next '
        'one', () async {
      final r = recorder(store);
      final release = Completer<void>();
      var calls = 0;
      r.liveTranscriptSnapshot = (callKey) async {
        calls++;
        if (calls == 1) return (content: {'gen': 'A'}, txnId: transcriptTxn);
        if (calls == 2) {
          await release.future;
          return (content: {'gen': 'A-late'}, txnId: transcriptTxn);
        }
        throw StateError('snapshot failed');
      };
      r.onRunStarted(1000, 16000, 1);
      await speak(r);
      await r.spoolNow();
      // A second write for A is waiting on its snapshot when A is superseded.
      await speak(r);
      final late = r.spoolNow();
      await Future<void>.delayed(Duration.zero);
      r.onRunStarted(9000, 16000, 1);
      release.complete();
      await late;
      await speak(r);
      await r.spoolNow();
      store.restartForTest();
      now = now.add(kSpooledRecordingStaleAfter * 2);
      final item = (await store.recover()).single;
      expect(item.liveTranscriptContent, isNull);
      expect(item.expectedBytes, 44 + 32000);
    });
  });

  test('the recorder saves on its own timer while a run is open', () async {
    final store = _SpyStore(clock: clock);
    void Function()? tick;
    Duration? every;
    final r = CallAudioRecorder(
      senderId: _me,
      deviceId: _device,
      elapsedMs: () => 0,
      retryDelay: Duration.zero,
      reanchorInterval: Duration.zero,
      pendingStore: store,
      roomId: _room,
      spoolTimerFactory: (interval, onTick) {
        every = interval;
        tick = onTick;
        return _InertTimer();
      },
      upload: (bytes, {required filename, required contentType}) async =>
          Uri.parse('mxc://example.com/blob'),
      send: (content, txnId) async => '\$event:example.com',
    );
    r.spoolCallKey = () => _key;
    r.onRunStarted(1000, 16000, 1);
    expect(every, const Duration(seconds: 5));
    // Only the registered callback writes here: nothing else starts one.
    Future<void> writes(int n) async {
      for (var i = 0; i < 200 && store.writes.length < n; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      await pumpEventQueue();
    }

    await speak(r);
    tick!();
    await writes(1);
    await speak(r);
    tick!();
    await writes(2);
    expect(store.writes.map((w) => (w.offset, w.length)), [
      (0, 32000),
      (32000, 32000),
    ]);
    expect(store.spooledPcmForTest(audioTxn), hasLength(64000));
  });

  test('without a call key source nothing is saved during the call, as '
      'before', () async {
    final store = InMemoryCallAudioPendingStore(clock: clock);
    var timers = 0;
    final r = CallAudioRecorder(
      senderId: _me,
      deviceId: _device,
      elapsedMs: () => 0,
      retryDelay: Duration.zero,
      reanchorInterval: Duration.zero,
      pendingStore: store,
      roomId: _room,
      spoolTimerFactory: (_, _) {
        timers++;
        return _InertTimer();
      },
      upload: (bytes, {required filename, required contentType}) async =>
          Uri.parse('mxc://example.com/blob'),
      send: (content, txnId) async => '\$event:example.com',
    );
    r.onRunStarted(1000, 16000, 1);
    await speak(r);
    await r.spoolNow();
    expect(timers, 0);
    expect(store.spooledPcmForTest(audioTxn), isNull);
  });

  test('a recording that reaches its ceiling says so', () async {
    final store = InMemoryCallAudioPendingStore(clock: clock);
    final r = CallAudioRecorder(
      senderId: _me,
      deviceId: _device,
      elapsedMs: () => 0,
      retryDelay: Duration.zero,
      reanchorInterval: Duration.zero,
      maxDuration: const Duration(milliseconds: 500),
      pendingStore: store,
      roomId: _room,
      spoolTimerFactory: (_, _) => _InertTimer(),
      upload: (bytes, {required filename, required contentType}) async =>
          Uri.parse('mxc://example.com/blob'),
      send: (content, txnId) async {
        sent.add(content);
        return '\$event:example.com';
      },
    );
    r.onRunStarted(1000, 16000, 1);
    await speak(r);
    expect(r.recordingCapped, isTrue);
    r.onRunEnded();
    await r.finish(wasCarrier: true, callKey: _key);
    expect(sent.single['truncated'], isTrue);
    expect(sent.single['duration_ms'], 500);
  });

  test('a finished WAV that could not be written still leaves nothing once '
      'the half is confirmed sent', () async {
    final store = _FailingPersistStore(clock: clock);
    final r = recorder(store);
    r.onRunStarted(1000, 16000, 1);
    await speak(r);
    await r.spoolNow();
    expect(store.spooledPcmForTest(audioTxn), isNotNull);
    r.onRunEnded();
    await r.finish(wasCarrier: true, callKey: _key);
    expect(sent, hasLength(1));
    await r.spoolNow();
    expect(store.spooledPcmForTest(audioTxn), isNull);
    store.restartForTest();
    now = now.add(kSpooledRecordingStaleAfter * 2);
    expect(await store.recover(), isEmpty);
  });

  test('writes are deltas: offsets and lengths of successive writes', () async {
    final store = _SpyStore(clock: clock);
    final r = recorder(store);
    r.onRunStarted(1000, 16000, 1);
    await speak(r, seconds: 2);
    await r.spoolNow();
    await speak(r);
    await r.spoolNow();
    expect(store.writes.map((w) => (w.offset, w.length)), [
      (0, 64000),
      (64000, 32000),
    ]);
  });

  test('every tick renews the record\'s time, and recovery goes by the '
      'latest one', () async {
    final store = _SpyStore(clock: clock);
    final r = recorder(store);
    var snapshots = 0;
    r.liveTranscriptSnapshot = (callKey) async {
      snapshots++;
      if (snapshots == 3) throw StateError('snapshot failed');
      return (content: {'n': snapshots}, txnId: transcriptTxn);
    };
    r.onRunStarted(1000, 16000, 1);
    await speak(r);
    await r.spoolNow();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await r.spoolNow(); // no new audio
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await r.spoolNow(); // failed snapshot
    final times = [for (final w in store.writes) w.at!];
    expect(times, hasLength(3));
    expect(times[1].isAfter(times[0]), isTrue);
    expect(times[2].isAfter(times[1]), isTrue);
    expect(store.writes.skip(1).map((w) => w.length), [0, 0]);

    store.restartForTest();
    // The first write's time has expired; the latest has not.
    now = times[0].add(
      kSpooledRecordingStaleAfter + const Duration(milliseconds: 1),
    );
    expect(await store.recover(), isEmpty);
    now = times[2].add(kSpooledRecordingStaleAfter);
    final item = (await store.recover()).single;
    expect(item.liveTranscriptContent, {'n': 2});
  });

  test('a failed mid-call write degrades to the in-memory recording', () async {
    final store = _FailingAppendStore(clock: clock);
    final r = recorder(store);
    r.onRunStarted(1000, 16000, 1);
    await speak(r);
    await r.spoolNow();
    await speak(r);
    await r.spoolNow();
    expect(store.appends, 1, reason: 'the generation stops trying');
    r.onRunEnded();
    await r.finish(wasCarrier: true, callKey: _key);
    expect(sent.single['duration_ms'], 2000);
    expectSpoken(uploaded.single.sublist(44), [10, 10]);
  });

  test('a write that fails after earlier ones succeeded drops what they '
      'saved, so a stale copy cannot pass for a dead call', () async {
    final store = _FailingAppendStore(clock: clock, succeedFirst: 1);
    final r = recorder(store);
    r.onRunStarted(1000, 16000, 1);
    await speak(r);
    await r.spoolNow();
    expect(store.spooledPcmForTest(audioTxn), hasLength(32000));
    await speak(r);
    await r.spoolNow();
    await r.spoolNow();
    expect(store.spooledPcmForTest(audioTxn), isNull);
    store.restartForTest();
    now = now.add(kSpooledRecordingStaleAfter * 2);
    expect(await store.recover(), isEmpty);
  });

  test(
    'a reconcile trim below what was saved is rewritten from the trim',
    () async {
      final store = InMemoryCallAudioPendingStore(clock: clock);
      // The clock never advances, so a checkpoint trims one interval's drift.
      final r = recorder(store, reanchorInterval: const Duration(seconds: 60));
      r.onRunStarted(1000, 16000, 1);
      await speak(r);
      await r.spoolNow();
      r.checkpoint();
      final trimmedBytes =
          2 *
          CallAudioRecorder.maxReanchorTrimFrames(
            const Duration(seconds: 60),
            16000,
          );
      expect(trimmedBytes, greaterThan(0));
      for (var i = 0; i < 10; i++) {
        r.onFrame(Int16List.fromList(List.filled(1600, 2000)));
      }
      await Future<void>.delayed(Duration.zero);
      await r.spoolNow();
      final saved = ByteData.sublistView(store.spooledPcmForTest(audioTxn)!);
      expect(saved.lengthInBytes, 2 * 32000 - trimmedBytes);
      expect(
        saved.getInt16(32000 - trimmedBytes, Endian.little),
        2000,
        reason: 'the bytes the trim replaced are the new audio, not the old',
      );
    },
  );

  test('every tick refreshes the record, with or without new audio', () async {
    final store = InMemoryCallAudioPendingStore(clock: clock);
    final r = recorder(store);
    var snapshots = 0;
    r.liveTranscriptSnapshot = (callKey) async {
      snapshots++;
      if (snapshots == 3) throw StateError('snapshot failed');
      return (content: {'n': snapshots}, txnId: transcriptTxn);
    };
    r.onRunStarted(1000, 16000, 1);
    await speak(r);
    await r.spoolNow();
    store.restartForTest();
    final first = (await store.recover()).isEmpty;
    expect(first, isTrue, reason: 'fresh, so left alone');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    // No new audio, as on a capped recording: still written.
    await r.spoolNow();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    // A failed snapshot keeps the last one that worked.
    await r.spoolNow();
    now = now.add(kSpooledRecordingStaleAfter * 2);
    store.restartForTest();
    final item = (await store.recover()).single;
    expect(item.liveTranscriptContent, {'n': 2});
    expect(item.expectedBytes, 44 + 32000);
  });

  group('a recovered half is not posted twice', () {
    late InMemoryCallAudioPendingStore store;
    late List<MatrixEvent> inRoom;
    late List<String> sends;

    setUp(() {
      store = InMemoryCallAudioPendingStore(clock: clock);
      inRoom = [];
      sends = [];
    });

    CallHalfResumer resumer() => CallHalfResumer(
      store: store,
      outbox: CallTranscriptOutbox(store: InMemoryPendingCallTranscriptStore()),
      fetch:
          ({
            required String roomId,
            required String eventId,
            required String relType,
            String? from,
          }) async {
            // A recovery that reads the wrong room or call cannot vouch for
            // anything it finds there.
            expect(roomId, _room);
            expect(eventId, _key);
            return (
              chunk: inRoom.where((e) => e.type == relType).toList(),
              nextBatch: null,
            );
          },
      upload: (b, {required filename, required contentType}) async =>
          Uri.parse('mxc://example.com/recovered'),
      send: (roomId, type, content, txnId) async {
        sends.add(txnId);
        inRoom.add(
          MatrixEvent(
            type: type,
            content: content,
            senderId: _me,
            eventId: '\$${sends.length}',
            originServerTs: DateTime.now(),
          ),
        );
        return '\$${sends.length}';
      },
    );

    Future<void> killMidCall() async {
      final r = recorder(store);
      r.onRunStarted(1000, 16000, 1);
      await speak(r);
      await r.spoolNow();
      store.restartForTest();
      now = now.add(kSpooledRecordingStaleAfter * 2);
    }

    test(
      'sent once under the original ids, and a later pass sends nothing',
      () async {
        await killMidCall();
        await resumer().resume(owner: _me);
        expect(sends, [transcriptTxn, audioTxn]);
        final transcript = CallTranscriptContent.fromJson(
          inRoom
              .firstWhere((e) => e.type == CallTranscriptContent.relType)
              .content,
        )!;
        expect(transcript.segments.single.text, 'hola amigo');
        expect(transcript.segments.single.atMs, 1200);
        expect(transcript.accounting.reason, CallHalfReason.recoveredPartial);
        expect(reports.single.tags, {'call_half_reason': 'recovered_partial'});

        await resumer().resume(owner: _me);
        expect(sends, hasLength(2));
      },
    );

    for (final landed in [
      CallTranscriptContent.relType,
      CallAudioContent.relType,
    ]) {
      test(
        'when only the $landed half had landed, only the other is sent',
        () async {
          await killMidCall();
          inRoom = [
            MatrixEvent(
              type: landed,
              content: {'call_key': _key, 'device_id': _device},
              senderId: _me,
              eventId: '\$orig',
              originServerTs: DateTime.now(),
            ),
          ];
          await resumer().resume(owner: _me);
          expect(sends, [
            landed == CallAudioContent.relType ? transcriptTxn : audioTxn,
          ]);
          await resumer().resume(owner: _me);
          expect(sends, hasLength(1));
        },
      );
    }

    test('when the call had in fact sent both halves before it died, the '
        'room read closes the copy without sending', () async {
      await killMidCall();
      inRoom = [
        for (final type in [
          CallTranscriptContent.relType,
          CallAudioContent.relType,
        ])
          MatrixEvent(
            type: type,
            content: {'call_key': _key, 'device_id': _device},
            senderId: _me,
            eventId: '\$orig$type',
            originServerTs: DateTime.now(),
          ),
      ];
      await resumer().resume(owner: _me);
      expect(sends, isEmpty);
      expect(await store.recover(), isEmpty);
      expect(
        reports,
        isEmpty,
        reason: 'nothing was recovered: the call itself had sent it',
      );
    });
  });

  group('every reason has its path', () {
    test('the writer states only the causes no older field states', () {
      expect(
        writerReason(
          answered: true,
          captureRefused: false,
          tapFailed: true,
          wasCarrier: false,
        ),
        CallHalfReason.tapFailed,
      );
      expect(
        writerReason(
          answered: true,
          captureRefused: false,
          tapFailed: false,
          wasCarrier: false,
        ),
        CallHalfReason.notCarrier,
      );
      expect(
        writerReason(
          answered: true,
          captureRefused: true,
          tapFailed: true,
          wasCarrier: false,
        ),
        isNull,
        reason: 'capture_refused already says it',
      );
      expect(
        writerReason(
          answered: false,
          captureRefused: false,
          tapFailed: false,
          wasCarrier: false,
        ),
        isNull,
        reason: 'a call nobody answered recorded nothing by design',
      );
      expect(
        writerReason(
          answered: true,
          captureRefused: false,
          tapFailed: false,
          wasCarrier: true,
        ),
        isNull,
      );
    });

    CallHalfReason? outcome({
      bool answered = true,
      bool hasCallKey = true,
      bool captureRefused = false,
      bool tapFailed = false,
      bool wasCarrier = true,
      bool capped = false,
      bool hasWords = true,
      int chunksLost = 0,
      int chunksRefusedUnsubscribed = 0,
    }) => callHalfOutcome(
      answered: answered,
      hasCallKey: hasCallKey,
      captureRefused: captureRefused,
      tapFailed: tapFailed,
      wasCarrier: wasCarrier,
      capped: capped,
      hasWords: hasWords,
      chunksLost: chunksLost,
      chunksRefusedUnsubscribed: chunksRefusedUnsubscribed,
    );

    test('the report names each cause from its own fact', () {
      expect(outcome(), isNull);
      expect(outcome(answered: false, wasCarrier: false), isNull);
      expect(outcome(hasCallKey: false), CallHalfReason.noCallKey);
      expect(outcome(captureRefused: true), CallHalfReason.micRefused);
      expect(outcome(tapFailed: true), CallHalfReason.tapFailed);
      expect(outcome(wasCarrier: false), CallHalfReason.notCarrier);
      expect(outcome(capped: true), CallHalfReason.capped);
      expect(
        outcome(hasWords: false, chunksLost: 2, chunksRefusedUnsubscribed: 2),
        CallHalfReason.notSubscribed,
      );
      expect(outcome(hasWords: false, chunksLost: 2), CallHalfReason.sttFailed);
      expect(
        outcome(chunksLost: 2),
        isNull,
        reason: 'a lost live chunk is no loss when the half has words',
      );
    });

    test('a report is one event per call with the reason as its tag', () async {
      await reportCallHalfOutcome(
        CallHalfReason.tapFailed,
        onceKey: 'call1',
        hangupToPostedMs: 900,
        callSeconds: 42,
      );
      await reportCallHalfOutcome(
        CallHalfReason.tapFailed,
        onceKey: 'call1',
        hangupToPostedMs: 950,
        callSeconds: 42,
      );
      expect(reports, hasLength(1), reason: 'once per call');
      final sentReport = reports.single;
      expect(sentReport.e, isA<CallHalfOutcomeReport>());
      expect(sentReport.tags, {'call_half_reason': 'tap_failed'});
      // Exactly these fields: no room, call, user or device id, no speech.
      expect(sentReport.data, {
        'reason': 'tap_failed',
        'hangup_to_posted_ms': 900,
        'call_seconds': 42,
      });
      final event = callHalfOutcomeEvent(
        CallHalfReason.recoveredPartial,
        hangupToPostedMs: 4200,
        callSeconds: 61,
      );
      expect(event.tags, {'call_half_reason': 'recovered_partial'});
      expect(event.data, {
        'reason': 'recovered_partial',
        'hangup_to_posted_ms': 4200,
        'call_seconds': 61,
      });
      expect(
        const CallHalfOutcomeReport(CallHalfReason.tapFailed).toString(),
        const CallHalfOutcomeReport(CallHalfReason.capped).toString(),
        reason: 'one title for every reason, so they land in one issue',
      );
    });

    group('and is read back by the dialog', () {
      late L10n l10n;
      setUpAll(() async {
        l10n = await L10n.delegate.load(const Locale('en'));
      });

      /// The half a device publishes with [reason], read back as the dialog
      /// reads it: through the wire format and the assembly.
      Future<TranscriptHalf> published(
        CallHalfReason? reason, {
        bool drainComplete = true,
        int chunksCaptured = 0,
        int chunksLost = 0,
        int chunksRefusedUnsubscribed = 0,
        bool captureRefused = false,
      }) async {
        late Map<String, dynamic> wire;
        await writeCallTranscript(
          send: (content, _) async => wire = content,
          callKey: _key,
          senderId: _me,
          deviceId: _device,
          segments: const [],
          chunksCaptured: chunksCaptured,
          chunksTranscribed: 0,
          chunksLost: chunksLost,
          chunksRefusedUnsubscribed: chunksRefusedUnsubscribed,
          chunksSuppressed: 0,
          chunksDiscarded: 0,
          keptSpans: const [],
          discardedSpans: const [],
          captureDroppedMs: 0,
          captureRefused: captureRefused,
          drainComplete: drainComplete,
          reason: reason,
        );
        final content = CallTranscriptContent.fromJson(wire)!;
        return assembleTranscript(
          candidates: [
            TranscriptCandidate(
              senderId: _me,
              originServerTs: 1000,
              segments: content.segments,
              accounting: content.accounting,
              deviceId: content.deviceId,
            ),
          ],
          expectedSenders: [_me],
        ).halves.single;
      }

      test('a tap that failed is not "said nothing"', () async {
        final half = await published(CallHalfReason.tapFailed);
        expect(half.accounting.reason, CallHalfReason.tapFailed);
        expect(
          emptyHalfNote(half, 'Ana', l10n),
          l10n.callTranscriptReasonTapFailed('Ana'),
        );
        final silent = await published(null);
        expect(
          emptyHalfNote(silent, 'Ana', l10n),
          l10n.callTranscriptSaidNothing('Ana'),
          reason: 'with no reason the old answer stands',
        );
      });

      test('a device that was not recording says so', () async {
        final half = await published(CallHalfReason.notCarrier);
        expect(
          emptyHalfNote(half, 'Ana', l10n),
          l10n.callTranscriptReasonNotCarrier('Ana'),
        );
      });

      test('a recovered half says the app closed', () async {
        final half = await published(
          CallHalfReason.recoveredPartial,
          drainComplete: false,
          chunksCaptured: 1,
        );
        expect(
          emptyHalfNote(half, 'Ana', l10n),
          l10n.callTranscriptReasonRecoveredPartial('Ana'),
        );
      });

      test('the causes older fields state keep their own sentence', () async {
        final refused = await published(
          CallHalfReason.micRefused,
          captureRefused: true,
        );
        expect(refused.accounting.reason, isNull, reason: 'never written');
        expect(
          emptyHalfNote(refused, 'Ana', l10n),
          l10n.callTranscriptMicrophoneRefused('Ana'),
        );
        final unsubscribed = await published(
          CallHalfReason.notSubscribed,
          chunksCaptured: 2,
          chunksLost: 2,
          chunksRefusedUnsubscribed: 2,
        );
        expect(
          emptyHalfNote(unsubscribed, 'Ana', l10n),
          l10n.callTranscriptNotSubscribed('Ana'),
        );
        final lost = await published(
          CallHalfReason.sttFailed,
          chunksCaptured: 2,
          chunksLost: 2,
        );
        expect(
          emptyHalfNote(lost, 'Ana', l10n),
          l10n.callTranscriptAudioLost('Ana'),
        );
      });

      Future<TranscriptHalf> withWords(CallHalfReason? reason) async {
        late Map<String, dynamic> wire;
        await writeCallTranscript(
          send: (content, _) async => wire = content,
          callKey: _key,
          senderId: _me,
          deviceId: _device,
          segments: const [TranscriptSegment('hola', atMs: 500)],
          chunksCaptured: 1,
          chunksTranscribed: 1,
          chunksLost: 0,
          chunksRefusedUnsubscribed: 0,
          chunksSuppressed: 0,
          chunksDiscarded: 0,
          keptSpans: const [],
          discardedSpans: const [],
          captureDroppedMs: 0,
          captureRefused: false,
          drainComplete: true,
          reason: reason,
        );
        final content = CallTranscriptContent.fromJson(wire)!;
        return assembleTranscript(
          candidates: [
            TranscriptCandidate(
              senderId: _me,
              originServerTs: 1000,
              segments: content.segments,
              accounting: content.accounting,
              deviceId: content.deviceId,
            ),
          ],
          expectedSenders: [_me],
        ).halves.single;
      }

      test('a stated loss with surviving words reads as incomplete and says '
          'why beside them', () async {
        final tap = await withWords(CallHalfReason.tapFailed);
        expect(tap.state, HalfState.incomplete);
        expect(tap.issue, HalfIssue.writerStatedLoss);
        expect(
          partialHalfNote(tap, 'Ana', l10n),
          l10n.callTranscriptReasonTapFailedPartial('Ana'),
        );
        final recovered = await withWords(CallHalfReason.recoveredPartial);
        expect(recovered.state, HalfState.incomplete);
        expect(
          partialHalfNote(recovered, 'Ana', l10n),
          l10n.callTranscriptReasonRecoveredPartial('Ana'),
        );
        final elsewhere = await withWords(CallHalfReason.notCarrier);
        expect(
          elsewhere.state,
          isNot(HalfState.incomplete),
          reason: 'words held by another device are not a gap in this one',
        );
        final clean = await withWords(null);
        expect(clean.state, isNot(HalfState.incomplete));
        expect(
          partialHalfNote(clean, 'Ana', l10n),
          l10n.callTranscriptPartial('Ana'),
        );
      });

      test('a stated loss on one device survives a merge in either order', () {
        TranscriptCandidate part(String device, CallHalfReason reason) =>
            TranscriptCandidate(
              senderId: _me,
              originServerTs: 1000,
              segments: const [],
              accounting: HalfAccounting(declared: true, reason: reason),
              deviceId: device,
            );
        for (final order in [
          [
            part('A', CallHalfReason.notCarrier),
            part('B', CallHalfReason.tapFailed),
          ],
          // Devices are merged in id order, so the reasons swap devices too.
          [
            part('A', CallHalfReason.tapFailed),
            part('B', CallHalfReason.notCarrier),
          ],
        ]) {
          final half = assembleTranscript(
            candidates: order,
            expectedSenders: [_me],
          ).halves.single;
          expect(half.accounting.reason, CallHalfReason.tapFailed);
          expect(half.state, HalfState.incomplete);
        }
        final withAQuietDevice = assembleTranscript(
          candidates: [
            const TranscriptCandidate(
              senderId: _me,
              originServerTs: 1000,
              segments: [],
              accounting: HalfAccounting(chunksCaptured: 1, declared: true),
              deviceId: 'A',
            ),
            part('B', CallHalfReason.tapFailed),
          ],
          expectedSenders: [_me],
        ).halves.single;
        expect(
          withAQuietDevice.state,
          HalfState.incomplete,
          reason: 'nothing proves device A covered what B lost',
        );
      });

      test('a half emptied by the size limit keeps that explanation over a '
          'stated loss', () {
        final half = assembleTranscript(
          candidates: const [
            TranscriptCandidate(
              senderId: _me,
              originServerTs: 1000,
              segments: [],
              accounting: HalfAccounting(
                chunksCaptured: 2,
                chunksTranscribed: 2,
                truncated: true,
                segmentsOmitted: 3,
                declared: true,
                reason: CallHalfReason.tapFailed,
              ),
            ),
          ],
          expectedSenders: [_me],
        ).halves.single;
        expect(half.issue, HalfIssue.tooLongToSend);
      });

      test('old clients and new ones read each other', () {
        final old = HalfAccounting.fromJson(const {
          'chunks_captured': 0,
          'chunks_transcribed': 0,
          'chunks_lost': 0,
          'capture_refused': false,
          'truncated': false,
          'segments_omitted': 0,
          'drain_complete': true,
        });
        expect(old.declared, isTrue);
        expect(old.reason, isNull);
        expect(old.toJson().containsKey('reason'), isFalse);

        final future = HalfAccounting.fromJson(const {
          'chunks_captured': 0,
          'chunks_transcribed': 0,
          'chunks_lost': 0,
          'capture_refused': false,
          'truncated': false,
          'segments_omitted': 0,
          'drain_complete': true,
          'reason': 'a_cause_from_a_later_client',
        });
        expect(future.declared, isTrue, reason: 'an unknown cause is ignored');
        expect(future.reason, isNull);
      });
    });
  });
}
