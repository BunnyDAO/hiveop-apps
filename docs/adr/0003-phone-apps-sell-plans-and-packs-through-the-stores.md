# 0003 — Phone apps sell plans and credit packs through Apple and Google

Date: 2026-12-03 · Status: accepted · Supersedes 0002

## Decision

The iOS and Android apps sell Pro, Pro+ and Ultra (monthly only) and the four credit packs through Apple In-App Purchase and Google Play Billing, in every storefront, at the same prices as the web. RevenueCat sits between the stores and the HiveOp backend. In the US storefront a small "or subscribe on hiveop.io" link stays under the store button. Stripe remains the billing for the site and the desktop app. One person has at most one active plan, whatever its billing source; a plan is changed or cancelled where it was bought.

## Why

The owner wants hardcore phone-first users (TikTok/Reddit arrivals) to pay without a laptop (2026-12-03). ADR-0002's US-only link-out left every non-US phone user with no way to buy and no hint where to. The owner accepts the stores' 15% (Small Business Program) rather than raising in-app prices, as ChatGPT and Claude do.

## Consequences

- In-app subscribers have no metered overage (stores can't bill usage); when monthly credits run out they buy a credit pack or upgrade.
- The backend must hold Stripe, Apple and Google plans in one list and react to store renewals, refunds and expiries.
- Deleting a HiveOp account cannot cancel a store subscription; the app warns first and points to the store's subscription settings.
- Annual plans, trials, Crew, hosting and pay-as-you-go stay web-only.

## Alternatives rejected

- Keep ADR-0002 (US link-out only): no way to convert non-US phone users.
- Higher in-app prices to cover the 15%: phone-first users notice; peers charge the same.
- Building StoreKit + Play Billing + receipt validation ourselves: about twice the work and ongoing upkeep.
