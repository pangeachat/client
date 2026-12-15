---
applyTo: "lib/routes/chat/recording_*,lib/routes/chat/pangea_chat_input_row.dart,lib/routes/chat/events/streaming_stt/**"
description: "Recording a voice message in chat: holding or tapping the microphone, what the learner sees while it starts, which transcript the message keeps, and what happens when the microphone is refused or a recording ends early."
---

# Voice Messages

A voice message is speech a learner records and sends in a chat, with its transcript. Recording one should work the way learners expect from other messaging apps ([comparison](https://github.com/pangeachat/client/issues/10108#issuecomment-7746671872)) and keep what they say from the first word. Reading a sentence aloud in practice has [its own rules](speaking-practice.instructions.md#an-item).

## Two ways to record

- **Hold** (**Intended — not yet implemented**). The learner presses and holds the microphone, talks, and lets go to send. Sliding left cancels, and the app shows this while they hold. A finger and a mouse work the same. The button's label tells the learner they can hold or tap.
- **Tap.** A short press records hands-free until the learner ends it. This suits long messages and people who can't hold or slide, and it does the job of the slide-up lock in other apps.

## Starting

**Intended — not yet implemented.**

People start talking as they press, so recording starts on the press, before the app knows whether it is a hold or a tap. The microphone opens first. [Live transcription](../../../2-step-choreographer/.github/instructions/streaming-stt.instructions.md), in the languages that have it, connects while the learner is already talking. The sound saved in the meantime is transcribed too, so a slow connection costs no words.

A microphone takes a moment to open, and anything said before that is lost. The app therefore shows at once that it is getting ready, sooner than [other waits](interaction-latency.instructions.md), and starts the timer when sound is being kept. If a hold ends before then, nothing is sent and the app says so.

## The first time

The phone or browser asks whether the app may use the microphone. Once the learner allows it, recording starts by itself, hands-free, because answering meant letting go of the button. If they refuse, the app explains how to turn the microphone on (**Intended — not yet implemented**).

## The transcript

Where the target language has live transcription, the learner sees their words as they talk, whichever way they record.

- **After a tap**, the learner stops, reads the transcript, fixes anything misheard and sends. The message keeps that checked text and is marked if they changed it. Without live transcription there is no text to check, so they send directly.
- **After a hold**, letting go sends without a check (**Intended — not yet implemented**). The transcript then comes from the full recording, which is more accurate than live text nobody has checked. The message appears once that is done, which takes a few seconds, and until then the app shows that it is sending.

## When a recording ends early

Recording stops after five minutes, and what was said can still be sent (**Intended — not yet implemented** where there is no live transcription).

A phone call or a microphone that stops working ends a recording too. The app says why and keeps what was said, and the learner chooses whether to send it (**Intended — not yet implemented**).

A recording with no sound is not sent, and the app says so.

## Keyboard and screen readers

One press starts a hands-free recording, so nobody needs to hold or slide. **Intended — not yet implemented:** Escape cancels a recording, focus moves to the recording controls and back when it ends, and each change is announced ([accessibility](accessibility.instructions.md)).

## Open questions

- Do Safari and Chrome on phones let recording start while the finger is still down? This is tested before holding is built. In a browser that waits for the finger to lift, only a tap can work.

## Future Work

- Build what is marked intended here: [client#10108](https://github.com/pangeachat/client/issues/10108).
- Show a held message in the chat at once and add its transcript afterwards: the instant-send phase of [live transcription](../../../2-step-choreographer/.github/instructions/streaming-stt.instructions.md#partials-first-sequence).
