---
applyTo: "lib/features/analytics/**,lib/features/analytics_data/**,lib/routes/analytics/**,lib/routes/chat/chat_details/space_analytics/**"
description: "What the app records about a learner's words and grammar, what earns XP, how XP becomes growth and levels, and where the record is kept."
---

# Analytics System

The analytics system records the words and grammar a learner has met, used and practised. It exists to reward effort in the target language, show growth, tell teachers how students are doing, and choose what to practise next.

## Constructs and uses

A **construct** (`ConstructIdentifier`) is a vocabulary word or a grammar feature, such as past tense. They are the Vocabulary and Grammar tabs ([grammar analytics](grammar-analytics.instructions.md)).

Each time a learner writes, says, hears, looks up or practises a word, the app records a **construct use** (`OneConstructUse`). Its use type (`ConstructUseTypeEnum`) sets its XP and the skill it counts under. Before adding a use type, work through the checklist in that enum's comment.

A use from a message, or from practice on that message, records the message and its room, which credits it to that room's session. Practice from the analytics page names no room and counts by word ([What fills a Can-Do](../../../.github/.github/instructions/can-do-progress.instructions.md#what-fills-a-can-do)).

## What earns XP

The more of the work the learner did, the more a use pays (`pointValue`).

- A word the learner wrote or spoke themselves earns on the word and each grammar feature it shows. A message sent with no writing assistance running is assumed correct and earns the same.
- Most correct practice answers pay more than any other use. A wrong multiple-choice answer usually costs a little, to discourage guessing.
- Giving a word an emoji earns once per word, and looking up a new word earns a little.

**Intended — not yet implemented** ([#10060](https://github.com/pangeachat/client/issues/10060)). Heavy use of translation still pays 53% of the unassisted rate; these rules make it 33%, and typical use loses 6%.

- A word writing assistance supplied or corrected, automatic fixes included, earns on the word only, at its reduced rate: the tool supplied the grammar.
- A flagged word left as written records an ignored use at 0 XP.
- A lookup pays 1 XP, no more than accepting a translation, and every wrong choice costs 1.
- Practice started from a finished session credits that session.
- A basic check runs on every message, alongside tokenization, and marks one that might contain an error. A marked message earns no XP and shows a flag in the chat, where the learner can fix it themselves, say there is no error, or ask what is wrong. Until it exists every unchecked message earns in full, so free messages and activities played with writing assistance off keep earning ([.github#1080](https://github.com/pangeachat/.github/issues/1080)).

## Growth and levels

A word starts as a seed, turns green at 50 XP and flowers at 100. XP past 100 does not count, so repeating familiar words does not raise the level. A grammar feature shows as locked until its first use, and is celebrated when it turns green.

Total XP sets the level. Wrong answers do not lower the level shown, because losing a level discourages trying. Hiding words can lower it.

**Intended — not yet implemented.** The cap varies with how hard the construct is, and is set so that a learner who reaches it can reasonably be said to understand that word or feature.

## Listening exposure

Hearing a word read aloud or played back is recorded as a use of its own (`hrd`), because researchers study how often a learner hears each word. It earns 0 XP: paying for audio the learner did not ask for would inflate XP.

It records no message or room, because which classmates a learner listens to is a fact about other people. Changing this is a privacy decision.

## Blocking constructs

A learner can hide vocabulary words they find too easy or irrelevant; the app calls this Delete, though nothing is deleted. A hidden word leaves the lists, the XP total and practice for a page of its own; its uses are still recorded. Restoring it returns its XP with no celebration. Grammar features cannot be hidden.

## Where the record is kept

### Local-first, sync-later

The device holds the record and does the counting, so XP shows at once. Uses upload to the learner's analytics room, where their other devices and their teachers ([course analytics access](../../../.github/.github/instructions/course-analytics-access.instructions.md)) read them. A use stays on the device until the server accepts it, and uploads pause while the [connection banner](connection-status.instructions.md#what-the-user-sees) says the connection is lost. The level a learner sees is the device's own; their public profile's can lag behind.

### Per-language isolation

Each target language has its own analytics room and its own record on the device. A use is filed under the language of the text that was written, read or spoken. A use whose language is unknown is left unrecorded: a wrong label cannot be spotted later, while a gap can.
