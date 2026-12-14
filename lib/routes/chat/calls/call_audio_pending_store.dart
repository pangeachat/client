import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier, compute, kIsWeb;
import 'package:flutter/services.dart' show MethodChannel;

import 'package:crypto/crypto.dart';
import 'package:matrix/matrix.dart' show Logs;
import 'package:path_provider/path_provider.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/calls/call_audio_opus.dart';
import 'package:fluffychat/routes/chat/calls/call_half_reason.dart';
import 'package:fluffychat/routes/chat/calls/pcm_resample.dart';

import 'package:fluffychat/routes/chat/calls/call_audio_rows_stub.dart'
    if (dart.library.js_interop) 'package:fluffychat/routes/chat/calls/call_audio_rows_web.dart';

/// Where a finished call's recording waits between hangup and its audio half
/// confirming, so an app kill or a slow upload does not lose it.
///
/// The sidecar record is the authority; the WAV is only trusted when its length
/// AND content hash match what the sidecar promised, so a partly written file
/// is never uploaded. Statuses move persisting -> persisted -> uploaded -> sent,
/// and a sent item is deleted.
///
/// Before all of them, while the call is still running, an item is `recording`:
/// its raw PCM is appended a few seconds at a time beside the sidecar, which
/// says how many of those bytes were whole when it was written. At hangup the
/// finished WAV replaces it exactly as before. An item still `recording` on a
/// later launch is a call the app did not live to finish: it is closed into a
/// WAV from the bytes on disk and resumed like any other.
class PendingCallAudio {
  final Map<String, dynamic> json;

  const PendingCallAudio(this.json);

  static const recording = 'recording';
  static const persisting = 'persisting';
  static const persisted = 'persisted';
  static const uploaded = 'uploaded';
  static const sent = 'sent';

  /// How long an item may wait before it is given up on.
  static const ttl = Duration(days: 7);

  factory PendingCallAudio.create({
    required String audioTxnId,
    required String? transcriptTxnId,
    required String roomId,
    required String owner,
    required String? deviceId,
    required String generationId,
    required String callKey,
    required int expectedBytes,
    required String contentSha256,
    required Map<String, dynamic> audioContent,
    Map<String, dynamic>? liveTranscriptContent,
    DateTime? now,
  }) => PendingCallAudio({
    'v': 1,
    'status': persisting,
    'audio_txn_id': audioTxnId,
    'transcript_txn_id': ?transcriptTxnId,
    'room_id': roomId,
    'owner': owner,
    'device_id': ?deviceId,
    'generation_id': generationId,
    'call_key': callKey,
    'expected_bytes': expectedBytes,
    'content_sha256': contentSha256,
    // The audio half's content with an empty url; the url is filled in once
    // the upload lands, so a resume sends exactly what the live finish would.
    'audio_content': audioContent,
    // The live 45-second-chunk transcript half, frozen at hangup. What a resume
    // publishes when the app died before any transcript half was built.
    'live_transcript_content': ?liveTranscriptContent,
    'created_at': (now ?? DateTime.now()).millisecondsSinceEpoch,
  });

  /// The in-progress record the recorder writes during a call. Length and
  /// hash are unknown until it is closed, so they are written as zero and
  /// empty; [spooledBytes] is the count of PCM bytes that were whole on disk
  /// when this record was written, and [spooledAt] when that was.
  factory PendingCallAudio.inProgress({
    required String audioTxnId,
    required String? transcriptTxnId,
    required String roomId,
    required String owner,
    required String? deviceId,
    required String generationId,
    required String callKey,
    required Map<String, dynamic> audioContent,
    Map<String, dynamic>? liveTranscriptContent,
    required int spooledBytes,
    required DateTime createdAt,
    required DateTime spooledAt,
  }) => PendingCallAudio({
    'v': 1,
    'status': recording,
    'audio_txn_id': audioTxnId,
    'transcript_txn_id': ?transcriptTxnId,
    'room_id': roomId,
    'owner': owner,
    'device_id': ?deviceId,
    'generation_id': generationId,
    'call_key': callKey,
    'expected_bytes': 0,
    'content_sha256': '',
    'audio_content': audioContent,
    'live_transcript_content': ?liveTranscriptContent,
    'spooled_bytes': spooledBytes,
    'spooled_at': spooledAt.millisecondsSinceEpoch,
    'created_at': createdAt.millisecondsSinceEpoch,
  });

  String get status => json['status'] as String;
  String get audioTxnId => json['audio_txn_id'] as String;
  String? get transcriptTxnId => json['transcript_txn_id'] as String?;
  String get roomId => json['room_id'] as String;
  String get owner => json['owner'] as String;
  String? get deviceId => json['device_id'] as String?;
  String get callKey => json['call_key'] as String;
  int get expectedBytes => json['expected_bytes'] as int;
  String get contentSha256 => json['content_sha256'] as String;
  String? get mxcUrl => json['mxc_url'] as String?;
  DateTime get createdAt =>
      DateTime.fromMillisecondsSinceEpoch(json['created_at'] as int);

  /// See [PendingCallAudio.inProgress]. Zero when absent or malformed, which
  /// closes to nothing rather than to bytes nobody vouched for.
  int get spooledBytes {
    final raw = json['spooled_bytes'];
    return raw is int && raw > 0 ? raw : 0;
  }

