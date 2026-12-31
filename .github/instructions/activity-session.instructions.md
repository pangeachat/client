---
applyTo: "lib/routes/chat/activity_sessions/**,lib/routes/chat/choreographer/activity_orchestrator/**,lib/features/activity_sessions/**,lib/features/download/**,lib/features/mode_tips/**,lib/routes/chat/mode_tip_banner.dart"
description: "What a learner sees inside a running activity session and when it ends: the goal header, target vocab, the summary, saving, the bot's seat, the chat background, voice and emoji tips, rating and the transcript."
public: true
---

# Activity Session

What a learner sees while playing a conversation activity, and when it ends. Finding and starting one, and its media, belong to [activities](activities.instructions.md) and the [start page](activity-start-page.instructions.md).

## The experience

1. The chat opens with the activity's media on top. Its header carries a diamond for each goal, the current goal and the session's XP.
2. Target vocab the learner uses turns gold in messages and the vocab chips.
3. A helpful message part-fills a goal's diamond and pays that part of its XP; earning the goal fills it and bursts the rest. Earning them all turns the goal line gold, pointing to "I'm done".
4. The learner taps "I'm done" and their summary appears at once for a subscriber, with a rating card for everyone. In a roleplay, others' summaries join as each finishes.
5. The session saves itself and leaves Chats. Its transcript downloads from the chat's menu.

## Target vocab in the conversation

- A word matches in any form, and a set phrase is one entry, matched word by word.<!-- private --> The gold highlight and the used chips follow one rule. Analytics stays per word.<!-- /private -->

## The goal header

- The goals sit in the header so the media stays the focus; tapping opens their list.
- Session XP is a plain number, so the eye stays on the goal. It shows only to a role-holder learning the session's language.
- Learners' faces beside the XP open everyone's session XP, live, highest first, bot excluded.
- Diamonds keep the goals' order; the current goal, the first unfinished, is larger and highlighted. Each is grey and fills with gold.
- In Easy and Medium, a hint on what the current goal still needs opens in the message bar for every learner, subscribed or not. Closed, the lightbulb beside Send or a new hint reopens it.
- "I'm done" works early. With a goal unearned it asks first, and the learner can say they finished them all, which <!-- private -->[records a claim for the team](../../../.github/.github/instructions/conversation-orchestrator.instructions.md#feedback-on-awards) and <!-- /private -->changes no diamond or XP<!-- private -->; a failed send is shown<!-- /private -->. They can undo the ending: in a discussion at any time, in a roleplay until every player has finished or left, and never in Hard.
- <!-- private -->Not built yet: [each player ends only for themselves](../../../.github/.github/instructions/activities.instructions.md#where-every-mode-is-headed). <!-- /private -->In a roleplay, admins still get "End for all", except in Hard and in two-person bot sessions.
- With no goals the header still opens the actions, so nobody is stranded.
- A discussion uses the same header, with its questions as the goals.

## Voice and emoji tips

- After three typed messages, a closable line above the message box gives a Pro learner a tip: voice earns more XP or, once they use voice, give words an emoji. Without Pro, neither earns XP.
- One tip per session and per day, hidden while typing or recording, until that mode is used three times.

## The summary

[Activity summary](../../../.github/.github/instructions/activity-summary.instructions.md) says what a summary holds and when it is made.

- Once the whole session ends, the summary replaces the header, showing the picked participant's goals, the viewer's own by default. Only the viewer's own card keeps the session XP.
- A discussion never ends as a whole, so its header stays. The student's card lists the questions they answered; undoing the ending removes it.
- The "1st" marks compare learners, so they show once everyone has finished.
- A failed regeneration keeps the old summary; a failed translation shows it as written.

## Completion saves itself

- A session saves even if it finished while the learner was away.
- A discussion saves when the learner ends their own part, which also mutes the room. If muting fails, the ending is undone and the learner is told.
- Once saved, the end card says so, subscribed or not, and opens the [page that lists it](activities.instructions.md#the-can-dos-page).
- Below it, a subscriber gets a button to [practise the session's words](practice-exercises.instructions.md#session-practice). It stays after practice, and the card's XP rises by what practice earned.

## The bot's seat

- When the bot [took the last seat on its own](../../../.github/.github/instructions/open-activity-sessions.instructions.md#roleplays), the chat says why and, after a day, that the bot awaits a message, having sent none.

## The chat background

- No activity image shows behind the chat<!-- private -->; it was too busy over the map<!-- /private -->. A per-device setting fades it in, replacing the wallpaper, as the media scrolls away.

## The rating card

- It appears once the learner's role is finished<!-- private -->, trusted as proof of play<!-- /private -->.
- After a rating it stays away until the learner plays a new version. Dismissing hides it for this visit.
- A rejected comment keeps the card open to reword.

## Downloading the transcript

- Any member can download what they can read; web only<!-- private --> until native is tested<!-- /private -->.

## Open questions

- Should research-study or minor-heavy rooms restrict exporting everyone's messages?
- Should an archived session show its timeline and saved summary?
