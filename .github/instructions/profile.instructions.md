---
applyTo: "lib/features/user/user_model.dart, lib/features/user/user_controller.dart, lib/features/bot/bot_client_extension.dart, lib/features/bot/bot_options_model.dart, lib/features/bot/bot_room_extension.dart, lib/features/bot/widgets/bot_chat_settings_dialog.dart, lib/routes/settings/settings_learning/**, lib/routes/settings/settings_audio/**, lib/routes/onboarding/onboarding_step_views/pick_language_step_view.dart, lib/pangea/common/controllers/pangea_controller.dart, lib/routes/profile/user_home_page.dart"
description: "What a learner's private profile settings store and what each one does, where and when they are created and changed, and how they sync across devices."
---

# Profile Settings

A learner's profile is the record of their own choices: the languages they speak and learn, their level, their role and how the learning tools behave. It exists so the app, the bot and the AI tools work from the same choices on every device. [Switching language](language-switching.instructions.md) covers changing either language, and the [public profile](public-profile.instructions.md) covers what other people can read.

## What the profile stores

One record per account, the `profile` account-data event, kept with the learner's Matrix account. It holds `user_settings`, `tool_settings` and `instructions_settings`.

- **Target language** (`target_language`, what they are learning) and **base language** (`source_language`, what they already speak). The base language is also the language of the app's menus and buttons, unless **app in target language** (`app_language_is_target`) is on, which shows the menus in the target language instead.
- **Self-reported level** (`user_cefr`). The bot and the AI tools pitch their language to it.
- **Gender** (`user_gender`). The bot and the AI tools use it to address the learner correctly.
- **Teacher or learner role** (`self_identified_role`), chosen by the person ([The teacher or learner role](#the-teacher-or-learner-role)).
- **Country and bio** (`country`, `about`), shown on their profile page and copied to the [public profile](public-profile.instructions.md).
- **Find me in search** (`public_profile`), a switch on the profile page. When it is off or unset, the account appears in other people's name searches, for a new chat or an invite, only if they already share a room with it ([finding-people.instructions.md](finding-people.instructions.md#who-is-findable-under-public)). Despite its stored name, it only decides who can find the account by name; what others can read about the account is the [public profile](public-profile.instructions.md).
- **The date the account was created** (`created_at`), which sets the [free-trial window](subscriptions.instructions.md#trial-window).
- **Date of birth** (`date_of_birth`), kept but no longer asked for or read.
- **Tool settings** (`tool_settings`):
  - Check a message for mistakes on send (`auto_igc`); when off, the learner taps the writing-assistance button to check.
  - Play a word's audio when it is tapped (`audioWords`), and play audio for answer choices in practice (`audioChoices`).
  - Listen First (`listenFirst`): one tap plays a choice's audio and a second selects it ([writing-assistance.instructions.md](writing-assistance.instructions.md)).
  - Hear it first (`hearItFirst`): play the sentence before the learner records in read-aloud practice.
  - Read new messages aloud (`audioOnNewMessage`), and read a message aloud when it is tapped (`audioOnMessageClick`) ([message-read-aloud.instructions.md](message-read-aloud.instructions.md)).
  - Device autocorrect (`enableAutocorrect`) ([target-language-keyboard.instructions.md](target-language-keyboard.instructions.md#when-autocorrect-turns-on)).
  - The voice for the target language (`serverVoices`), picked on **Settings → Audio**: a server voice, kept here so it follows the learner, or a device voice, kept on that device, which other devices lack.
  - Developer options (`showDeveloperOptions`), which show extra tools throughout the app.
- **Tutorials** (`instructions_settings`): which tips the learner has dismissed, and how far they are through each tutorial ([tutorials.instructions.md](tutorials.instructions.md)).

Other people do not see these settings, though the homeserver reads the search switch and outreach reads the role.

## How it is created and changed

Signing up creates the profile, and onboarding fills in the languages, level, role and bio ([onboarding.instructions.md](onboarding.instructions.md)).

### Where settings are changed

Learning settings open from four places, each showing and saving the same settings:

1. **Settings → Learning**, the Learning page in the settings panel.
2. **A long press on the writing-assistance button**, which opens the settings as a dialog.
3. **Learning settings in the writing-assistance card's ⋮ menu**, which opens the same settings-panel page.
4. **The target-language flag beside the learner's avatar on the map**, which opens the same settings-panel page.

Inside a room, one more place changes the same profile:

5. **The bot's settings**, opened from the bot's member profile, apply in that room at once.

Country, bio, gender, developer options and the find-me-in-search switch are changed on the profile page, and audio on **Settings → Audio**. Either language can also be changed as [switching language](language-switching.instructions.md) describes.

### The teacher or learner role

The self-identified role, teacher or learner, is chosen in onboarding ([onboarding](onboarding.instructions.md)), and any account can set or change it in learning settings. Outreach outside the app reads it to tell teachers from learners, so an account that did not choose one has no role and does not count as a learner.

When the app opens, an account with no role is asked for one, at most once a day, until it picks one. The question waits until onboarding is over, since onboarding asks for the role itself, and it waits for the world-map greeting if that is still to come.

### Saving and syncing

A change reaches every device the learner is signed in on. Autocorrect's default differs by device, so each device uses its own until the learner makes a choice, and that choice then applies everywhere.

The bot's settings follow the learner's, in their own chat with the bot first and then in their other one-to-one chats with it; activity rooms keep their own.
