---
applyTo: "lib/features/subscription/**,lib/routes/settings/settings_subscription/**"
description: "How the client reflects a learner's subscription, takes them to checkout, redeems discount codes and gift links, refreshes their status, and shows and manages their plan."
---

# Subscriptions — Client

The client shows a learner whether they have paid AI access, takes them to checkout where the platform allows it, and lets them manage their plan. The cross-repo design is in [subscriptions.instructions.md](../../../.github/.github/instructions/subscriptions.instructions.md).

## The experience

1. When the app starts, it checks the learner's subscription and starts a free trial for a new learner in their [trial window](#trial-window).
2. An unsubscribed learner outside the trial window finds paid features locked and sees the paywall; dismissing it (`dismissedPaywall`) hides it for a while, longer each time.
3. They choose a plan, with a discount code if they have one, and pay on Stripe's checkout page.
4. Back in the app, the purchase is picked up at once.

## Where entitlement comes from

Entitlement is the `entitlements` list in the choreographer's status response. The org doc's [Platform policy](../../../.github/.github/instructions/subscriptions.instructions.md#platform-policy) sets which plans, prices and checkout a device shows.

## Trial window

An account's trial window is the first days after its creation date, for as long as the free trial lasts ([business model](../../../business/.github/instructions/business-model.instructions.md)). While an account is inside it, has no subscription and has not had a trial, the app asks the choreographer for the free trial each time it starts.

## Checkout and discount codes

Returning from checkout counts as a purchase once the subscription shows up.

A discount code is checked first, so a bad code shows its error in the app and a good one reaches Stripe already applied.

## Gift link

A promo code can arrive as a link, which opens the discount page with the code on every platform, iOS included, and a signed-out visitor's link survives login, signup and onboarding ([routing](routing.instructions.md#a-signed-out-visitors-destination)).

Signed in, the page checks the code at once. A free-year code ([choreographer subscriptions](../../../2-step-choreographer/.github/instructions/subscriptions.instructions.md)) shows one claim button in place of the plans: on web and Android it claims in place; on iOS it opens the gift link in the system browser, following the storefront table. An account that already has Pro is told until when, and its code stays unused. Any other code opens on the plans with the discount applied. A code that fails the check (invalid, expired, or already used, since each works once) shows the usual error with the field on every platform; one refused at claim shows the error alone. Analytics and error reports name the page without the code ([google-analytics.instructions.md](google-analytics.instructions.md)).

## When status refreshes

The app fetches status at startup and keeps it until something may change it. It fetches again when a learner logs in; when a new account is created, so the free trial can start; when checkout is refused because the learner already has a subscription; when the learner cancels; and when the learner taps refresh after a failed load. After a return from checkout or the Stripe billing page, which the device stores as `beganWebPayment` or `launchedBillingPortal`, it checks a few times, waiting longer each time.

## Managing a subscription

Settings shows the plan and billing history, cancels in the app, and opens a Stripe-hosted page only to change the payment card. **Intended — not yet implemented** ([client#10170](https://github.com/pangeachat/client/issues/10170)): the first time the app opens after an account is given Pro, by a teacher's seat or by Pangea Chat, it celebrates with confetti and says who gave it and until when, once for each gift. At signup, this takes the place of the free-trial screen.

## The plan card

The plan card, on Subscription Management and its Manage page, shows the plan, marks a trial, comp or seat as free, and gives one line beneath: the renewal date, when a cancelled plan, trial or comp ends, or, after a renewal payment fails, when the grace period ends. Access lasts until then unless a payment goes through.

**Intended — not yet implemented** ([client#9728](https://github.com/pangeachat/client/issues/9728)): the card shows the next payment's cost, with the full price struck through beside a discounted one, and free when it costs nothing. The line beneath also says when a discount ends, or that the plan will end because no card is on file, with a prompt to add one; a grace period shows as an error. The choreographer sends the discount, the first full-price payment date and whether a card is on file ([2-step-choreographer#3452](https://github.com/pangeachat/2-step-choreographer/issues/3452)), so the app computes no billing dates; without them, the line stays the plain renewal date.

## Star background

The subscription pages show the star art full bleed, covered only by cards, so the stars show between and around them; a solid panel blanking out the middle is a bug. No text sits directly on the art: every line, heading, error, notice and field sits on a card or its own background.

## Open questions

1. Paywall in the trial window. This doc hides the paywall during the trial window, but the code may show it to an unsubscribed learner then. Which is intended?
2. Sponsor display. The client names no sponsor today. Still planned, or dropped?
