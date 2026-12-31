---
applyTo: "lib/routes/chat/choreographer/**"
description: "Writing assistance in the composer: its button, the span card and its choices, Listen First, what a sent message records, and how matches score in analytics."
public: true
---

# Writing Assistance

Writing assistance helps learners write and send messages in their target language. When a message is ready to send, the app can check it and underline words or phrases worth changing; each opens a small card with a hint and a few choices. It suggests improvements to grammar, word choice and spelling, and translates text written in another language.

## When it runs

A button beside Send<!-- private --> (`StartIGCButton`)<!-- /private --> triggers writing assistance. It also runs on send or after a long typing pause if [**Autocheck on send**](profile.instructions.md#what-the-profile-stores)<!-- private --> (`autoIGC`)<!-- /private --> is enabled. In the support chat, Send does not run a check.

Editing the text clears the result. Small surface fixes (punctuation, accents and capitals) are applied when results arrive.

Writing assistance needs Pro or a trial. Without it, messages send unchecked, and the button shows an upgrade card that leads to the subscription page. Pressing Send can show the card first; pressing it again sends the message. In some app store regions the card is not shown. It is off in activities played on Medium.

## What it looks like

### The input field

A match is a span of text that writing assistance suggests changing.<!-- private --> Matches can be `open` (not yet viewed), `viewed`, `accepted` (a right choice picked), `automatic` (a surface fix applied on arrival) or `undo` (reverted).<!-- /private -->

One match is selected at a time: it is highlighted in the input field and the others underlined. Clicking an automatic correction shows an undo. Clicking any other match, corrected or not, selects it and shows the [span card](#the-span-card).

When results arrive, the first non-automatic match is selected, unless the check ran after a typing pause. When a match is corrected, the next uncorrected one is selected.

### The writing assistance button

A ring inside the button spins while results load. Then the ring shows one segment per match: red for a correction, or the theme color if every choice is fine. Segments turn green once their matches are corrected. A clean check shows a solid green ring. On an error, the ring disappears and the button shows a red error icon.

With an empty message box and a [goal hint](activity-session.instructions.md#the-goal-header) waiting, the button is a lightbulb that opens or closes it.<!-- private --> Suggested lines for a learner are no longer sent, so the lightbulb belongs to the hint, and the hint would win if they returned.<!-- /private -->

### The span card

The span card appears above the input field and shows the selected match: its category as the title (for example "Verb Conjugation"), a hint, and the choices.

Selecting a correct choice replaces the text in the input field. An incorrect choice stays out of the message; selecting one turns it red, and a line under the choices says it is wrong.

A learner who expects a corrector or a translator does not know that some choices are wrong on purpose. So under the choices, a short tip tells the learner to pick a choice: some choices are right and some are wrong, and where the answer is subjective more than one can be right. The tip shows on every card with choices until the learner closes it, then stays closed. Other tips wait for a card opened after it is closed.

For an accepted match, the span card shows `original → replacement` with an undo, which restores the original text and the choices.

The span card's header holds the title, the Listen First toggle and a `⋮` menu: **Autocheck on send**, **Report content issue** and **Learning settings**. An accepted match has no choices to hear and no toggle. Reporting a content issue sends the learner's comment on a suggestion, and the check runs again<!-- private --> ([choreographer wa.instructions.md](https://github.com/pangeachat/2-step-choreographer/blob/main/.github/instructions/wa.instructions.md))<!-- /private -->.

### Hearing a choice

Learners who know a language by ear but not its script cannot tell choices apart on sight, and tapping one to hear it would pick it. With [**Listen First**](profile.instructions.md#what-the-profile-stores) on, one tap plays a choice and a quick second tap on the same choice selects it.

The header toggle or a row in Audio settings changes it. When the card is too narrow for the toggle, it is in the `⋮` menu. Listen First can't be turned on while choice audio is off: tapping the toggle explains why, and the Audio settings row is disabled with the reason shown.

<!-- private -->

## How it's stored

On send, the app saves a `ChoreoRecordModel` with the message: the original text, what became of each match, and any text the learner pasted. Analytics and the activity summary score the message from this record, so anything that affects scoring has to be saved in it ([#9095](https://github.com/pangeachat/client/issues/9095)).

### What a match records in analytics

Each match a learner engages with becomes a construct use on its words: a **translation** match, a span written outside the target language, records a translation use; every other category records a grammar correction ([analytics-system.instructions.md](analytics-system.instructions.md)). So word choice and style matches score as grammar corrections, a known gap ([pangeachat/.github#479](https://github.com/pangeachat/.github/issues/479)).

<!-- /private -->

## Future Work

- Identifying spans by their text instead of their position, which needs a migration of saved records.
