---
applyTo: "lib/routes/chat/events/**,lib/pangea/extensions/**"
description: "The information the app keeps about a chat message — representations, tokens, the choreo record and audio — where each is stored, and how tokens are corrected or arrive late."
---

# Events & Tokens — Matrix Event Data Model

The app uses a variety of information about messages: detected languages, tokens, records of the writing assistance used to compose them, audio and transcriptions. This doc covers where that information is stored and how it is used.

## Where message information is stored

Each part is either embedded in the message's own content, so it arrives with the message, or posted later as a separate event related to the message.

- **Representations** (`pangea.representation`): a version of the message's text with its language. The message embeds a representation of the text that was sent. When writing assistance or translation changed what the writer typed, the message also embeds a representation of the text as typed. Later versions, such as translations or corrections, are separate events.
- **Tokens** (`pangea.tokens`): the message's words, each with its lemma, part of speech and grammar features. The sent text's tokens are embedded in the message, unless tokenizing failed at send.
- **Choreo record** (`pangea.record`): the writing assistance and translation steps the writer went through, embedded in the message if there were any.
- **Speech**: a voice message's transcript is usually embedded; text-to-speech audio (`pangea.text_to_speech`) and a transcript's translation (`pangea.stt_translation`) are separate events.

Two flags on a representation say whose words it holds. "Original sent" marks the text that was actually sent; "original written" marks what the writer first typed. Both set means the writer sent what they typed. Sent but not written means the text went through writing assistance or translation first. Written but not sent is the writer's own L1 text that was then translated.

Embedding matters because the message is then complete the moment it arrives: no reader waits for, or misses, a separate event.

## Tokens

A token is one word or unit of the message, with its position in the text, its lemma (dictionary form), its part of speech and its grammar features. Parts of speech and features follow [Universal Dependencies](https://universaldependencies.org/u/pos/). A lemma also says whether the word counts toward the learner's vocabulary.

Tokens come from the choreographer's tokenizer ([llm-tokens](../../../2-step-choreographer/.github/instructions/llm-tokens.instructions.md)), with per-span language detections alongside. The sender's client usually requests them at send, but they can also arrive later: from a sender that posts them after the message (below), from the toolbar for a message that has none, or from a correction.

### Tokens that arrive after the message

A sender may also send the message with an empty token list and post its tokens a moment later, so the message does not wait for them. The empty list must still name the message's language. The tokens then come embedded in a sent-text representation (`snt`) of the message, from the same sender, with the same base language and text, and the client reads them as the message's own. Tokens in a separate event under it are not read, because the chat redraws a message when a representation arrives, not when tokens arrive under one. If the message has been edited, the sender posts the tokens for its newest version, attached to that edit, and the client reads them from there.

## Rooms where the learner may not post

In a room where the learner's power level does not allow it, such as a course's Announcements chat, the client posts no representations, tokens, audio or translations, because the server would refuse them. What the toolbar needs is kept in memory for that learner instead (see Token-centric in [toolbar-reading-assistance](toolbar-reading-assistance.instructions.md#key-contracts)).

## Correcting tokens after the fact

When token-info feedback re-tokenizes a message or re-detects its language, the client posts one correction: a representation marked as a correction (`crctn`), with the corrected tokens embedded in it (`tkns`). Embedded tokens make a correction, or a sender's late tokens, one event, with no separate tokens event to race or go missing.

Invariant: a correction is never an edit (`m.replace`) of the message. Anyone in the room may post one, not only the sender.

Which version a reader uses:

- The message's corrected version is the newest correction that has usable tokens, else the sent text. A correction without usable tokens is ignored, so a partial correction cannot override a token-rich original. The display shows the representation in the reader's display language, preferring a correction in that language.
- Invariant: provenance, the choreo record and analytics read the original sent text. A correction refines what the message is, its language and interactive tokens; it never rewrites what the sender produced, such as construct uses, activity summaries, chat export or choreo history.

See [token-info-feedback-v2](token-info-feedback-v2.instructions.md) for the feedback flow.
