# Subscription Plans Design

## Goal

Teachers subscribe to one of three plans (Free, Monthly, Yearly). A plan sets limits, such as
how many student seats, cohorts and activities per cohort a teacher may have. Built in small slices, each safe to ship
on its own.

## Functional requirements

- Three plans: Free, Monthly and Yearly. The admin (the platform owner) can change a plan's
  price and limits.
- Every teacher has exactly one active subscription. New teachers start on Free.
- Monthly and Yearly renew automatically through Razorpay.
- Changing a plan's limits never changes what existing subscribers already bought.
- When a paid subscription ends, the teacher falls back to Free. No data is deleted.
- Creating or publishing a cohort, or adding an activity to a cohort, is refused when it would
  go over the teacher's limits.

## Non-functional requirements

- **Safe increments:** every migration only adds tables or columns, with safe defaults. Nothing
  is renamed or removed, so each slice ships without breaking the one before.
- **Money correctness:** Razorpay webhooks are verified, stored, and processed idempotently in a
  job (the same pattern as the Pay gem: save the event, process it, keep the row).
- **No running counters:** limits are checked by counting real rows when something is created,
  so there is no count to drift out of step.

## Core entities

### `plans` (the price list, shared by everyone)

| Column | Notes |
|---|---|
| `name` | `Free`, `Monthly`, `Yearly`. |
| `interval` | `none`, `month`, `year`. |
| `price_paise`, `currency` | 0 for Free; currency defaults to `INR`. |
| `seat_count` | Student seats the plan gives. |
| `max_cohorts` | Published cohorts allowed at once; null means no limit. |
| `max_activities_per_cohort` | Activities allowed in one cohort, across all its chapters; null means no limit. |
| `razorpay_plan_id` | Empty for Free. |
| `active` | Retires a plan without deleting it. |

### `subscriptions` (what one teacher bought)

| Column | Notes |
|---|---|
| `teacher_id`, `plan_id` | |
| `status` | `active`, `past_due`, `cancelled`, `expired`. |
| `seat_count`, `max_cohorts`, `max_activities_per_cohort`, `price_paise` | Copied from the plan at purchase. |
| `current_period_start`, `current_period_end` | Empty for Free, which never expires. |
| `cancel_at_period_end` | |
| `razorpay_subscription_id` | Empty for Free. |

- Partial unique index on `teacher_id` where `status` is `active` or `past_due`: one live
  subscription per teacher.
- `Teacher has_one :subscription` (the live one) and `has_many :subscriptions` (history).

## Deep dive

### Checking limits

Every limit is read from the teacher's live subscription, never from the plan.

**Cohorts and seats** start at the cohort: cohort → teacher → subscription, one hop. A
validation runs when a cohort is created or published:

- count the teacher's published cohorts against `max_cohorts`;
- sum the `capacity` of their published cohorts against `seat_count`;
- count only published cohorts, so drafts and archived cohorts use nothing.

**Activities** are created through their own API, under a chapter, so the check hops activity →
chapter → cohort → teacher → subscription. A validation on `Activity` creation counts the
cohort's activities (`cohort.activities`, already a `has_many :through` the chapters) against
`max_activities_per_cohort`. `Activity` already has `delegate :cohort, to: :chapter`, so the
check reads `cohort.teacher.subscription` without new associations.

### Changing plans

A teacher has one live subscription. Buying another plan closes the current row and creates a
new one with the new plan's limits copied in. Timing (switch now with a prorated charge, or at
the end of the current period) is decided in slice 4.

### Edge cases (later slices)

- **Expiry mid-cohort:** the teacher falls back to Free. Running cohorts carry on; they just
  can't publish new cohorts or add seats over the Free limits.
- **Downgrade below current usage:** block new publishing until under the limit; never remove
  students.
- **Failed payment:** `past_due`, a short grace period, then `expired` and back to Free.
- **Cancelling:** stays active until `current_period_end`, then falls back to Free.

### Build order

1. **Data only:** `plans` with Free, Monthly and Yearly rows; `subscriptions`; a backfill
   putting every existing teacher on Free; a Free subscription created at sign-up. No payments,
   no enforcement.
2. **Limit checks:** the cohort and activity validations above.
3. **Payments:** Razorpay Subscriptions for Monthly and Yearly, and the webhooks
   (`subscription.charged` moves the period forward, `subscription.halted` sets `past_due`).
4. **Lifecycle:** upgrades, downgrades, cancelling, grace periods and expiry back to Free.

### Plan limits

| Plan | Seats | Max cohorts | Max activities per cohort | Price |
|---|---|---|---|---|
| Free | 20 | 1 | 3 | ₹0 |
| Monthly | no cap | no cap | no cap | open |
| Yearly | no cap | no cap | no cap | open (cheaper per month than Monthly) |

"No cap" is stored as null. Monthly and Yearly differ only in billing period and price.

### Open questions

- Prices for Monthly and Yearly.
- Do only teachers subscribe, or do students pay for anything besides cohort seats?
- Upgrade mid-period: switch now with a prorated charge, or at the end of the period?
