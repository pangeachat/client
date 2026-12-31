---
applyTo: "lib/routes/analytics/construct_analytics/practice/read_aloud_*"
description: "Speaking practice, the read-aloud exercise in vocab sessions: why it is mixed in, what an item shows, recording and retries, what earns XP, and how a read is transcribed."
public: true
---

# Speaking Practice

Speaking practice is the read-aloud exercise: the learner reads aloud a sentence they met in a real chat, and the app shows which words it heard<!-- private --> ([client#8967](https://github.com/pangeachat/client/issues/8967))<!-- /private -->. <!-- private -->Playtesters asked to practise speaking on real sentences rather than by inventing a reply to the bot. <!-- /private -->It is mixed into vocab sessions rather than given its own button, so speaking lives inside the practice habit the learner already has. The start page's Speaking tile lets a learner leave it out ([practice-exercises](practice-exercises.instructions.md#start-page)).

## An item

An item is the sentence holding the word in its example message. A sentence over eight words is cut to eight around the word, since a long sentence is a chore to read and the word is the point. The word it was chosen for is not singled out: the learner practises the whole sentence<!-- private --> (Will, 2026-12-12)<!-- /private -->. The flow<!-- private --> is the design team's<!-- /private -->: listen, record, compare<!-- private --> ([Figma](https://www.figma.com/design/JLTmfC5gKrFkBCylEUTaLf/In-chat-functionality?node-id=4309-13832))<!-- /private -->.

- **Hear it first** is an audio learning setting, off by default. On, the reference plays first; off, the item opens on the mic, with the play button still there. Off so the learner tries the sentence before hearing it<!-- private -->, as a playtester asked (2026-10-20)<!-- /private -->; on serves the listen-then-repeat loop<!-- private --> teachers asked for ([#2961](https://github.com/pangeachat/client/issues/2961))<!-- /private -->. Hearing the reference counts as [listening exposure](analytics-system.instructions.md#listening-exposure).
- **Recording** starts only on a tap. The mic says when it is ready, so a learner who starts reading early is not cut off. As the learner reads, each heard word is outlined, so colour is not the only signal; in languages the app cannot transcribe live, the words fill in after the take. Recording ends on a second tap or, where words are heard live, when every word is heard or at the voice-message time limit<!-- private --> (**Intended — not yet implemented** for languages without streaming)<!-- /private -->. **Start over** discards the take in progress without spending a try. Starting to record stops the reference.<!-- private --> The reference and the mic do not run at once.<!-- /private -->
- **Compare.** After a take, the item shows the reference over the latest take and what was heard; the comparison that helps is with the reference, not earlier tries<!-- private --> (Will, 2026-12-12)<!-- /private -->. A retry keeps the last take's misses marked until the new take settles them, so the learner knows what to fix<!-- private --> (playtest, 2026-10-21)<!-- /private -->.<!-- private --> Recordings go only to transcription.<!-- /private -->

## What counts

The item is correct when the target word is heard; the target alone decides. Every other vocabulary word heard in the take that settles the item earns what a voice message pays for the word itself, because a read-aloud is a voice message of a known sentence, but nothing for its grammar. A word not heard earns nothing and is not recorded as a miss, so a slip elsewhere cannot cost the accuracy bonus<!-- private --> (playtest, 2026-10-22)<!-- /private -->. Capital letters do not matter when a word is matched, nor do common vowel accents such as é or ü; other marks, such as those on Vietnamese ế, do.

**Not heard means try again.** A miss is as likely the recognizer's as the learner's, so an item allows three takes: enough to fix a slip, few enough that a word the recognizer never hears does not trap the learner. It is recorded once: correct on the first take that hears the target, incorrect when the takes run out. **Skip** is there throughout, for a learner who cannot speak where they are. The app says what it heard and does not grade pronunciation; the filled sentence is the feedback.

**Scoring.** A read <!-- private -->records `corRA` or `incRA`, and <!-- /private -->is counted as speaking alongside voice messages and calls ([constructs and uses](analytics-system.instructions.md#constructs-and-uses)). A correct read earns what a correct listening answer earns. A miss is worth 0: negative XP on multiple choice discourages guessing, and a read cannot be guessed. Time on a read-aloud item does not count against the speed bonus, because rushing a read defeats the point. A read is not a voice message, so it does not add to the teacher dashboard's speaking minutes.

## Transcription and the microphone

<!-- private -->

Where the target language is routed for streaming, an item uses the live route voice messages use ([streaming-stt](../../../2-step-choreographer/.github/instructions/streaming-stt.instructions.md)) and judges by the settled final, the one place a streamed final records a use. Elsewhere the batch route runs after the take ends, filling the words in together; only a tap ends it until its time limit is built. A take goes through one route, to keep the cost down; batch takes over only if the live route cannot start or fails mid-take. Both routes send the sentence as the [expected-text hint](../../../2-step-choreographer/.github/instructions/speech-to-text.instructions.md#expected-text-hint), so a fair attempt matches; a real slip may match too. Read-aloud minutes count toward the streaming cap, metered apart from voice messages.

<!-- /private -->

A take that cannot be transcribed shows a connection message, keeps the mic and is not a miss.

The first item asks for the microphone as a voice message does. A refusal, no microphone, or an example message that cannot be fetched turns read-aloud items into meaning exercises for the same words; a refusal holds for the session<!-- private -->, and the next session asks again<!-- /private -->.
