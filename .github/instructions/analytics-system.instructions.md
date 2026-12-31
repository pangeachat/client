---
applyTo: "lib/features/analytics/**,lib/features/analytics_data/**,lib/routes/analytics/**,lib/routes/chat/chat_details/space_analytics/**"
description: "What the app records about a learner's words and grammar, what earns XP, how XP becomes growth and levels, and where the record is kept."
public: true
---

# Analytics System

The analytics system records the words and grammar a learner has met, used and practised. It exists to reward effort in the target language, show growth, tell teachers how students are doing, and choose what to practise next.

## Constructs and uses

A **construct**<!-- private --> (`ConstructIdentifier`)<!-- /private --> is a vocabulary word or a grammar feature, such as past tense. They are the Vocab and Grammar tabs ([grammar analytics](grammar-analytics.instructions.md)).

Each time a learner writes, says, hears, looks up or practises a word, the app records a **construct use**<!-- private --> (`OneConstructUse`)<!-- /private -->. Its use type<!-- private --> (`ConstructUseTypeEnum`)<!-- /private --> sets its XP and the skill it counts under.

A use from a message, or from practice on that message, records the message and its room, which credits it to that room's session. Practice from the analytics page names no room and counts by word ([What fills a Can-Do](../../../.github/.github/instructions/can-do-progress.instructions.md#what-fills-a-can-do)).

## What earns XP

The more of the work the learner did, the more a use pays<!-- private --> (`pointValue`)<!-- /private -->.

- A word the learner wrote or spoke themselves earns on the word and each grammar feature it shows. A message sent with no writing assistance running is assumed correct and earns the same. Pasted words, and a message typed in a language other than the target language, earn nothing.
- A word writing assistance supplied or corrected, automatic fixes included, earns on the word only, at a reduced rate: the tool supplied the grammar. A flagged word left as written earns nothing.
- Most correct practice answers pay more than any other use. A wrong multiple-choice answer usually costs a little, to discourage guessing.
- Giving a word an emoji from its card earns once per word; in message practice, each correct emoji match earns. Looking up a new word earns a little, no more than accepting a translation.
- Each activity goal earns too<!-- private -->, in part as it fills and the rest once met<!-- /private -->, more on a harder level ([what a goal pays](../../../.github/.github/instructions/can-do-progress.instructions.md#what-a-goal-pays)). It belongs to no word, so the cap on a word's XP does not apply.

<!-- private -->

**Intended — not yet implemented** ([.github#1080](https://github.com/pangeachat/.github/issues/1080)). The [check that keeps doubtful messages out of practice](practice-targets.instructions.md#which-messages-practice-shows) could also flag a message to its writer, only when very sure, because wrongly flagging a correct message is worse than missing an error. A flagged message earns no XP until the learner taps the flag and chooses:

- **It's correct:** it earns in full, and the choice is recorded for review.
- **Fix it myself:** the learner edits it and it is checked again. If it passes, it earns in full.
- **What's wrong?:** writing assistance runs on it, and its usual XP rules apply.

A message the check could not read is not flagged.

<!-- /private -->

## Growth and levels

A word starts as a seed, turns green at 50 XP and flowers at 100. XP past 100 does not count, so repeating familiar words does not raise the level. A grammar feature shows as locked until its first use, and is celebrated when it turns green.

Total XP, goals included, sets the level. Wrong answers do not lower the level shown, because losing a level discourages trying.

<!-- private -->

**Intended — not yet implemented.** The cap varies with how hard the construct is, and is set so that a learner who reaches it can reasonably be said to understand that word or feature.

<!-- /private -->

## Listening exposure

Hearing a word read aloud or played back is recorded as a use of its own<!-- private --> (`hrd`), because researchers study how often a learner hears each word<!-- /private -->. It earns 0 XP: paying for audio the learner did not ask for would inflate XP.

It records no message or room, because which classmates a learner listens to is a fact about other people.<!-- private --> Changing this is a privacy decision.<!-- /private -->

## Blocking constructs

A learner can hide vocabulary words they find too easy or irrelevant (Delete in the app). A hidden word leaves the lists and the XP total<!-- private -->, and practice,<!-- /private --> for a page of its own, Deleted words; its uses are still recorded. Restoring it returns its XP with no celebration. Grammar features cannot be hidden.

## Where the record is kept

### Local-first, sync-later

The device holds the record and does the counting, so XP shows at once. Uses upload to the learner's analytics room, where their other devices read them, and so do the admins of each course they share their analytics with ([course analytics access](../../../.github/.github/instructions/course-analytics-access.instructions.md)). A new device reads the learner's whole history from that room before it shows their progress. While the learner stays signed in, a use stays on the device until the server accepts it, and uploads pause while the [connection banner](connection-status.instructions.md#what-the-user-sees) says the connection is lost. Logging out tries to upload what is left; if that fails, as it does with no connection, those uses are lost. The level a learner sees is the device's own; their public profile's can lag behind.

### Per-language isolation

Each target language has its own analytics room and its own record on the device. A use is filed under the language of the text that was written, read or spoken. A use whose language is unknown is left unrecorded: a wrong label cannot be spotted later, while a gap can.
