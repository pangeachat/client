---
description: "What the client decides about 1:1 calls: ringing, ending, recording, and who reads the transcript."
applyTo: "lib/routes/chat/calls/**,pangea_packages/pangea_call_capture/**,lib/widgets/matrix.dart,ios/Runner/Info.plist,pubspec.yaml,lib/utils/background_push.dart,lib/utils/push_helper.dart"
public: true
---

# Voice & Video Calls — Client

## Purpose

Two learners in a direct chat can talk by voice or video, and each person's speech counts toward their own learning. The [org doc](../../../.github/.github/instructions/voice-video-calls.instructions.md) owns why calls exist, rollout, analytics, consent and pricing; [call-device-ownership](call-device-ownership.instructions.md) owns two devices in one call.

## The experience

1. The call button is greyed until the other person has joined the chat.
2. A call rings the other person's devices, even a locked phone; unanswered, it becomes "Missed call".
3. Leaving the chat mid-call keeps the call, as a floating tile.
4. Afterwards the chat shows one card and a transcript that reads like the chat.
5. Calls are recorded and saved for learning; the privacy policy says so<!-- private -->, and the call screen shows no notice<!-- /private -->.

## Decisions

<!-- private -->
Decision; reason. Who re-decides is unassigned throughout.
<!-- /private -->

### The call

- The call belongs to the app, not a screen: leaving the chat never hangs up, and messaging carries on.
<!-- private -->
- Call media is not end-to-end encrypted: our chats are unencrypted, and the standard then forbids it.
- Our Matrix library stays pinned, moved only for a named fix: calls rely on parts with no stable contract.
<!-- /private -->
- Calling needs both people joined; otherwise it rings nobody.
- Without a working microphone a call usually fails. If it goes on, the app says "They cannot hear you: your microphone did not start".<!-- private --> Anything else degrades.<!-- /private -->

### Ending and coming back

- Pressing end ends it for both; only someone who vanished gets a grace window.
- Declined or unanswered is told apart from failed: the caller is owed the reason.
- Leaving the chat for good, not only its screen, ends the call; a call cannot outlive its chat.
- A ring during a call is declined as busy, unless both people called each other at once.
<!-- private -->
- A crashed device may offer to rejoin for about ninety seconds; declining ends the call.
<!-- /private -->
- Both people see the same call clock.

- One card per call when either side survived, worded the same in the chat list; a call both people reloaded out of leaves none<!-- private --> ([.github#410](https://github.com/pangeachat/.github/issues/410))<!-- /private -->.
- Talk time (card, analytics) excludes stretches nobody could hear; the on-screen length does not.

### Recording

- Each device records only its own speaker<!-- private -->, after echo cancellation<!-- /private -->, so nobody is credited with another's voice.
- Nothing is recorded while ringing, while the other person is gone or offline, or while muted.
- One device per account records, so speech never counts twice<!-- private -->; a call moved between devices has two recordings<!-- /private -->.
<!-- private -->
- Silence is not transcribed; providers invent words for it ([call-silence-trim-design](call-silence-trim-design.instructions.md)).
- The call screen shows no recording notice; the privacy policy says that calls are recorded and who can hear them.
<!-- /private -->
- Call audio, never video, is saved in the chat like a voice message<!-- private -->, with the same retention; unsent, it waits on the device, even on web<!-- /private -->.
- Both people in the call can play the recordings, with or without Pro. When the call is part of an activity, everyone in the session and the course's teachers can too.
- A whole-call recording is shown only when every piece is accounted for.

### The transcript

<!-- private -->
- The saved recording is transcribed after the call, live transcription is the fallback, and each side succeeds or fails alone.
<!-- /private -->
- Transcription is paid: a subscriber's app also fills in the other person's side. With no subscriber nothing is transcribed, though the audio is kept; anyone without Pro sees a locked placeholder.
- Each side may use either of its speaker's languages<!-- private -->, fixed at call start; others usually come back empty<!-- /private -->.
<!-- private -->
- Only the two chat members get a section, so a forged card cannot add a speaker.
- Sides merge on the call server's clock, so a wrong phone clock never changes who spoke first.
<!-- /private -->
- A side that cannot be ordered shows each speaker separately.<!-- private --> Pauses are not drawn.<!-- /private -->

<!-- private -->
### Three states, and the distinction that is not one

- "They said nothing", "their words are missing" and "we stopped reading early" stay three answers; collapsing them is how a transcript lies. Silence is a complete record, and our own failures are named as ours.
- A turn's time is shown only as precisely as measured ("m:ss", "by m:ss", or none).
<!-- /private -->

### Ringing when the app is closed

- A closed phone rings only when an open app would, for thirty seconds at most.
- On iOS the system call screen is the ring.
- The microphone is asked for at first use<!-- private -->, as Apple advises<!-- /private -->. A call answered outside the app before any ask ends; its notice opens the app to ask.
- Android asks for notifications when the app starts and again after a missed ring, and for full-screen calls only after a ring could not fill the screen.
- No permission ask interrupts a call.
- On the web only open tabs ring.

## Open questions

- Should a device with no microphone get a listen-only call?
- History records a busy decline as "Call declined", not "busy". Intended?
- Does the missed-call push, or watching the caller, stop a closed phone ringing?
- Recording-based turns still drop punctuation, yet [#9303](https://github.com/pangeachat/client/issues/9303) is closed. Accepted?
- Live-fallback chunks run 45 to 90 seconds. Short enough?
