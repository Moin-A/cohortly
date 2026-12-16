# Invites and Payments Design

## Goal

Once a teacher submits a cohort, they can bring students in and get paid. Students arrive one
of two ways, by a personal email invite or from a campaign post, pay the cohort's price
through Razorpay, and become enrolled students with access to everything in that cohort.

Accounts (`Student`) and memberships (`enrollments`) already exist. This design adds
**invites**, **campaign links** and **payments**.

## Functional requirements

- After review and submit, the teacher can invite students in two ways:
  - **Email invite:** the teacher adds people as name + email pairs (typed or pasted). Each
    gets a designed email with the cohort's title, image, price and a "Join cohort" button
    that opens their personal invite link.
  - **Campaign:** the teacher gets a public cohort link plus a ready-made post (image, title,
    price) to share on Instagram, LinkedIn or WhatsApp. Each campaign link carries its own
    tag (e.g. `instagram-dec`).
- Opening either link shows the cohort page: details, chapters, teacher, price, seats left
  and a "Join" button.
- The student signs up (or logs in) as a Student, then pays the cohort price. An email
  invite pre-fills the email at sign-up.
- Once Razorpay confirms the payment, the student gets an active enrollment in that cohort
  and access to all of its resources: chapters, lessons, live sessions and the rest.
- A student who pays for another cohort gets a second enrollment on the same account.
- The teacher sees each email invite's status (sent / opened / paid) and can resend or
  revoke it, and sees clicks and payments per campaign link.
- The student gets a "you're in" email after paying.
- The teacher sets the cohort price freely; the plan only caps seats (see the subscription
  plans design).

Out of scope for now: posting directly to Facebook or Instagram for the teacher, SMS and WhatsApp invites, teacher payouts (Razorpay Route), refunds
through the UI, coupons.

## Non-functional requirements

- **Pay once, enrol once:** a payment never creates two enrollments, and a webhook delivered
  twice changes nothing the second time.
- **Trust only the webhook:** the enrollment is created from Razorpay's signed webhook (or a
  server-side payment check), never from the browser's redirect.
- **No overselling:** seats are checked when the order is created and again when the
  enrollment is created, under a lock on the cohort.
- **Unguessable links:** invite and campaign tokens are random (`has_secure_token`), and an
  email invite only works for its own email.
- **Emails don't block requests:** every email is sent from a background job.

## API

GraphQL, like the rest of the app.

| Operation | Who | What |
|---|---|---|
| `createInvites(cohortId, recipients: [{name, email}])` | teacher | One invite per recipient; queues the emails. |
| `resendInvite(id)`, `revokeInvite(id)` | teacher | |
| `createCampaignLink(cohortId, tag)` | teacher | Returns the public URL and post content. |
| `invites(cohortId)`, `campaignLinks(cohortId)` | teacher | Status, clicks and payments. |
The student side is server-rendered Rails pages (see "Join flow stays in Rails"):

| Route | What |
|---|---|
| `GET /join/:token` | Public cohort landing page, with Open Graph tags. |
| `GET /join/:token/sign_up`, `/join/:token/sign_in` | Devise sign-up (as a Student) or sign-in, returning to the checkout. |
| `GET /join/:token/checkout` | Signed-in student: checks seats, creates the Razorpay order and a `created` payment, opens Razorpay Checkout. |
| `GET /join/:token/done` | "You're in" page, or "payment pending" until the webhook lands. |
| `POST /webhooks/razorpay` | Verifies the signature, stores the event, processes it in a job. |

## Core entities

### `invites` (one per email invite)

| Column | Notes |
|---|---|
| `cohort_id` | |
| `name`, `email` | The recipient. |
| `token` | Unique, random; in the link. |
| `status` | `pending`, `sent`, `opened`, `accepted`, `revoked`. |
| `sent_at`, `opened_at`, `accepted_at` | |
| `expires_at` | Optional. |

Unique on (`cohort_id`, `email`) so one person isn't invited twice to the same cohort.

### `campaign_links` (one per shared post)

| Column | Notes |
|---|---|
| `cohort_id` | |
| `tag` | Teacher's label, e.g. `instagram-dec`. Unique per cohort. |
| `token` | Unique, random; in the link. |
| `clicks_count` | Counter. |
| `active` | The teacher can switch a link off. |

### `payments` (one per checkout attempt)

| Column | Notes |
|---|---|
| `student_id`, `cohort_id` | |
| `amount_paise`, `currency` | Copied from the cohort price when the order is created. |
| `status` | `created`, `paid`, `failed`, `refunded`. |
| `razorpay_order_id` | Unique. |
| `razorpay_payment_id` | Unique, set when paid. |
| `source_type`, `source_id` | Polymorphic: the invite or campaign link it came from. |

### `enrollments` (exists)

Add `payment_id` (nullable; free cohorts have none). Everything else stays: an active
enrollment is what gives access (`Cohort#enrolled?`, `Cohort.visible_to`).

### `cohorts` (exists)

