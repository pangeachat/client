---
applyTo: "lib/routes/chat/toolbar/practice_exercises/practice_selection*,lib/routes/analytics/construct_analytics/practice/*target_generator.dart,lib/routes/analytics/construct_analytics/practice/construct_practice_extension.dart,lib/routes/chat/toolbar/message_practice/**"
description: "Which words and grammar practice drills and in what order: the one score and three tiers every entry point shares, and which messages practice shows as examples, and how message practice picks and keeps a message's targets."
public: true
---

# Practice Targets

A practice target is the word or grammar point an exercise drills. Every [practice exercise](practice-exercises.instructions.md) entry point picks its targets from the learner's own analytics with the ranking below, except target words the learner has not used, in [objective practice](practice-exercises.instructions.md#objective-practice) and [session practice](practice-exercises.instructions.md#session-practice); message practice then applies its own rules.

## Which words come first

All practice ranks words by one score<!-- private -->: days since the word was last practised in that exercise type (20 if never), times 10 for a content word or 7 for a function word<!-- /private -->. Words then fall into three tiers by how the learner last used them in chat, so words they needed help with get far more practice than words they already produce:

- **Suppressed**: last typed in a chat with no help offered, whether or not writing assistance ran, and not missed in practice since. Scored zero, so it comes last.
- **Active**: last offered a translation, a grammar correction or a suggestion, taken or not, or missed in practice since. Score doubled.
- **Maintenance**: everything else, by age.

In standalone practice, the pick is random but favours the top of the ranking, so the weakest come up most and sessions still vary, any suppressed ones last, and a word answered correctly in that exercise type in the last 24 hours waits, unless the learner has been missing it lately or the session is [offline](practice-exercises.instructions.md#offline-practice) vocab practice; read-aloud has no such wait, nor does emoji choice, because each word gets it once. Grammar practice shares the session evenly between the learner's own grammar corrections (not translations) and their weakest grammar values, corrections first on a tie; a correction whose sentence was practised in the last 24 hours is left out, offline too.

A vocab session shares its words, one exercise each, as evenly as it can among the exercise types the learner has on, which keeps [speaking](speaking-practice.instructions.md) in most sessions without letting an item that needs a microphone and the network dominate it. Listening and read-aloud both need a word with an example message, so they take turns at the few such words.

<!-- private -->

**Intended — not yet implemented:** a few correct practice answers in a row move an active word to maintenance.

<!-- /private -->

<!-- private -->

## Which messages practice shows

**Intended — not yet implemented** ([.github#1080](https://github.com/pangeachat/.github/issues/1080)). Practice shows a learner real messages as examples, so a message with a mistake in it would be taught as correct. To prevent that, a basic check runs on every sent message alongside tokenization and saves how likely the message is to contain an error. Practice leaves out a message the check doubts, whether the learner or a classmate wrote it, and uses another example or another exercise type for the word.

The bar for doubt is one setting, the same in every language, and it is set low: leaving out a correct message costs one example, while showing a mistake teaches it. A message the check could not read is left out too. The learner sees nothing of the check, and XP is unchanged.

A message sent before the check existed has no result and stays in practice. Later steps, each waiting on a need for it: checking such a message when practice picks it, turning a doubted message into a correction exercise, and [flagging a message to its writer](analytics-system.instructions.md#what-earns-xp).

<!-- /private -->

## Message practice

A message's targets are its practicable words, one per lemma, up to five for each mode (listening, meaning, emoji, shown as Image, and grammar): for grammar the five best scored, for the others five drawn at random from the eight best. They are kept for two days, so reopening the message shows the same ones; a mode's icon turns gold when all its words are done. In meaning and emoji practice, answering plays the word, under the Choices audio setting. Within one open toolbar, returning to a word shows the same exercise; exercises are kept no longer, so a learner does not get the same drill in separate sittings and a correction to a word shows at once. <!-- private -->Exercises are assembled on the device; the content they use, such as a word's meanings, is fetched once and cached, so making an exercise is not a paid call of its own. <!-- /private -->Correct emoji and meaning choices become the learner's own note on that word, shown on word cards and in analytics.