  /// When a `recording` item was last written, or null.
  DateTime? get spooledAt {
    final raw = json['spooled_at'];
    return raw is int ? DateTime.fromMillisecondsSinceEpoch(raw) : null;
  }

  /// Whether this item was closed from a call the app did not live to finish.
  bool get recovered => json['recovered'] == true;

  Map<String, dynamic> get audioContent =>
      Map<String, dynamic>.from(json['audio_content'] as Map);

  Map<String, dynamic>? get liveTranscriptContent {
    final raw = json['live_transcript_content'];
    return raw is Map ? Map<String, dynamic>.from(raw) : null;
  }

  PendingCallAudio withStatus(String status, {String? mxcUrl}) =>
      PendingCallAudio({
        ...json,
        'status': status,
        'mxc_url': ?(mxcUrl ?? this.mxcUrl),
      });

  /// Whether [json] has every field this version needs.
  static bool isWellFormed(Object? json) {
    if (json is! Map) return false;
    return json['status'] is String &&
        json['audio_txn_id'] is String &&
        json['room_id'] is String &&
        json['owner'] is String &&
        json['call_key'] is String &&
        json['expected_bytes'] is int &&
        json['content_sha256'] is String &&
        json['audio_content'] is Map &&
        json['created_at'] is int;
  }
}

/// How long a `recording` item must have gone unwritten before a recover may
/// take it for a call that died. A live call writes every few seconds, so this
/// is only ever reached by a dead one -- including one in ANOTHER tab or
/// process, which the in-process guard cannot see. Taking a live recording
/// would post a partial half under the transaction id the real one needs.
const kSpooledRecordingStaleAfter = Duration(minutes: 2);

/// Whether [item] is a `recording` item still too fresh to close. See
/// [kSpooledRecordingStaleAfter].
bool _spoolStillFresh(PendingCallAudio item, DateTime now) {
  final at = item.spooledAt ?? item.createdAt;
  return now.difference(at) < kSpooledRecordingStaleAfter;
}

/// The WAV a `recording` item's spooled [pcm] stands for, and the record that
/// now describes it as `persisted`, or null when nothing usable was saved.
///
/// Only the first [PendingCallAudio.spooledBytes] are trusted (the sidecar is
/// written after the bytes it counts), floored to a whole frame. The audio
/// half it will post is marked `truncated` -- it is shorter than the call, so
/// no full-call mix is built from it -- and `reason: recovered_partial`; the
/// live transcript frozen beside it already carries the same reason.
Future<({PendingCallAudio item, Uint8List wav})?> closeSpooledRecording(
  PendingCallAudio item,
  Uint8List pcm, {
  required CallAudioEncoder? encode,
}) async {
  final audio = item.audioContent;
  final rate = audio['sample_rate'];
  final channels = audio['channels'];
  if (rate is! int || rate <= 0 || channels is! int || channels <= 0) {
    return null;
  }
  final frame = 2 * channels;
  var usable = pcm.length < item.spooledBytes ? pcm.length : item.spooledBytes;
  usable -= usable % frame;
  if (usable <= 0) return null;
  // #Pangea
  // Uploaded at 16 kHz and as Ogg Opus, as a half finished in the call is
  // (the WAV when the codec fails).
  final uploadRate = uploadSampleRateFor(rate, channels);
  final kept = Uint8List.sublistView(pcm, 0, usable);
  final upload = await callAudioForUpload(
    uploadRate == rate ? kept : await downsamplePcm16MonoForUpload(kept, rate),
    sampleRate: uploadRate,
    channels: channels,
    encode: encode,
  );
  final wav = upload.bytes;
  // Pangea#
  final durationMs = (usable ~/ frame) * 1000 ~/ rate;
  final closed = PendingCallAudio({
    ...item.json,
    'status': PendingCallAudio.persisted,
    'expected_bytes': wav.length,
    'content_sha256': await callAudioSha256(wav),
    'recovered': true,
    'audio_content': {
      ...audio,
      'url': '',
      'size': wav.length,
      'duration_ms': durationMs,
      'sample_rate': uploadRate,
      'mimetype': upload.mimetype,
      'codec': upload.codec,
      'truncated': true,
      'reason': CallHalfReason.recoveredPartial.wire,
    },
  });
  return (item: closed, wav: wav);
}

/// The hex sha256 of [bytes], off the UI thread where the platform allows.
Future<String> callAudioSha256(Uint8List bytes) =>
    compute(_sha256Hex, bytes, debugLabel: 'call audio sha256');

String _sha256Hex(Uint8List bytes) => sha256.convert(bytes).toString();

abstract class CallAudioPendingStore {
  /// Writes [item] and its [wav] durably: sidecar `persisting` first, then the
  /// WAV, then the sidecar `persisted`. Returns false (and logs) on failure;
  /// never throws.
  Future<bool> persist(PendingCallAudio item, Uint8List wav);

  /// Replaces the sidecar for [item] (a status change). Atomic.
  Future<void> update(PendingCallAudio item);

  /// Deletes everything held for [audioTxnId].
  Future<void> delete(String audioTxnId);

  /// Settles whatever a crash left, applies the retention rules, and returns
  /// every item that still needs work.
  Future<List<PendingCallAudio>> recover();

  /// The WAV for [item] if it still matches its length and hash, else null.
  Future<Uint8List?> readVerified(PendingCallAudio item);

  /// Deletes every item [owner] holds. Run when that account signs out.
  Future<void> purgeOwner(String owner);