Needs `price_paise`, `currency` and `capacity` (seats, within the plan's `seat_count`).

## Deep dive

### Student flow

1. The student opens `/join/:token`. The token is looked up in invites, then campaign links;
   an invite moves to `opened`, a campaign link's `clicks_count` goes up.
2. If already enrolled, they go straight to the cohort.
3. They sign up or log in as a Student (Devise, in Rails). For an email invite, the email is
   pre-filled and must match.
4. The checkout page checks seats, creates a Razorpay order for the cohort price and a `created`
   payment, and the browser opens Razorpay Checkout.
5. Razorpay sends `payment.captured`. The job marks the payment `paid` and, in one transaction
   with the cohort row locked, checks seats again and creates the active enrollment. An
   invite moves to `accepted`.
6. The done page confirms it, the student gets the "you're in" email, and "Go to cohort" opens
   the cohort in the React app.

A cohort with price 0 skips steps 4–5: the enrollment is created directly.

### Idempotency

Webhook events are stored with Razorpay's event id (unique) and processed once. The payment
row is unique on `razorpay_order_id`, and enrollments are already unique on
(`cohort_id`, `student_id`), so a repeated event or a double click can't create a second
enrollment.

### Seats

Seats left = cohort `capacity` − active enrollments. If the last seat is taken between order
and payment, the payment is refunded automatically and the student is told the cohort is
full.

### Emails

- **Invite email:** recipient's name, cohort image, title, price, teacher, "Join cohort"
  button.
- **You're in:** sent after enrollment, with a link to the cohort.
- **Teacher notice:** "Name joined Cohort", optional.

Built with Action Mailer, sent from jobs, through a transactional provider (SES, Postmark or
Resend).

### Public cohort page (served by Rails)

`/join/:token` is a server-rendered Rails page, not part of the front-end app. WhatsApp,
Instagram and LinkedIn build link previews by reading the page's meta tags without running
JavaScript, and those tags differ for every cohort, so Rails looks up the cohort and writes
them into the HTML before it goes out:

- Open Graph tags: `og:title` (cohort name), `og:description` (teacher, price, what's
  included), `og:image` (cohort image), `og:url`.
- The visible page stays simple: cohort name at the top, teacher, price, what's included
  (lessons, live sessions), seats left and a "Join" button.

### Join flow stays in Rails

The whole student path, landing page → sign-up / sign-in → checkout → done, is server-rendered
Rails, not the React app (cohortly-ui). Rails already has what it needs: Devise with its own
views and `SessionsController`, Turbo and Stimulus. So:

- **Sign-up and sign-in** use Devise's web forms, creating a `Student`, with the token kept in
  the URL so they return to the checkout afterwards.
- **Checkout** is a Rails page that creates the Razorpay order on the server; a small Stimulus
  controller opens Razorpay Checkout (`checkout.js`) and, on success, goes to the done page.
  The enrollment still comes only from the webhook; the done page waits for it (Turbo Stream
  or a short refresh).
- **Hand-off to the app:** "Go to cohort" opens the cohort in the React app. The student is
  already signed in to Rails, so the hand-off issues the React app's refresh cookie (the same
  one `Api::SessionsController` sets), and the app picks up the session without a second
  login. If the two run on different domains, a one-time sign-in token in the link does the
  same job.

This keeps the student path in one place, with no GraphQL operations for it, and the landing
page's link previews work for free.

### Campaign post

The invite link is really a **cohort landing page**; email invites and campaigns are two ways
of sending people to it. A campaign link carries only its tag (e.g. `facebook-dec`), not
anything about who clicked: Facebook and other apps don't pass that on. Clicks and payments are
counted per tag; who paid is known once they sign up.

**Generated caption.** Cohortly drafts the post for the teacher from what it already knows:
cohort title, teacher, what's included (chapters, lessons, live sessions), price, start date
and seats left, with the tagged link at the end.

- An AI step writes a few versions per channel and tone, e.g. short for WhatsApp, longer for
  LinkedIn and Facebook, with hashtags for Instagram.
- The teacher picks one, edits it, and copies it or shares it with one tap (the platform's own
  share link, e.g. WhatsApp `wa.me/?text=`, or the phone's share sheet).
- The cohort image goes with it; the link preview comes from the Rails page above.

**Posting stays with the teacher.** Cohortly never asks for a teacher's Facebook (or any social)
password. Posting directly on their behalf would need a "Connect Facebook" button using
Facebook Login and Meta's app review, which is out of scope for now.

### Edge cases

- **Revoked or expired invite:** the page says the link no longer works.
- **Student pays but closes the tab:** the webhook still enrols them.
- **Payment fails:** the payment is `failed`; they can try again from the same link.
- **Cohort deleted or unpublished:** links stop working; pending orders are not captured.

### Build order

1. **Cohort price and capacity** columns, plus the seat check against the plan.
2. **Payments:** Razorpay orders, checkout, webhook, enrollment on payment.
3. **Email invites:** table, mailer, the Rails join flow (landing page with Open Graph tags, sign-up, checkout, done), status tracking.
4. **Campaign links:** tags, click counts, generated captions and one-tap sharing.

### Open questions

- Does all money go to the platform for now, with Route payouts to teachers later?
- Can a student find and join a public cohort without any link?
- Should a campaign link have its own use limit, or only the seat cap?
