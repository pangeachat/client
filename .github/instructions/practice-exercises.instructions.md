---
applyTo: "lib/routes/chat/toolbar/practice_exercises/**,lib/routes/chat/toolbar/message_practice/**,lib/routes/analytics/construct_analytics/practice/**"
description: "How practice exercises drill the words and grammar of a learner's own conversations: the entry points, the start page, a session's life and clock, and offline practice."
---

# Practice Exercises

Practice exercises are short solo drills on the vocabulary and grammar a learner met in real conversations, multiple-choice or [read aloud](speaking-practice.instructions.md). Every item traces back to a message the learner sent or received, except a Can-Do's words they have not used yet. Every answer is recorded as a construct use, so all practice feeds the same XP and analytics. Its goals: spaced repetition with no schedule to set, several channels per word (meaning, listening, speaking, emoji, grammar), and completion over perfection, so a wrong answer costs a little XP and the session carries on.

## Entry points

- **Vocab** and **grammar practice**: a session from the analytics page. Vocab mixes meaning, emoji choice, listening and speaking; grammar mixes the learner's own corrections with naming grammar values.
- **Objective practice**: a vocab session from a Can-Do's Practice button.
- **Session practice**: a vocab session from a finished activity session's end card.
- **Message practice**: from a target-language message's toolbar ([practice-targets](practice-targets.instructions.md#message-practice)).

All but message practice are standalone practice, which needs a subscription. Which words every entry point drills, and in what order, is in [practice-targets](practice-targets.instructions.md).

### Objective practice

A Can-Do's Practice button drills that Can-Do's target vocabulary, from the first joined course that carries it. Words the learner has used come first; the course plan's other words, set phrases aside, fill the rest with meaning exercises, so they can be practised before they come up in conversation. With no joined course behind it, the usual session runs. Its XP counts as [any practice outside a session](../../../.github/.github/instructions/can-do-progress.instructions.md#what-fills-a-can-do) does.

### Session practice

Once a roleplay or discussion session has saved, the learner's end card has a button to practise its words.

- **Words:** first the ones the learner used or looked up in that session, then the activity's target vocab they did not use, as meaning exercises. Words from elsewhere do not fill it.
- **XP:** all of it, bonuses included, counts toward that session and its Can-Do only, as message practice does, even when other Can-Dos list the word. Practising again has no limit beyond the [cap on each word](analytics-system.instructions.md#growth-and-levels).
- **Language:** a session in another language first offers [the switch](language-switching.instructions.md#where-a-switch-is-offered).

The start page names the activity.

## Emoji choice

The learner picks an emoji for a word from the ones its word card suggests. No pick is wrong. It is saved as their emoji for the word, and is offered only for words that don't have one yet.

## Hints

In standalone practice a hint costs 1 XP, no more than a wrong guess, so asking for help is never the worse choice. Every hint button is a lightbulb.

- **Meaning:** the practised word's card deals its emojis face down, in random order. Each flip is a hint, and finding the emoji that matches a choice is part of the game.
- **Listening:** shows the transcriptions.
- **Grammar:** shows the translation, or what the grammar value means.
- **Speaking and emoji choice** have none, since a miss costs nothing.

A hint is not a mistake: it is recorded on its word or grammar feature as its own kind of use, does not lower accuracy, and shows no loss when taken. The end screen shows the XP earned out of what the session could have paid, and what wrong answers and hints took off.

## Start page

Every fresh standalone session opens on a start page, so a learner arriving from a reminder email or a Practice button lands somewhere calm. It previews what the session covers.

The device keeps the learner's session length and exercise types until logout. The session fills with words that suit the types still on, and is shorter only when there aren't enough.

Before Start the session is [not live](routing.instructions.md#practice-is-a-persistent-background-session). Resuming a live session, or going another round, skips the page.

## A session's life

A session [outlives its panel](routing.instructions.md#practice-is-a-persistent-background-session): reopening practice resumes it, and a refresh starts fresh. One runs at a time; replacing a live one asks first. It ends when the learner finishes, ends it early (answers keep their XP, the finishing bonuses are lost), starts another, changes language, leaves it untouched for 30 minutes, or logs out.

**The clock** starts when the first exercise appears, because the speed bonus allows 6 seconds per exercise and a network wait would spend it.

**Loading.** Choosing vocab words reads only analytics saved on the device, and exercises are made behind the start page, so Start is usually instant. A listening or speaking exercise whose example message cannot be found becomes a meaning exercise for the same word; any other exercise that fails is replaced by a spare.

## Offline practice

A session started while the app cannot reach Pangea stays offline and uses only what the device has. The [connection banners](connection-status.instructions.md) offer vocab practice to a learner with at least 10 saved meanings.

- **Vocab** is meaning exercises only, since the others need the network. Words practised in the last 24 hours can return, since the saved words are all there is.
- **Grammar** uses only messages saved on the device, because asking the server can hang. Naming grammar values needs this language's [grammar labels](grammar-analytics.instructions.md#morph-feature-inventory) saved. Corrections have no hint, since the hint is a translation.

Answers earn XP as usual and [upload later](analytics-system.instructions.md#local-first-sync-later); the page says so.

## Future work

New exercise types ([client#3176](https://github.com/pangeachat/client/discussions/3176)), emojis in distractors ([choreo#1546](https://github.com/pangeachat/2-step-choreographer/issues/1546)), and server-side practice history for spaced repetition across devices.