  /// Writes [pcm] at byte [offset] of [item]'s in-progress recording, dropping
  /// anything already past [offset], then writes [item] (status `recording`)
  /// as its record. Marks the item as this process's own, so a recover here
  /// never takes it while the call is live. Returns false (and logs why) on
  /// failure; never throws.
  Future<bool> appendRecording(
    PendingCallAudio item,
    int offset,
    Uint8List pcm,
  );

  /// Deletes an in-progress recording: a generation that was superseded or
  /// canceled, or a call this device turned out not to carry. Never throws.
  Future<void> discardRecording(String audioTxnId);
}

/// The most items, and bytes, held at once. Older items past either are
/// dropped first.
const kMaxPendingCallAudioItems = 5;
const kMaxPendingCallAudioBytes = 300 * 1024 * 1024;

const _lostKey = 'call_audio_pending.lost';

void _reportLost(String reason, String audioTxnId) {
  Logs().w('A pending call recording was dropped: $reason');
  ErrorHandler.logErrorOnce(
    key: '$_lostKey:$audioTxnId',
    e: Exception('A pending call recording was dropped: $reason'),
    data: {'reason': reason},
  );
}

/// Keeps the newest items within [kMaxPendingCallAudioItems] and
/// [kMaxPendingCallAudioBytes], newest first, and hands the rest to [drop].
Future<List<PendingCallAudio>> _withinCap(
  List<PendingCallAudio> items,
  Future<void> Function(PendingCallAudio item) drop,
) async {
  items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  final kept = <PendingCallAudio>[];
  var bytes = 0;
  for (final item in items) {
    if (kept.length >= kMaxPendingCallAudioItems ||
        bytes + item.expectedBytes > kMaxPendingCallAudioBytes) {
      _reportLost('over the pending recordings cap', item.audioTxnId);
      await drop(item);
      continue;
    }
    bytes += item.expectedBytes;
    kept.add(item);
  }
  return kept;
}

/// Whether a recording is waiting on the web store, so the tab can ask before
/// it closes.
final ValueNotifier<bool> callAudioWaitingToSend = ValueNotifier(false);

/// What the web store needs of its database: records and WAVs, by the audio
/// half's transaction id. Each write is durable when it returns.
abstract class PendingCallAudioRows {
  /// Replaces the record only if it is still there, in ONE transaction: read
  /// and write apart, a purge by another tab in between would be undone.
  Future<void> updateRecord(String id, String json);

  /// The record and its WAV in ONE transaction: both or neither, so no tab,
  /// dead or alive, can leave or see one without the other.
  Future<void> putRecording(String id, String json, Uint8List wav);
  Future<String?> getRecord(String id);
  Future<Uint8List?> getWav(String id);
  Future<void> remove(String id);
  Future<List<String>> ids();
}

/// The pieces of an in-progress recording, for a row store that can hold them.
/// A separate interface so a row store without it still works: it simply
/// keeps nothing during the call, as before.
abstract class PendingCallAudioPieces {
  /// Drops every piece of [id] at or past [offset], stores [bytes] as the
  /// piece at [offset], and replaces [id]'s record with [json], in ONE
  /// transaction.
  Future<void> putPiece(String id, int offset, Uint8List bytes, String json);

  /// Every piece of [id] with its offset, lowest offset first.
  Future<List<(int, Uint8List)>> pieces(String id);

  /// Drops every piece of [id], leaving its record and WAV alone.
  Future<void> removePieces(String id);

  /// In ONE transaction, and only while [id]'s record is still exactly
  /// [expected]: with [wav], replaces the record with [json], stores [wav]
  /// and drops every piece; without, drops the record, its WAV and its
  /// pieces. Returns whether it did. What makes closing a dead tab's
  /// recording safe against another tab that finished, purged or changed it
  /// in the meantime.
  Future<bool> settleRecordingIf(
    String id,
    String expected, {
    String? json,
    Uint8List? wav,
  });
}

/// The native store's rules over [PendingCallAudioRows]: never a WAV without
/// its record or the reverse, here by writing both in one transaction; judged by
/// length and hash on the way back; the same retention window and cap; purged
/// with the account.
class RowsCallAudioPendingStore implements CallAudioPendingStore {
  final PendingCallAudioRows _rows;
  final DateTime Function() _now;

  /// Encodes a half closed from its spool ([encodeCallAudioOpus] in the
  /// app); null closes it to a WAV.
  final CallAudioEncoder? encodeAudio;

  RowsCallAudioPendingStore(
    this._rows, {
    DateTime Function()? clock,
    this.encodeAudio,
  }) : _now = clock ?? DateTime.now;

  /// Recordings this tab is writing right now; see [appendRecording].
  final Set<String> _spooling = {};

  @override
  Future<bool> appendRecording(
    PendingCallAudio item,
    int offset,
    Uint8List pcm,
  ) async {
    final rows = _rows;
    if (rows is! PendingCallAudioPieces) return false;
    _spooling.add(item.audioTxnId);
    try {
      await (rows as PendingCallAudioPieces).putPiece(
        item.audioTxnId,
        offset,
        pcm,
        jsonEncode(item.json),
      );
      return true;
    } catch (e, s) {
      Logs().w(
        'Could not save part of the call recording in this browser',
        e,
        s,
      );
      return false;
    }
  }

