---
applyTo: "lib/features/keyboards/**,lib/routes/chat/chat_input_bar.dart,lib/routes/chat/composer_keyboard_context.dart,lib/routes/chat/input_bar.dart,lib/routes/chat/keyboard_prompt_banner.dart,lib/routes/settings/settings_learning/enable_autocorrect_dialog.dart,lib/routes/settings/settings_learning/autocorrect_settings_tile.dart,pangea_packages/keyboard_languages/**,pangea_packages/text_input_context/**"
description: "How the app helps a learner set up and use a keyboard for their target language: how the app detects one, how the keyboard switches to that language on each platform, the prompts to add or switch to one, and the autocorrect setting's defaults."
public: true
---

# Target Language Keyboard (Client)

Learners can choose to turn on autocorrect. It only works as expected when they type with a keyboard in their target language. This doc covers how the app detects that keyboard, how it helps learners install and use one, and how having one affects their autocorrect setting.

## How the app detects the keyboard

iOS and Android tell the app the language of each keyboard a learner has set up. iOS also tells it which one they are using in the composer. Any keyboard for the language counts, whatever its region or script: a Latin American Spanish keyboard is enough for a learner of Spanish. A browser tells the app neither, so on the web the app cannot know whether a learner has one.

## How the keyboard switches to the target language

No platform lets an app choose the keyboard's language outright, so the app uses the closest thing each one offers. It does so only in the composer, the box where a learner writes a chat message. Search, display name and password fields keep the device's usual keyboard.

- **Android**: the app tells the keyboard which language the learner is writing in, and the keyboard switches by itself. This works while the learner's autocorrect setting is on and the keyboard has the language. Gboard, Google's keyboard, also adds the language when it is missing.
- **iOS**: the learner switches keyboard once, by hand, for each target language. iOS then remembers the choice for the composer, in every chat and after the app restarts.
- **Web**: the learner switches by hand, and the keyboard stays in the language they last used. A browser, even on a phone or tablet, cannot tell the keyboard which language is being typed or remember one for the composer.

## The keyboard prompts

A learner who still has something to set up sees a prompt above the composer, a moment after they tap into it.

| What the app can see | Android | iOS |
| --- | --- | --- |
| No keyboard for the target language | Add the keyboard | Add the keyboard |
| A keyboard for it, not used yet | No prompt | Switch to it with the globe key |
| A keyboard for it, already used | No prompt | No prompt |

A prompt goes away by itself once the learner has done what it asks. The learner can also dismiss it, which is remembered on that device for that target language, so a new target language asks again.

The prompt to add a keyboard has a button that opens a dialog with the steps. No dialog opens on its own, and nothing is added to the row the learner types in<!-- private -->, the most crowded part of a narrow screen<!-- /private -->. On Android the dialog leads to the device's keyboard settings. On iOS it can only open the Settings app and list the path, like the [read-aloud voice popup](message-read-aloud.instructions.md)<!-- private -->, because Apple offers no public link to keyboard settings and using the private one risks App Store rejection<!-- /private -->.

The prompts are advice, and a learner can type on any keyboard. When the app cannot tell which keyboards a learner has, it shows no prompt<!-- private -->: a missed prompt costs one learner some autocorrect, while a wrong one bothers every learner on that kind of device<!-- /private -->. That is why web has no prompts.

## When autocorrect turns on

The learner's autocorrect setting<!-- private --> (`enableAutocorrect`)<!-- /private --> allows the device's keyboard to autocorrect in the composer. Its default depends on the device:

- **Android**: on, because the app can tell the keyboard which language to correct in.
- **iOS**: off until the app has seen the learner using a keyboard for the target language in the composer, then on. With only an English keyboard, autocorrect could turn the learner's Spanish into English, and being shown a prompt does not mean the learner acted on it.
- **Phone or tablet browser**: off. The keyboard corrects in whatever language it is in, so turning autocorrect on suits a learner who already switches by hand.
- **Desktop browser**: off and locked, whatever the learner chose on another device, because there is no device keyboard to do the correcting.

Turning autocorrect on in learning settings shows the same steps for adding a keyboard. Changing target language clears the learner's choice and returns to the default above, because a choice made for Spanish says nothing about Japanese.
