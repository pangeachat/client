---
applyTo: "lib/routes/chat/toolbar/practice_exercises/**,lib/routes/chat/toolbar/message_practice/**,lib/routes/analytics/construct_analytics/practice/**"
description: "How practice exercises drill the words and grammar of a learner's own conversations: the entry points, the start page, a session's life and clock, and offline practice."
public: true
---

# Practice Exercises

Practice exercises are short solo drills on the vocabulary and grammar a learner met in real conversations, multiple-choice or [read aloud](speaking-practice.instructions.md). Every item traces back to a message the learner sent or received, except a Can-Do's or an activity's target words they have not used yet. Every answer is recorded as a construct use, so all practice feeds the same XP and analytics. Its goals: spaced repetition with no schedule to set, several channels per word (meaning, listening, speaking, emoji, grammar), and completion over perfection, so a wrong answer costs a little XP and the session carries on.

## Entry points

- **Vocab** and **grammar practice**: a session of up to 10 exercises from the analytics page. Vocab mixes meaning, listening and speaking; grammar mixes the learner's own corrections with naming grammar values.
- **Objective practice**: a vocab session from a Can-Do's Practice button.
- **Session practice**: a vocab session from a finished activity session's end card.
- **Message practice**: from a target-language message's toolbar ([practice-targets](practice-targets.instructions.md#message-practice)).

All but message practice are standalone practice. Every kind needs a subscription or the free trial. Which words every entry point drills, and in what order, is in [practice-targets](practice-targets.instructions.md).

### Objective practice

A Can-Do's Practice button drills that Can-Do's target vocabulary, from the first joined course that carries it. Words the learner has used are picked first; the course plan's other words, set phrases aside, fill the rest with meaning exercises, so they can be practised before they come up in conversation. With no joined course behind it, the usual session runs. Its XP counts as [any practice outside a session](../../../.github/.github/instructions/can-do-progress.instructions.md#what-fills-a-can-do) does.

### Session practice

Once a roleplay or discussion session has saved, the learner's end card has a button to practise its words.

- **Words:** first the ones the learner used or looked up in that session, then the activity's target vocab they did not use, as meaning exercises. With fewer than 10 the practice is shorter; words from elsewhere do not fill it.
- **XP:** all of it, bonuses included, counts toward that session and its Can-Do only, as message practice does, even when other Can-Dos list the word. Practising again counts up to the [cap on each word](analytics-system.instructions.md#growth-and-levels), but a word answered correctly in the last 24 hours waits, unless the learner has been missing it lately. When every word is waiting, the app says to try again tomorrow.
- **Language:** a session in another language first offers [the switch](language-switching.instructions.md#where-a-switch-is-offered).

The start page names the activity.

## Start page

Every fresh standalone session opens on a start page, so a learner arriving from a reminder email or a Practice button lands somewhere calm. It previews what the session covers and lets the learner turn exercise types off, all but one; the device keeps the choice until logout. Turning a type off changes which exercise each word gets; a word leaves only when no type still on suits it, and nothing takes its place.

<!-- private -->Before Start the session is [not live](routing.instructions.md#practice-is-a-persistent-background-session). <!-- /private -->Resuming a live session, or going another round, skips the page.

## A session's life

A session [outlives its panel](routing.instructions.md#practice-is-a-persistent-background-session): reopening practice resumes it, and a refresh starts fresh. One runs at a time; replacing a live one asks first. It ends when the learner finishes, ends it early (answers keep their XP, the finishing bonuses are lost), starts another, changes language, leaves it untouched for 30 minutes, or logs out.

**The clock** starts when the first exercise appears, because the speed bonus pays for finishing in 60 seconds or less and a network wait would spend it.

**Loading.** <!-- private -->Choosing vocab words reads only analytics saved on the device, and exercises are made behind the start page, so <!-- /private -->Start is usually instant. A listening or speaking exercise whose example message cannot be found becomes a meaning exercise for the same word; any other exercise that fails is replaced by a spare.

## Offline practice

A session started while the app cannot reach Pangea stays offline and uses only what the device has. The [connection banners](connection-status.instructions.md) offer vocab practice to a learner with a full session's worth of saved meanings.

- **Vocab** is meaning exercises only, since the others need the network. Words practised in the last 24 hours can return, since the saved words are all there is.
- **Grammar** uses only messages saved on the device<!-- private -->, because asking the server can hang<!-- /private -->. Naming grammar values needs this language's [grammar labels](grammar-analytics.instructions.md#morph-feature-inventory) saved. Corrections have no hint, since the hint is a translation.

Answers earn XP as usual and [upload later](analytics-system.instructions.md#local-first-sync-later); the page says so.

## Future work

New exercise types ([client#3176](https://github.com/pangeachat/client/discussions/3176)) and server-side practice history for spaced repetition across devices.