  @override
  Future<void> discardRecording(String audioTxnId) async {
    _spooling.remove(audioTxnId);
    try {
      await delete(audioTxnId);
    } catch (e, s) {
      Logs().w('Could not discard a call recording in progress', e, s);
    }
  }

  /// The spooled bytes of [id], as the file the native store keeps would
  /// hold them. A piece written at an offset truncated the recording there
  /// (`putPiece` drops pieces starting at or past it), so pieces in offset
  /// order are also in write order and a later one overwrites the tail of an
  /// earlier one it overlaps. Stops at a gap.
  static Uint8List joinPieces(List<(int, Uint8List)> pieces) {
    var length = 0;
    var capacity = 0;
    for (final (offset, bytes) in pieces) {
      if (offset > length) break;
      length = offset + bytes.length;
      if (length > capacity) capacity = length;
    }
    final out = Uint8List(capacity);
    length = 0;
    for (final (offset, bytes) in pieces) {
      if (offset > length) break;
      out.setRange(offset, offset + bytes.length, bytes);
      length = offset + bytes.length;
    }
    return Uint8List.sublistView(out, 0, length);
  }

  /// Closes a `recording` item a dead tab left, or drops it when nothing
  /// usable was saved, in either case only if its record is still [raw].
  Future<PendingCallAudio?> _closeRecording(
    PendingCallAudio item,
    String raw,
  ) async {
    final rows = _rows;
    if (rows is! PendingCallAudioPieces) return null;
    final pieces = rows as PendingCallAudioPieces;
    final closed = await closeSpooledRecording(
      item,
      joinPieces(await pieces.pieces(item.audioTxnId)),
      encode: encodeAudio,
    );
    if (closed == null) {
      if (await pieces.settleRecordingIf(item.audioTxnId, raw)) {
        _reportLost('nothing of the recording was saved', item.audioTxnId);
      }
      return null;
    }
    final settled = await pieces.settleRecordingIf(
      item.audioTxnId,
      raw,
      json: jsonEncode(closed.item.json),
      wav: closed.wav,
    );
    return settled ? closed.item : null;
  }

  Future<void> _removePieces(String id) async {
    final rows = _rows;
    if (rows is! PendingCallAudioPieces) return;
    await (rows as PendingCallAudioPieces).removePieces(id);
  }

  @override
  Future<bool> persist(PendingCallAudio item, Uint8List wav) async {
    _spooling.remove(item.audioTxnId);
    try {
      await _rows.putRecording(
        item.audioTxnId,
        jsonEncode(item.withStatus(PendingCallAudio.persisted).json),
        wav,
      );
      callAudioWaitingToSend.value = true;
      // The finished WAV replaces what was saved during the call.
      try {
        await _removePieces(item.audioTxnId);
      } catch (e, s) {
        Logs().w('Could not clear the call recording saved mid-call', e, s);
      }
      return true;
    } catch (e, s) {
      Logs().w('Could not keep the call recording in this browser', e, s);
      return false;
    }
  }

  @override
  Future<void> update(PendingCallAudio item) async {
    // Never resurrects a deleted item.
    await _rows.updateRecord(item.audioTxnId, jsonEncode(item.json));
  }

  @override
  Future<void> delete(String audioTxnId) async {
    await _rows.remove(audioTxnId);
    await _noteWaiting();
  }

  Future<void> _noteWaiting() async {
    callAudioWaitingToSend.value = (await _rows.ids()).isNotEmpty;
  }

  Future<bool> _complete(PendingCallAudio item) async {
    final wav = await _rows.getWav(item.audioTxnId);
    return wav != null &&
        wav.length == item.expectedBytes &&
        await callAudioSha256(wav) == item.contentSha256;
  }

  @override
  Future<List<PendingCallAudio>> recover() async {
    final List<String> ids;
    try {
      ids = await _rows.ids();
    } catch (e, s) {
      Logs().w('Could not list the pending call recordings', e, s);
      return const [];
    }
    final items = <PendingCallAudio>[];
    final now = _now();
    for (final id in ids) {
      if (_spooling.contains(id)) continue;
      try {
        final raw = await _rows.getRecord(id);
        final json = raw == null ? null : jsonDecode(raw);
        if (!PendingCallAudio.isWellFormed(json)) {
          _reportLost('an unreadable record', id);
          await _rows.remove(id);
          continue;
        }
        final item = PendingCallAudio(Map<String, dynamic>.from(json as Map));
        if (now.difference(item.createdAt) > PendingCallAudio.ttl) {
          _reportLost('older than its retention window', id);
          await _rows.remove(id);
          continue;
        }
        if (item.status == PendingCallAudio.sent) {
          await _rows.remove(id);
          continue;
        }
        if (item.status == PendingCallAudio.recording) {
          // Another tab may still be in this call: left alone until stale.
          if (_spoolStillFresh(item, now)) continue;
          final closed = await _closeRecording(item, raw!);
          if (closed != null) items.add(closed);
          continue;
        }
        if (!await _complete(item)) {
          _reportLost('its recording was incomplete', id);
          await _rows.remove(id);
          continue;
        }
        items.add(item);
      } catch (e, s) {
        Logs().w('Could not recover a pending call recording', e, s);
      }
    }
    final kept = await _withinCap(
      items,
      (item) => _rows.remove(item.audioTxnId),
    );
    await _noteWaiting();
    return kept;
  }

