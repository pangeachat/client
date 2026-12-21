---
applyTo: "lib/routes/chat/choreographer/**"
description: "Writing assistance in the composer: the ring, the span card and its choices, Listen First, what a sent message records, and how matches score in analytics."
---

# Writing Assistance

Writing assistance checks what a learner types and offers suggestions before they send, to help them write in their target language. Playtesters read corrections as errors or punishment, so it is designed as a helper: it uses no accept or reject language, and the learner can send whenever they like.

## The ring

The ring beside the send button spins while a check runs, then shows one segment per match, dimming each once viewed. A clean check shows a solid green ring; editing the text starts a fresh check. Matched words are highlighted in the input field. Small surface fixes, such as punctuation, accents and capitals, are applied on arrival, with a brief popup so no change is silent.

A **suggestion** is the activity orchestrator's proposed next message, offered in an empty composer while the ring shows a lightbulb. The first typed character withdraws it and closes its card, so its choices, distractors included, never sit over a message the learner is writing. An accepted suggestion's text is the message, so its card confirms briefly and closes itself.

## The span card

One slot above the input field holds the span card or the suggestion card, so the learner sees one card that changes what it holds; tapping another match updates it in place. The span card shows the match's category as its title (for example "Verb Conjugation"), a hint, and the choices.

### Interaction Model

1. **The learner taps highlighted text.** The card shows that match, which now counts as viewed and dims.
2. **The learner taps a choice.** A right choice (the best replacement or an alternative) replaces the text, the match is marked accepted, and the card moves to the next match or closes. A wrong choice turns red and a line under the choices says it is wrong, with the server's reason if it gave one. Tapping it again changes nothing; another wrong choice swaps in its own line.
3. **The learner taps an accepted or applied match.** The card shows `original → replacement` with an undo, which restores the original text and the choices. Spans never overlap, so each match undoes on its own.

### Hearing a choice

Learners who know a language by ear before its script cannot tell choices apart on sight, and tapping one to hear it would pick it. With **Listen First** on, one tap plays a choice and a second tap on the same choice, inside the double-tap window, selects it. A tap elsewhere or too late only plays, so a mistake costs a replay, never a wrong word.

- It is off until turned on, and remembered per learner, because hearing before reading belongs to the learner rather than to one correction.
- One setting, `ToolSetting.listenFirst`, has two controls: the header toggle and a row in learning settings' Audio section. With choice audio off, the toggle explains why instead of starting a silent mode, and the row is disabled with the reason shown.
- A dismissable instruction under the choices teaches the two taps. Practice and activities share the choices row without this mode.

### Header actions and width

The header holds the title, the Listen First toggle, which learners use while reading, and a `⋮` menu: **Autocheck on send** (the `autoIGC` setting, which also runs the check when typing pauses), **Report content issue** and **Learning settings**. When the title's measured width at the learner's text size leaves no room, the toggle folds into the menu, because the title is what they came to read. An accepted match has no choices to hear and no toggle.

## Match statuses

`open` (not yet viewed), `viewed`, `accepted` (a right choice picked), `automatic` (a surface fix applied on arrival) and `undo` (reverted). No status blocks sending.

## Sending

On send, the choreographer saves a `ChoreoRecordModel` with the message: the original text and what became of each match. **That record is the message's provenance.** Analytics and the activity summary score a message from it, so text an assistance flow puts in the composer, such as pasted text or an accepted suggestion, goes into it; kept only in memory, it scores correctly on the sending device and nowhere else ([#9095](https://github.com/pangeachat/client/issues/9095)).

**A message the server's moderation refuses goes back to the composer**, unless the learner has started another, with a dialog explaining the rule in their app language ([moderation.instructions.md](../../../synapse-pangea-chat/.github/instructions/moderation.instructions.md)).

**Report content issue** sends a comment and a thumbs up or down, and the check runs again ([choreographer wa.instructions.md](https://github.com/pangeachat/2-step-choreographer/blob/main/.github/instructions/wa.instructions.md)).

## What a match records in analytics

Each match a learner engages with becomes a construct use on its words: a **translation** match, a span written outside the target language, records a translation use; every other category records a grammar correction ([analytics-system.instructions.md](analytics-system.instructions.md)). So word choice and style matches score as grammar corrections, a known gap ([pangeachat/.github#479](https://github.com/pangeachat/.github/issues/479)). Messages from before translation became a match type mark it the old way and are still read that way, so their scores do not shift.

## Future Work

- Placeholder text teaching learners they can write in their base language ([#5653](https://github.com/pangeachat/client/issues/5653)).
- Identifying spans by their text instead of their position, which needs a migration of saved records.
