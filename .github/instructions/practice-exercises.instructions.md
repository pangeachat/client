---
applyTo: "lib/routes/chat/toolbar/practice_exercises/**,lib/routes/chat/toolbar/message_practice/**,lib/routes/analytics/construct_analytics/practice/**"
description: "How practice exercises drill the words and grammar of a learner's own conversations: the entry points, which words come first, the start page, a session's life and clock, offline practice and message practice."
---

# Practice Exercises

Practice exercises are short solo drills on the vocabulary and grammar a learner met in real conversations: multiple-choice items, and a read-aloud item for [speaking](speaking-practice.instructions.md). Every item traces back to a message the learner sent or received, except a Can-Do's words they have not used yet. Every answer is recorded as a construct use, so all practice feeds the same XP and analytics. The goals: spaced repetition with no schedule to set, several channels per word (meaning, listening, speaking, emoji, grammar), and completion over perfection, so a wrong answer costs a little XP and the session carries on.

## Entry points

- **Vocab** and **grammar practice**: a session of 10 exercises from the analytics page; the connection banner also offers vocab practice. Vocab mixes meaning, listening and read-aloud (speaking); grammar mixes the learner's own corrections with naming grammar values.
- **Objective practice**: a vocab session from a Can-Do's Practice button.
- **Message practice**: the toolbar's practice button on a target-language message ([practice-targets](practice-targets.instructions.md#message-practice)).

The first three are standalone practice, which needs a subscription. Which words every entry point drills, and in what order, is in [practice-targets](practice-targets.instructions.md).

### Objective practice

A Can-Do's Practice button ([client#9438](https://github.com/pangeachat/client/issues/9438)) drills that Can-Do's target vocabulary, from the first joined course that carries it. The learner's own uses of those words come first; other words from the course plan, set phrases aside, fill the remaining places with meaning exercises, so a Can-Do's words can be practised before they come up in conversation. With no joined course behind it, the usual session runs. The Can-Do is in the URL, so the session survives a panel swap and can be linked. Its XP counts toward every Can-Do whose word list holds the word ([quests](quests.instructions.md#what-fills-a-can-do)).

## Start page

Every fresh standalone session opens on a start page, so a learner arriving from a reminder email or a Practice button lands somewhere calm ([#9484](https://github.com/pangeachat/client/issues/9484)). It shows how many words or grammar points the session covers, an emoji per vocab word or a grammar icon per exercise (a correction shows the icon of the grammar area it fixes), and one Start button. The row shares its lines about evenly and keeps one height, so a tile change never moves the page. Vocab has tiles for Meaning, Listening and Speaking, and grammar has Grammar name and Correction review, all on until the learner turns one off; at least one stays on, a type with nothing to practise is disabled, and the choice is kept on the device until logout. A tile changes which exercise each word gets; a word leaves only when no type still on can be made for it, and nothing takes its place. Exercises generate behind the page, so Start is usually instant.

Before Start the session is not live: reopening practice shows the same page, there is no End control, the other practice replaces it without asking, and analytics stays open. Resuming a live session, or **Another round** after finishing, skips the page.

## A session's life

A session outlives its panel ([routing](routing.instructions.md#practice-is-a-persistent-background-session)): reopening practice resumes it, and a refresh starts fresh. One runs at a time; replacing a live one asks first. It ends when the learner finishes (the completion view shows results and awards the session bonuses), chooses End session (answers keep their XP, bonuses are lost), starts another, leaves it untouched for 30 minutes, or logs out.

**The clock** starts when the first exercise appears, because the speed bonus pays for finishing in 60 seconds or less and a network wait would spend it ([#8966](https://github.com/pangeachat/client/issues/8966)). It then runs while the panel is closed, so leaving to look up an answer costs time.

**Loading.** Choosing vocab words reads only analytics saved on the device; example messages and audio are fetched behind the start page, so the first exercise does not wait on them ([#7702](https://github.com/pangeachat/client/issues/7702)). A listening or speaking exercise whose example message cannot be found becomes a meaning exercise for the same word; any other exercise that fails is dropped and a spare takes its place.

## Offline practice

A session started while the app cannot reach Pangea ([connection-status](connection-status.instructions.md)) stays offline and uses only what the device has, up to 10 exercises. The banners offer it to a learner with a full session's worth of saved meanings.

- **Vocab** is meaning exercises only, since listening and speaking need the network. Every word and wrong choice has a saved meaning: one the learner picked, or a dictionary meaning fetched in the last 30 days. The 24-hour wait is dropped, since the saved words are all there is.
- **Grammar** uses only messages saved on the device, because asking the server can hang for 35 seconds. Naming grammar values needs this language's [grammar labels](grammar-analytics.instructions.md#morph-feature-inventory) saved. Corrections have no hint, since the hint is a translation.

Answers earn XP as usual and [upload later](analytics-system.instructions.md#local-first-sync-later); the page says so.

## Future work

New exercise types ([client#3176](https://github.com/pangeachat/client/discussions/3176)), emojis in distractors ([choreo#1546](https://github.com/pangeachat/2-step-choreographer/issues/1546)), and server-side practice history for spaced repetition across devices.