  @override
  Future<Uint8List?> readVerified(PendingCallAudio item) async =>
      await _complete(item) ? _rows.getWav(item.audioTxnId) : null;

  @override
  Future<void> purgeOwner(String owner) async {
    try {
      for (final id in await _rows.ids()) {
        final raw = await _rows.getRecord(id);
        if (raw == null) continue;
        final json = jsonDecode(raw);
        if (json is Map && json['owner'] == owner) await _rows.remove(id);
      }
      await _noteWaiting();
    } catch (e, s) {
      Logs().w('Could not purge the pending call recordings', e, s);
    }
  }
}

/// Held in memory only. The store the tests use.
class InMemoryCallAudioPendingStore implements CallAudioPendingStore {
  final Map<String, PendingCallAudio> _items = {};
  final Map<String, Uint8List> _wavs = {};
  final Map<String, Uint8List> _pcm = {};
  final Set<String> _spooling = {};
  final DateTime Function() _now;

  /// See [RowsCallAudioPendingStore.encodeAudio].
  final CallAudioEncoder? encodeAudio;

  InMemoryCallAudioPendingStore({DateTime Function()? clock, this.encodeAudio})
    : _now = clock ?? DateTime.now;

  /// The bytes spooled for [audioTxnId] so far, for a test to inspect.
  Uint8List? spooledPcmForTest(String audioTxnId) => _pcm[audioTxnId];

  /// Forgets which recordings this "process" is writing, as a restart would.
  void restartForTest() => _spooling.clear();

  @override
  Future<bool> appendRecording(
    PendingCallAudio item,
    int offset,
    Uint8List pcm,
  ) async {
    _spooling.add(item.audioTxnId);
    final before = _pcm[item.audioTxnId] ?? Uint8List(0);
    final keep = offset < before.length ? offset : before.length;
    _pcm[item.audioTxnId] = Uint8List.fromList([
      ...Uint8List.sublistView(before, 0, keep),
      ...pcm,
    ]);
    _items[item.audioTxnId] = item;
    return true;
  }

  @override
  Future<void> discardRecording(String audioTxnId) async {
    _spooling.remove(audioTxnId);
    await delete(audioTxnId);
  }

  @override
  Future<bool> persist(PendingCallAudio item, Uint8List wav) async {
    _spooling.remove(item.audioTxnId);
    _items[item.audioTxnId] = item.withStatus(PendingCallAudio.persisted);
    _wavs[item.audioTxnId] = wav;
    _pcm.remove(item.audioTxnId);
    return true;
  }

  @override
  Future<void> update(PendingCallAudio item) async {
    if (!_items.containsKey(item.audioTxnId)) return;
    _items[item.audioTxnId] = item;
  }

  @override
  Future<void> delete(String audioTxnId) async {
    _items.remove(audioTxnId);
    _wavs.remove(audioTxnId);
    _pcm.remove(audioTxnId);
  }

  @override
  Future<List<PendingCallAudio>> recover() async {
    final now = _now();
    final kept = <PendingCallAudio>[];
    for (final item in _items.values.toList()) {
      if (_spooling.contains(item.audioTxnId)) continue;
      if (now.difference(item.createdAt) > PendingCallAudio.ttl) {
        _reportLost('older than its retention window', item.audioTxnId);
        await delete(item.audioTxnId);
      } else if (item.status == PendingCallAudio.sent) {
        await delete(item.audioTxnId);
      } else if (item.status == PendingCallAudio.recording) {
        if (_spoolStillFresh(item, now)) continue;
        final closed = await closeSpooledRecording(
          item,
          _pcm[item.audioTxnId] ?? Uint8List(0),
          encode: encodeAudio,
        );
        // Only over the record that was read: a discard, purge or finish in
        // the meantime wins, as it does in the other two stores.
        if (!identical(_items[item.audioTxnId], item) ||
            _spooling.contains(item.audioTxnId)) {
          continue;
        }
        // No await from the check above to the end of this block.
        _pcm.remove(item.audioTxnId);
        _wavs.remove(item.audioTxnId);
        if (closed == null) {
          _items.remove(item.audioTxnId);
          _reportLost('nothing of the recording was saved', item.audioTxnId);
          continue;
        }
        _items[item.audioTxnId] = closed.item;
        _wavs[item.audioTxnId] = closed.wav;
        kept.add(closed.item);
      } else {
        kept.add(item);
      }
    }
    return kept;
  }

  @override
  Future<Uint8List?> readVerified(PendingCallAudio item) async =>
      _wavs[item.audioTxnId];

  @override
  Future<void> purgeOwner(String owner) async {
    for (final item in _items.values.toList()) {
      if (item.owner == owner) await delete(item.audioTxnId);
    }
  }
}

/// The native store: one directory under application support, one sidecar
/// JSON plus one WAV per item, named by the sha256 of the audio half's
/// transaction id (the id itself carries user and device ids and characters a
/// file name cannot).
///
/// Every sidecar write is tmp -> fsync -> rename, so a kill mid-write leaves
/// the previous state. There is no directory fsync in Dart, so a POWER loss
/// right after a rename may lose an item; an app kill cannot.
class FileCallAudioPendingStore implements CallAudioPendingStore {
  final Future<Directory> Function() _root;
  final DateTime Function() _now;

  /// See [RowsCallAudioPendingStore.encodeAudio].
  final CallAudioEncoder? encodeAudio;

