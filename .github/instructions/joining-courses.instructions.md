---
applyTo: "lib/features/join_codes/**,lib/features/course_access/**,lib/pangea/common/widgets/course_access_sheet.dart,lib/routes/chat_list/**,lib/routes/courses/**,lib/routes/onboarding/**,lib/pangea/spaces/**,lib/utils/url_launcher.dart,lib/config/routes.dart,web/index.html,ios/Runner/Runner.entitlements,android/app/src/main/AndroidManifest.xml"
description: "How a learner gets into a course in the app (class link, class code, asking to join), what an admin sees of a request, which invites the app accepts without asking, and how a shared link reaches the app on a phone."
public: true
---

# Joining Courses — Client Design

A course is a Matrix course space. A learner gets into one in the app by opening a class link, typing a class code, or asking to join. Every way into a course, emailed invitations included, is in the org [joining courses](../../../.github/.github/instructions/joining-courses.instructions.md) doc; link shapes are in the org [deep-linking](../../../.github/.github/instructions/deep-linking.instructions.md) contract.

Joining a course during onboarding sets the language a new learner is learning to the course's, unless they already speak it. Joining later does not change it; a learner whose language differs from the course's can switch from its page, with the same exception ([Switching language](language-switching.instructions.md#where-a-switch-is-offered)).

## Class link

A class link is the app's web address followed by the course's code<!-- private -->, `https://app.pangea.chat/<code>`<!-- /private -->, shared or printed as it is. Only a course's admins are offered Share on the course page.

Opening it joins straight away; a failed join shows the code form with the error.

**Where a join lands**, for a link or a code:

- A course, or a chat in a course they have joined: the course page. Any other chat: the chat itself.
- An activity session: that session's start page while it waits for players, or its chat once it has started, because the invitation means "come join my session". Someone outside the course cannot load it, so it is not opened beside the activity.

**Signed out.** The visitor is sent to log in and the link waits for them ([routing § A signed-out visitor's destination](routing.instructions.md#a-signed-out-visitors-destination)), used once whether or not the join works, so a later sign-in does not join a course by surprise. The login and signup screens say the code was kept ([signup-and-login](signup-and-login.instructions.md#arriving-with-a-class-code)); a new user joins during [onboarding](onboarding.instructions.md#joining-a-course-during-onboarding). Activity and DM invite links wait through sign-in the same way.

## Class code

Onboarding, the add-course code page and the public course sheet take a code the same way. The server checks it and invites the learner, and the app accepts the invite and opens the course. The code is the authorization, so no admin approves it ([knock with code](../../../synapse-pangea-chat/.github/instructions/knock-with-code.instructions.md)).

## Course access

An admin chooses who can join in one "Who can join?" sheet, on the create-course page and in the course's More section. It lists the four [kinds of course](../../../.github/.github/instructions/course-spaces.instructions.md#kinds-of-course) in the educator dashboard's order and words. The app offers Public, Approval required and Private<!-- private -->; Protected is set on the educator dashboard<!-- /private -->.<!-- private --> A Protected course shows Protected as its kind, with the other three locked and the reason given.<!-- /private --> A course made in the app starts as Approval required.

## Asking to join

A learner asks from the public course preview ([course-preview](course-preview.instructions.md))<!-- private --> or the public room sheet or dialog<!-- /private -->. A dialog confirms the request, and they wait for an admin. An admin sees the request in three places:

- **The course's number**: each person asking adds one to the [number on the course's avatar](attention-badges.instructions.md#one-home-and-a-trail-to-it) in the nav rail, the course list and the mobile course shortcut, until the request is answered.
- **Catch up** at the top of the course page: a [row](attention-badges.instructions.md#catch-up) for each person asking, with Approve to admit them. Their picture's menu denies one. Marking the course read leaves it alone, because a request is a decision.
- **Participants page**: people asking come last, marked as knocking ([course-participants](course-participants.instructions.md)).

<!-- private -->
Admins ask for a student's analytics the same way.
<!-- /private -->

## Invites the app accepts without asking

The app joins a learner without asking when the invite comes from their own class link or code, answers their own request to join, is to a course inside a course they are in, or is to their analytics room. Tapping an invited chat in a chat list asks first, with Accept, Decline or Block. Tapping a course they left joins it again if it is Public; any other kind needs the class link or code, an invitation or an admin's approval. The server adds them to a course's [default chats](../../../synapse-pangea-chat/.github/instructions/course-default-chats.instructions.md). Any other course invite asks them to accept or decline. Requests to join are remembered in the learner's account, so an approval is recognized on any device.

**Tapping an invite notification** does not open the invited room<!-- private -->, because opening a chat joins it<!-- /private -->. An activity session opens its activity page; a chat in a joined course opens the course's page; anything else shows the accept or decline prompt (with Block, for a chat). An invite the app accepts without asking opens directly.

**An invite to a full or finished roleplay session** says so when opened. The learner can decline it, or still open the chat, since someone may be invited on purpose to see the session.<!-- private --> The invite is not withdrawn, because that could have side effects, especially for teachers.<!-- /private -->

## Deep linking on a phone

A shared link reaches the app in one of three ways:

1. **App installed.** iOS Universal Links and Android App Links open the app from the tap, link intact. A sign-in that started in the browser finishes there.
2. **App not installed.** The link opens in the browser and works as on a computer. Nothing carries it through a store install<!-- private --> (no deferred deep linking)<!-- /private -->, so a teacher's course-claim email says to tap its button again after signing in, unless their verified email already matches the invitation ([create course space](../../../synapse-pangea-chat/.github/instructions/create-course-space.instructions.md)).
3. **In-app browsers** often do not fire app links; the browser version works there.

Install prompts wait for a tap<!-- private -->, because browsers block a page from opening an app or store by itself; an automatic bounce failed silently and lost the link<!-- /private -->. A small bar offers the app on every page, hidden for two weeks once dismissed. In Chrome and similar Android browsers it opens the installed app on the same page, or the Play Store if the app is not installed; other Android browsers, such as Firefox, go to the Play Store. On iOS it links to the App Store without carrying the page, and its button says it gets the app. It shows on iOS because Safari's Smart App Banner, which opens an installed app with the link, is hidden in Private Browsing and absent from other iOS browsers.

<!-- private -->
## Future work

- The public room sheet and dialog label the ask-to-join button differently; they should match.
<!-- /private -->
