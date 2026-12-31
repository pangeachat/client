---
applyTo: "lib/features/languages/**,lib/routes/settings/settings_learning/**"
description: "How the app gets the language list, keeps it on the device, and which languages it shows when a learner picks their own language, a language to learn, or a course language."
public: true
---

# Language list — client

The app shows the languages that the [language record](../../../.github/.github/instructions/language-list.instructions.md) offers.<!-- private --> What makes a language offered as an L1 or an L2 is in that org doc. This doc covers how the app gets the list and how it shows it.<!-- /private -->

## Getting the list

The app reads every supported language<!-- private --> from the CMS without signing in<!-- /private -->, keeps the list on the device, and reads it again about once a day. The refresh never delays opening the app: with a saved list, the app starts from it and refreshes in the background, keeping the saved list if the refresh fails. Only a first launch, with no saved list, waits<!-- private --> for the CMS<!-- /private -->.

<!-- private -->
If the CMS cannot be reached on a first launch, the app uses a short list built into it.
<!-- /private -->

## Which languages each choice shows

- **The learner's own language (L1):** every language except same-script regional variants. English (US) and Spanish (Mexico) are left out, but a different writing system, such as Traditional Chinese, Jawi Malay or Shahmukhi Punjabi, stays.
- **A language to learn (L2):**<!-- private --> every language whose tier is not `na`.<!-- /private --> A regional version, such as Spanish 🇲🇽, is also the learner's accent: unless the learner has picked a voice, audio in that language uses one from that country when it is as good as any other ([known-good voice](word-text-to-speech.instructions.md#known-good-voice)).
- **A course's language, when filtering courses:** the L2 languages without their regional variants, so "Portuguese" appears but not "Portuguese (Brazil)".

## How a language is shown

The app shows a language's name in the learner's interface language when it has a translation<!-- private -->, and the CMS name otherwise<!-- /private -->. A regional variant shows its flag in place of the region: "Portuguese 🇧🇷" instead of "Portuguese (Brazil)".

<!-- private -->
The app loads each flag from a URL with a query string that the website does not use. The website shows the same flag files as plain images, which S3 sends without CORS headers, and the browser shares that copy across pangea.chat, where the app's request for it fails and shows the globe. Keep the query string, and load the app's flag URL only with CORS.
<!-- /private -->