  FileCallAudioPendingStore({
    Future<Directory> Function()? root,
    DateTime Function()? clock,
    this.encodeAudio,
  }) : _root = root ?? _defaultRoot,
       _now = clock ?? DateTime.now;

  static const dirName = 'pangea_call_audio_pending';

  static Future<Directory> _defaultRoot() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/$dirName');
  }

  Directory? _dir;

  Future<Directory> _ensureDir() async {
    final existing = _dir;
    if (existing != null) return existing;
    final dir = await _root();
    await dir.create(recursive: true);
    await _excludeFromBackup(dir);
    return _dir = dir;
  }

  static String nameFor(String audioTxnId) =>
      sha256.convert(utf8.encode(audioTxnId)).toString();

  File _sidecar(Directory dir, String h) => File('${dir.path}/$h.json');
  File _sidecarTmp(Directory dir, String h) => File('${dir.path}/$h.json.tmp');
  File _wav(Directory dir, String h) => File('${dir.path}/$h.wav');
  File _wavTmp(Directory dir, String h) => File('${dir.path}/$h.wav.tmp');

  /// The raw PCM of a recording still in progress. Never trusted past the
  /// sidecar's `spooled_bytes`, which is written after the bytes it counts.
  File _pcm(Directory dir, String h) => File('${dir.path}/$h.pcm');

  Future<void> _writeSidecar(Directory dir, PendingCallAudio item) async {
    final h = nameFor(item.audioTxnId);
    final tmp = _sidecarTmp(dir, h);
    await tmp.writeAsBytes(utf8.encode(jsonEncode(item.json)), flush: true);
    await tmp.rename(_sidecar(dir, h).path);
  }

  /// Being written by this process right now, which [recover] must not take
  /// for what a crash left: it now runs through a live session, not only at
  /// launch.
  final Set<String> _writing = {};

  /// Recordings this process is writing DURING a call, which [recover] must
  /// never close: the call is still live. Cleared when the recording is
  /// finished ([persist]) or dropped ([discardRecording], [delete]).
  final Set<String> _spooling = {};

  /// One at a time: every write, discard, finish, delete and purge, and the
  /// closing of a dead call's recording. Closing re-checks the item under
  /// this, so nothing this process does to it can land part way through.
  Future<void> _lockChain = Future.value();

  Future<T> _exclusive<T>(Future<T> Function() op) {
    final result = _lockChain.then((_) => op());
    _lockChain = result.then((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  @override
  Future<bool> appendRecording(
    PendingCallAudio item,
    int offset,
    Uint8List pcm,
  ) => _exclusive(() async {
    final h = nameFor(item.audioTxnId);
    _spooling.add(h);
    try {
      final dir = await _ensureDir();
      // The bytes first, then the sidecar that counts them: a kill between
      // the two leaves bytes nobody vouched for, never a count past the bytes.
      final raf = await _pcm(dir, h).open(mode: FileMode.append);
      try {
        await raf.truncate(offset);
        await raf.setPosition(offset);
        await raf.writeFrom(pcm);
        await raf.flush();
      } finally {
        await raf.close();
      }
      await _writeSidecar(dir, item);
      return true;
    } catch (e, s) {
      Logs().w('Could not save part of the call recording on disk', e, s);
      // Nothing half written stays behind: bytes with no record would be
      // missed by a sign-out purge, which goes by the records.
      _spooling.remove(h);
      try {
        await _deleteName(await _ensureDir(), h);
      } catch (e, s) {
        Logs().w('Could not clear a failed call recording write', e, s);
      }
      return false;
    }
  });

  @override
  Future<void> discardRecording(String audioTxnId) => _exclusive(() async {
    final h = nameFor(audioTxnId);
    _spooling.remove(h);
    try {
      await _deleteName(await _ensureDir(), h);
    } catch (e, s) {
      Logs().w('Could not discard a call recording in progress', e, s);
    }
  });

  /// Whether [h]'s record on disk is a call still being recorded that has
  /// been written within [kSpooledRecordingStaleAfter] of [now].
  Future<bool> _isFreshRecording(Directory dir, String h, DateTime now) async {
    try {
      final sidecar = _sidecar(dir, h);
      if (!await sidecar.exists()) return false;
      final json = jsonDecode(await sidecar.readAsString());
      if (!PendingCallAudio.isWellFormed(json)) return false;
      final item = PendingCallAudio(Map<String, dynamic>.from(json as Map));
      return item.status == PendingCallAudio.recording &&
          _spoolStillFresh(item, now);
    } catch (_) {
      // silent-ok: an unreadable record is judged, and reported, by the
      // recovery that follows.
      return false;
    }
  }

  /// Whether [h]'s record on disk is a call still being recorded.
  Future<bool> _isRecording(Directory dir, String h) async {
    try {
      final sidecar = _sidecar(dir, h);
      if (!await sidecar.exists()) return false;
      final json = jsonDecode(await sidecar.readAsString());
      return json is Map && json['status'] == PendingCallAudio.recording;
    } catch (_) {
      // silent-ok: an unreadable record is not one to keep in place of the
      // `persisting` record written below; recover() reports it.
      return false;
    }
  }

  @override
  Future<bool> persist(PendingCallAudio item, Uint8List wav) =>
      _exclusive(() => _persist(item, wav));

  Future<bool> _persist(PendingCallAudio item, Uint8List wav) async {
    final h = nameFor(item.audioTxnId);
    _writing.add(h);
    _spooling.remove(h);
    try {
      final dir = await _ensureDir();
      final pcm = _pcm(dir, h);
      // 1. The sidecar FIRST, carrying the length and hash the WAV must match:
      // whatever a crash leaves behind is judged against it. Skipped while
      // the record of a recording saved during the call is on disk: it stays
      // the record until step 4, so a kill before then closes that recording
      // instead of losing both.
      if (!await _isRecording(dir, h)) {
        await _writeSidecar(dir, item.withStatus(PendingCallAudio.persisting));
      }
      // 2-3. The WAV, fsynced under a temporary name, then renamed into place.
      final tmp = _wavTmp(dir, h);
      await tmp.writeAsBytes(wav, flush: true);
      await tmp.rename(_wav(dir, h).path);
      // 4. Only now does the sidecar say the recording is safely on disk.
      await _writeSidecar(dir, item.withStatus(PendingCallAudio.persisted));
      // 5. What was saved during the call is superseded by the finished WAV.
      if (await pcm.exists()) await pcm.delete();
      return true;
    } catch (e, s) {
      Logs().w('Could not keep the call recording on disk', e, s);
      return false;
    } finally {
      _writing.remove(h);
    }
  }

  @override
  Future<void> update(PendingCallAudio item) => _exclusive(() async {
    final dir = await _ensureDir();
    // Never resurrects a deleted item: a status update for an item that is no
    // longer on disk is a no-op.
    if (!await _sidecar(dir, nameFor(item.audioTxnId)).exists()) return;
    await _writeSidecar(dir, item);
  });

  @override
  Future<void> delete(String audioTxnId) => _exclusive(() async {
    final dir = await _ensureDir();
    final h = nameFor(audioTxnId);
    _spooling.remove(h);
    await _deleteName(dir, h);
  });

  Future<void> _deleteName(Directory dir, String h) async {
    // The WAV first, the sidecar last: a crash in between leaves a sidecar
    // with no WAV, which recovery drops; never a WAV nothing describes.
    for (final f in [
      _pcm(dir, h),
      _wav(dir, h),
      _wavTmp(dir, h),
      _sidecarTmp(dir, h),
      _sidecar(dir, h),
    ]) {
      try {
        if (await f.exists()) await f.delete();
      } catch (e, s) {
        Logs().w('Could not delete a pending call recording file', e, s);
      }
    }
  }

  Future<bool> _matches(File f, PendingCallAudio item) async {
    if (!await f.exists()) return false;
    if (await f.length() != item.expectedBytes) return false;
    final bytes = await f.readAsBytes();
    return await callAudioSha256(bytes) == item.contentSha256;
  }

  @override
  Future<List<PendingCallAudio>> recover() async {
    final Directory dir;
    try {
      dir = await _ensureDir();
    } catch (e, s) {
      Logs().w('Could not open the pending call recordings', e, s);
      return const [];
    }
    final names = <String>{};
    try {
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final base = entity.uri.pathSegments.last;
        final dot = base.indexOf('.');
        if (dot <= 0) continue;
        names.add(base.substring(0, dot));
      }
    } catch (e, s) {
      Logs().w('Could not list the pending call recordings', e, s);
      return const [];
    }

    final items = <PendingCallAudio>[];
    final now = _now();
    for (final h in names) {
      try {
        // Each item under the lock, re-checked there: this process may have
        // started writing, finishing or dropping it since the list was taken,
        // and nothing it does may land part way through this.
        final kept = await _exclusive<PendingCallAudio?>(() async {
          if (_spooling.contains(h) || _writing.contains(h)) return null;
          // A call still being recorded, perhaps by another process, is left
          // alone entirely -- its temporary record included -- until stale.
          if (await _isFreshRecording(dir, h, now)) return null;
          // So is another process's first mid-call write, which puts its
          // audio down just before its record.
          final pcm = _pcm(dir, h);
          if (!await _sidecar(dir, h).exists() &&
              await pcm.exists() &&
              now.difference(await pcm.lastModified()) <
                  kSpooledRecordingStaleAfter) {
            return null;
          }
          // A sidecar write that never reached its rename: the previous state
          // (if any) is the real one.
          final sidecarTmp = _sidecarTmp(dir, h);
          if (await sidecarTmp.exists()) await sidecarTmp.delete();

          final sidecar = _sidecar(dir, h);
          if (!await sidecar.exists()) {
            // The sidecar is always written first, so a WAV without one is not
            // a state this store produces.
            _reportLost('a recording with no record', h);
            await _deleteName(dir, h);
            return null;
          }
          final json = jsonDecode(await sidecar.readAsString());
          if (!PendingCallAudio.isWellFormed(json)) {
            _reportLost('an unreadable record', h);
            await _deleteName(dir, h);
            return null;
          }
          var item = PendingCallAudio(Map<String, dynamic>.from(json as Map));
          if (nameFor(item.audioTxnId) != h) {
            _reportLost('a record filed under the wrong name', h);
            await _deleteName(dir, h);
            return null;
          }
          if (now.difference(item.createdAt) > PendingCallAudio.ttl) {
            _reportLost('older than its retention window', item.audioTxnId);
            await _deleteName(dir, h);
            return null;
          }
          if (item.status == PendingCallAudio.sent) {
            // Sent, and the deletes after it did not finish.
            await _deleteName(dir, h);
            return null;
          }
          if (item.status == PendingCallAudio.recording) {
            // Another process may still be in this call: left alone until stale.
            if (_spoolStillFresh(item, now)) return null;
            return _closeRecording(dir, h, item);
          }
          // A finished item whose mid-call bytes were not cleared.
          final strayPcm = _pcm(dir, h);
          if (await strayPcm.exists()) await strayPcm.delete();

          // Judged by CONTENT, not by name: either file may be the complete one
          // depending on where a crash landed.
          final wav = _wav(dir, h);
          final tmp = _wavTmp(dir, h);
          File? complete;
          if (await _matches(wav, item)) {
            complete = wav;
          } else if (await _matches(tmp, item)) {
            if (await wav.exists()) await wav.delete();
            await tmp.rename(wav.path);
            complete = wav;
          }
          if (await tmp.exists()) await tmp.delete();
          if (complete == null) {
            _reportLost(
              'its recording was incomplete on disk',
              item.audioTxnId,
            );
            await _deleteName(dir, h);
            return null;
          }
          if (item.status == PendingCallAudio.persisting) {
            item = item.withStatus(PendingCallAudio.persisted);
            await _writeSidecar(dir, item);
          }
          return item;
        });
        if (kept != null) items.add(kept);
      } catch (e, s) {
        Logs().w('Could not recover a pending call recording', e, s);
      }
    }

    return _withinCap(
      items,
      (item) => _exclusive(() => _deleteName(dir, nameFor(item.audioTxnId))),
    );
  }

  /// Closes a `recording` item a dead process left into a WAV, written like
  /// [persist] writes one, or drops it when nothing usable was saved.
  Future<PendingCallAudio?> _closeRecording(
    Directory dir,
    String h,
    PendingCallAudio item,
  ) async {
    final pcm = _pcm(dir, h);
    final closed = await closeSpooledRecording(
      item,
      await pcm.exists() ? await pcm.readAsBytes() : Uint8List(0),
      encode: encodeAudio,
    );
    if (closed == null) {
      _reportLost('nothing of the recording was saved', item.audioTxnId);
      await _deleteName(dir, h);
      return null;
    }
    // A WAV a finish was part way through writing is not this one.
    final tmp = _wavTmp(dir, h);
    await tmp.writeAsBytes(closed.wav, flush: true);
    await tmp.rename(_wav(dir, h).path);
    await _writeSidecar(dir, closed.item);
    // The bytes last: a kill before this closes the same bytes again.
    await pcm.delete();
    return closed.item;
  }

  @override
  Future<Uint8List?> readVerified(PendingCallAudio item) async {
    final dir = await _ensureDir();
    final f = _wav(dir, nameFor(item.audioTxnId));
    if (!await f.exists()) return null;
    final bytes = await f.readAsBytes();
    if (bytes.length != item.expectedBytes ||
        await callAudioSha256(bytes) != item.contentSha256) {
      return null;
    }
    return bytes;
  }

  @override
  Future<void> purgeOwner(String owner) => _exclusive(() => _purgeOwner(owner));

  Future<void> _purgeOwner(String owner) async {
    final Directory dir;
    try {
      dir = await _ensureDir();
    } catch (e, s) {
      Logs().w('Could not open the pending call recordings to purge', e, s);
      return;
    }
    try {
      await for (final entity in dir.list()) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        try {
          final json = jsonDecode(await entity.readAsString());
          if (json is Map && json['owner'] == owner) {
            final base = entity.uri.pathSegments.last;
            await _deleteName(dir, base.substring(0, base.indexOf('.')));
          }
        } catch (e, s) {
          Logs().w('Could not read a pending call recording to purge', e, s);
        }
      }
      // Audio no record names (a process killed during its first mid-call
      // write) cannot be attributed to anyone, so it goes too.
      await for (final entity in dir.list()) {
        if (entity is! File || !entity.path.endsWith('.pcm')) continue;
        final base = entity.uri.pathSegments.last;
        final h = base.substring(0, base.indexOf('.'));
        if (!await _sidecar(dir, h).exists()) await _deleteName(dir, h);
      }
    } catch (e, s) {
      Logs().w('Could not purge the pending call recordings', e, s);
    }
  }

  static const _backupChannel = MethodChannel('chat.pangea/backup_exclusion');

  /// Keeps the recordings out of the device backup. Android: the app opts out
  /// of backup entirely (`allowBackup="false"`). iOS: application support IS
  /// backed up, so the directory is flagged excluded; best-effort, logged.
  static Future<void> _excludeFromBackup(Directory dir) async {
    if (kIsWeb || !Platform.isIOS) return;
    try {
      await _backupChannel.invokeMethod<bool>('exclude', dir.path);
    } catch (e, s) {
      Logs().w('Could not exclude call recordings from the backup', e, s);
    }
  }
}

/// The store this platform uses: on disk where there is a file system, in
/// IndexedDB on the web.
CallAudioPendingStore pendingCallAudioStoreForPlatform() =>
    kIsWeb ? _sharedWebStore : _sharedFileStore;

final FileCallAudioPendingStore _sharedFileStore = FileCallAudioPendingStore(
  encodeAudio: encodeCallAudioOpus,
);
final RowsCallAudioPendingStore _sharedWebStore = RowsCallAudioPendingStore(
  indexedDbPendingCallAudioRows(),
  encodeAudio: encodeCallAudioOpus,
);
