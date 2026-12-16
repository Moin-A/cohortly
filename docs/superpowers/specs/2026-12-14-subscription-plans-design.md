# Subscription Plans Design

## Goal

Teachers subscribe to one of three plans (Free, Monthly, Yearly). A plan sets limits, such as
how many student seats, cohorts, chapters per cohort and activities per chapter a teacher may have. Built in small slices, each safe to ship
on its own.

## Functional requirements

- Three plans: Free, Monthly and Yearly. The admin (the platform owner) can change a plan's
  price and limits.
- Every teacher has exactly one active subscription. New teachers start on Free.
- Monthly and Yearly renew automatically through Razorpay.
- Changing a plan's limits never changes what existing subscribers already bought.
- When a paid subscription ends, the teacher falls back to Free. No data is deleted.
- Creating or publishing a cohort, or adding a chapter or an activity, is refused when it would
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
| `max_activities_per_chapter` | Activities allowed in one chapter; null means no limit. |
| `max_chapters_per_cohort` | Chapters allowed in one cohort; null means no limit. |
| `razorpay_plan_id` | Empty for Free. |
| `active` | Retires a plan without deleting it. |

### `subscriptions` (what one teacher bought)

| Column | Notes |
|---|---|
| `teacher_id`, `plan_id` | |
| `status` | `active`, `past_due`, `cancelled`, `expired`. |
| `seat_count`, `max_cohorts`, `max_activities_per_chapter`, `max_chapters_per_cohort`, `price_paise` | Copied from the plan at purchase. |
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
chapter's activities (`chapter.activities`) against
`max_activities_per_chapter`. `Activity` already has `delegate :cohort, to: :chapter`, so the
check reads `cohort.teacher.subscription` without new associations.

**One shared concern for every limit.** The checks differ only in what they count and which
limit they read, so they live in one concern with a class macro, the same pattern as
`Positioned` / `positioned_within`. It is a separate module from `Positioned` (ordering and plan
limits change for different reasons), included alongside it where needed:

```ruby
# Activity
include PlanLimited
limited_by :max_activities_per_chapter, teacher: -> { chapter&.cohort&.teacher }, count: -> { chapter.activities }

# Cohort
include PlanLimited
limited_by :max_cohorts, teacher: -> { teacher }, count: -> { teacher.cohorts }

# Chapter
include PlanLimited
limited_by :max_chapters_per_cohort, teacher: -> { cohort&.teacher }, count: -> { cohort.chapters }
```

Cohorts have no draft/published status yet, so slice 2 counts all of a teacher's cohorts; it
moves to `teacher.cohorts.published` once that status exists. The check runs only on create,
so after a downgrade existing cohorts and activities can still be edited. A teacher with no
live subscription can't create either.

The macro registers a validation on create that reads the limit from the teacher's live
subscription, skips the check when the limit is null (no cap), and otherwise compares the count
of the scope's real rows with it. The scope is an argument because what is counted differs:
activities per chapter, chapters per cohort, cohorts and seats per teacher. Seats sum `capacity` rather than count
rows, so that check takes a sum instead of a count.

**Indexes.** Limits are read from the one live subscription found by the `teacher_id` index, so
the limit columns themselves need no index.

### Changing plans

A teacher has one live subscription, enforced by the partial unique index on `teacher_id`.
Buying another plan closes the current row (cancelled or expired) and creates the new one in
the same transaction, so a teacher is never left with two live subscriptions or none. `Plan#subscribe!`
does this: it cancels the live row, then creates the new one. Timing (switch now with a prorated charge, or at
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

| Plan | Seats | Max cohorts | Max activities per chapter | Max chapters per cohort | Price |
|---|---|---|---|---|---|
| Free | 20 | 1 | 3 | 3 | ₹0 |
| Monthly | 40 | no cap | no cap | no cap | ₹2,000 a month |
| Yearly | 50 | no cap | no cap | no cap | ₹22,000 a year (11 months of Monthly; one month free) |

"No cap" is stored as null.

**Seats vs price.** Seats are fixed by the plan (Free caps a teacher at 20). The price of a
cohort is set freely by the teacher and is not limited by any plan. The seat check waits for a
`capacity` column on cohorts.

### Open questions

- Do only teachers subscribe, or do students pay for anything besides cohort seats?
- Upgrade mid-period: switch now with a prorated charge, or at the end of the period?
