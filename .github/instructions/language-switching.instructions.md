---
applyTo: "lib/features/languages/language_flag_chip.dart, lib/features/languages/context_language_switch_target.dart, lib/features/languages/analytics_language_order.dart, lib/features/quests/course_language_scope.dart, lib/routes/courses/course_info_chip_widget.dart, lib/features/user/user_controller.dart, lib/routes/settings/settings_learning/**, lib/routes/onboarding/onboarding_step_views/pick_language_step_view.dart"
description: "How a learner changes language: switching the target language from the content in front of them (the language chip, the switcher, the send-time popup and the reading toolbar's link), why a switch is cheap, and the confirmation before a new base language changes the menus."
public: true
---

# Switching language

Course and activity content is language-specific, but the learner's target language is one setting in their [profile](profile.instructions.md), so a learner in several courses often meets content in another language. This doc covers how a learner changes either language. Switching the target out of that mismatch should be easy and low-stakes, so it happens **on the surface the learner is already looking at**, without a trip to settings.

## Where a switch is offered

1. **The language chip is the switch.** Every surface that shows its content's language draws it as a chip. When it differs from the learner's target, the chip is tinted in the warning colour, which signals caution, and tapping it opens the switcher. Nothing opens unasked<!-- private -->: these panels reopen on nearly every move, so an offer that opened by itself would keep coming back, with no way for the learner to stop it<!-- /private -->.
2. **The language switcher** is the same list of every target language that learning settings uses, so it behaves the same wherever it opens. The chip's language and the languages the learner has progress in come first, so the few they move between need no scrolling or search. Picking one switches at once.
3. **The send-time popup** is the backstop. Sending a message in an activity whose language differs from the learner's target offers to switch, at most once per 30 minutes per room so it does not nag, and confirming switches and then sends the message, unless writing assistance finds something to review first.<!-- private --> It stays because the chip is deliberately quiet: only this reaches a learner who has not noticed the mismatch.<!-- /private -->
4. **The reading toolbar.** Tapping a tool that is greyed out because of the message's language shows a snackbar saying learning tools are off for messages not in the target language, with a link that makes that language the target. The link is left out when the message is in the learner's base language or in one the app does not recognize.

## What a switch does

**A switch to the learner's base language is refused before it starts.** Every offer knows before it asks, so none of them offers the base language.

**A switch is cheap and loses no progress.** Each language keeps its own progress<!-- private --> ([analytics-system.instructions.md](analytics-system.instructions.md#per-language-isolation))<!-- /private -->, so switching back finds it intact, and every switch takes effect on one tap, with no second confirmation. A switch does end an unfinished practice session.

## Changing the base language

The app's menus and buttons are shown in the base language, so a new base language that would switch them asks first, naming the language the menus will switch to. Nothing changes until the learner confirms. Learning settings and the onboarding language step both ask, and only when the menus would actually switch, so not while the app is shown in the target language. A target-language switch still takes effect at once, as above.
