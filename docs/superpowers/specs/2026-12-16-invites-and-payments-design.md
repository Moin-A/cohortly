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
- "Join" opens a small modal on the landing page: the visitor enters their email and verifies
  it with an OTP, then pays the cohort price. No sign-up page before paying (guest checkout).
  An email invite pre-fills the email, which can be changed. Phone numbers come later (see
  "OTP delivery").
- Once Razorpay confirms the payment, Cohortly provisions the Student account from the verified
  contact (or attaches to the existing account with that contact) and creates an active
  enrollment, giving access to all of the cohort's resources: chapters, lessons, live sessions
  and the rest.
- After joining, the student lands on the front-end dashboard already signed in, through a
  one-time sign-in link (see "Signing in after joining"). They can set a password later.
- A student who pays for another cohort gets a second enrollment on the same account. One who
  was refunded or cancelled can join the same cohort again.
- The teacher sees each email invite's status (sent / opened / paid) and can resend or
  revoke it, and sees clicks and payments per campaign link.
- The student gets a "you're in" email after paying.
- On Monthly and Yearly the teacher sets the cohort price freely. On Free every cohort is free
  (price 0), so its invites are free invites (see "Paid cohorts need a paid plan").

Out of scope for now: posting directly to Facebook or Instagram for the teacher, SMS and WhatsApp invites, teacher payouts (Razorpay Route), refunds
through the UI, coupons.

## Non-functional requirements

- **Pay once, enrol once:** a payment never creates two enrollments, and a webhook delivered
  twice changes nothing the second time.
- **Trust only the webhook:** the enrollment is created from Razorpay's signed webhook (or a
  server-side payment check), never from the browser's redirect.
- **No overselling:** seats are checked when the order is created and again when the
  enrollment is created, under a lock on the cohort.
- **Never take money for nothing:** payments use Razorpay's manual capture. The money is taken
  only once the server has confirmed the checkout still exists and there is a seat.
- **Unguessable links:** invite and campaign tokens are random (`has_secure_token`).
- **Emails don't block requests:** every email is sent from a background job.
- **Verified before paying:** no payment is taken for a contact that hasn't passed OTP, so a
  paid student can always be reached.
- **OTP abuse limits:** at most 5 codes an hour per contact and per IP; a code expires after
  10 minutes and allows 5 attempts.
- **Little friction:** the whole join step is one modal on the landing page; nobody types
  their contact twice.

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
| `POST /join/:token/otp` | Sends an OTP to the email (modal step 1). |
| `POST /join/:token/otp/verify` | Checks the code; creates the pending checkout (modal step 2). |
| `POST /join/:token/order` | Checks seats, creates the Razorpay order (manual capture) and a `created` payment; returns what Checkout needs. |
| `GET /join/:token/done` | "You're in" page, or "payment pending" until the webhook lands. |
| `POST /api/session/exchange` | Called by the front end's `/welcome?code=` page: trades a one-time code for the refresh cookie. |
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

### `pending_checkouts` (a verified contact on its way to paying)

| Column | Notes |
|---|---|
| `cohort_id` | |
| `contact_type`, `contact` | `email` for now (`phone` later), and the value. |
| `verified_at` | Set when the OTP passes. |
| `source_type`, `source_id` | The invite or campaign link. |
| `token` | Random; kept in a signed cookie so only this browser continues the checkout. |

Also `status`: `pending`, `paying` (a payment is being captured; cleanup leaves it alone) or
`completed`.

Not a user: no account exists until the student has joined. Deleted by the daily cleanup if no
payment succeeds (see "Cleanup").

### `otp_codes`

| Column | Notes |
|---|---|
| `contact` | The email. |
| `code_digest` | Hashed, never the code itself. |
| `expires_at`, `attempts` | 10 minutes, 5 attempts. |

### `payments` (one per checkout attempt)

| Column | Notes |
|---|---|
| `pending_checkout_id` | The verified contact it was paid from. Set to null when cleanup deletes the checkout. |
| `student_id` | Set once the account is provisioned. |
| `cohort_id` | |
| `amount_paise`, `currency` | Copied from the cohort price when the order is created. |
| `status` | `created`, `paid`, `failed`, `refunded`. |
| `razorpay_order_id` | Unique. |
| `razorpay_payment_id` | Unique, set when paid. |
| `source_type`, `source_id` | Polymorphic: the invite or campaign link it came from. |

### `sign_in_codes`

| Column | Notes |
|---|---|
| `user_id` | |
| `code_digest` | Hashed, never the code itself. |
| `expires_at`, `used_at` | Works once. 1 minute for a redirect, 24 hours in the "you're in" email. |

### `enrollments` (exists)

Add `payment_id` (nullable; free cohorts have none). Everything else stays: an active
enrollment is what gives access (`Cohort#enrolled?`, `Cohort.visible_to`).

### `cohorts` (exists)

Needs `price_paise`, `currency` and `capacity` (seats, within the plan's `seat_count`).

## Deep dive

### Student flow

1. The student opens `/join/:token`. The token is looked up in invites, then campaign links;
   an invite moves to `opened`, a campaign link's `clicks_count` goes up.
2. They click **Join** and the modal opens: email → OTP → verified.
3. The verified email is looked up before any payment (see "Who can join"). If they can join, a
   pending checkout is saved with it.
4. The modal closes and Razorpay Checkout opens straight away, with the contact pre-filled.
   The server has already checked seats and created the order and a `created` payment.
5. Razorpay sends `payment.authorized`. The job locks the pending checkout and the cohort,
   checks that the checkout still exists and a seat is free, and marks the checkout `paying`.
   If either check fails it doesn't capture, and Razorpay refunds the payment by itself.
6. It captures the payment. Once captured (from the API's answer, or the `payment.captured`
   webhook if that is lost), in one transaction it marks the payment `paid`, finds or creates
   the Student with that email, and creates the enrollment or makes the old one active again.
   An invite moves to `accepted`.
7. The done page signs them in to the front end (see "Signing in after joining").

A cohort with price 0 skips the payment: the enrollment is created right after the OTP.

### Who can join

Checked after the OTP and before payment, so nobody pays and then can't get in:

| The email belongs to | Result |
|---|---|
| Nobody | Continue; the Student is created after joining. |
| A Student with an active enrollment in this cohort | Refused: "You're already in this cohort." |
| A Student with a refunded or cancelled one | Continue; the same enrollment becomes active again (they're unique per cohort and student). |
| A Student not in this cohort | Continue. |
| A Teacher | Refused: use another email. Roles are fixed at sign-up, and only Students can enrol. |

### Idempotency

Webhook events are stored with Razorpay's event id (unique) and processed once. The payment
row is unique on `razorpay_order_id`, and enrollments are already unique on
(`cohort_id`, `student_id`), so a repeated event or a double click can't create a second
enrollment.

### Paid cohorts need a paid plan

`paid_cohorts` is a yes/no limit on `plans`, copied onto `subscriptions` like the others: false
on Free, true on Monthly and Yearly.
It's checked when a price is set: a price above 0 is refused with "Your plan only allows free
cohorts. Upgrade to charge for them." The form shows the price field locked, with an upgrade hint.

A teacher can't go from a paid plan back to Free, so a Free teacher never has a priced cohort.
When a paid plan ends, their cohorts are locked and take no new students (see "Locked cohorts" in
the subscription plans design). The join page checks this before sending a code, and again
before payment.

### Seats

Seats left = cohort `capacity` − active enrollments − checkouts being paid (`paying`). If the
last seat is taken between order and payment, the payment isn't captured: Razorpay refunds it,
and the student is told the cohort is full.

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

### Join flow: guest checkout in Rails

The student path, landing page → join modal → Razorpay → done, is server-rendered Rails, not
the React app (cohortly-ui). It uses guest checkout, the pattern Gumroad, Teachable and Podia
use: verify a contact, take the payment, create the account afterwards. This avoids a second
sign-in page; the front-end login stays the only one.

**Join modal.** A `<dialog>` with a Turbo Frame on the landing page, plus a small Stimulus
controller:

1. "Email" and "Send code". The cohort's price and seats left are shown in the modal.
2. Six OTP boxes in the same modal: auto-submit on the sixth digit, "Resend in 30s", "Change
   email". `autocomplete="one-time-code"` lets phones suggest the code.
3. Once verified, the modal closes and Razorpay Checkout (`checkout.js`) opens with the contact
   pre-filled.

Skipped when the browser already has a verified pending checkout for this cohort. Someone signed
in to the front end still verifies by code: that cookie belongs to `app.cohortly.co.in`, and
these pages are on `www.cohortly.co.in`, so Rails can't see it here.

**After payment.** The enrollment still comes only from the webhook or the capture's answer; the
done page waits for it (Turbo Stream or a short refresh).

**Signing in after joining.** The refresh cookie only works on the site that set it, so Rails
can't sign the student in to the front end directly. It hands over a one-time code:

1. The done page creates a sign-in code and redirects to `app.cohortly.co.in/welcome?code=...`.
2. React sends the code to `POST /api/session/exchange`, which goes through the front end's own
   `/api` proxy.
3. Rails checks the code, marks it used, and answers like a sign-in: access token and refresh
   cookie, now set for `app.cohortly.co.in`.
4. React opens the dashboard.

This works for new and existing students, since the OTP has just proved they own the email. Only
the browser holding the pending checkout's signed cookie gets a code. If they close the tab
first, the link in the "you're in" email does the same for 24 hours. A new student has no
password until they set one.

**OTP delivery.** Email codes go through the transactional mail provider. Phone codes come
later: every account needs an email today, `users` has no phone column, and they need an
SMS provider (MSG91 or Twilio) and India's DLT template registration, which takes a few days.

### Cleanup

A daily job deletes pending checkouts (and their OTP codes) that never got a successful payment
and are older than **7 days**. Razorpay can report a late bank approval 3 to 5 days after the
attempt, so a week keeps the checkout until nothing more can arrive. The `payments` rows are kept
for accounting and Razorpay reconciliation, with the contact removed. No user is ever deleted:
accounts are only created after joining.

**Cleanup and payment at the same moment.** Both lock the pending checkout's row first, so only
one wins:

- **Payment first:** the checkout becomes `paying`, and cleanup skips it.
- **Cleanup first:** the checkout is gone, so the payment is never captured and Razorpay refunds
  it. It can't fail outright, as the bank has already approved it; the student may see the money
  leave and come back (5-7 working days).

Checkout's own timeout (15 minutes) closes the payment window long before any of this.

### Campaign post

The invite link is really a **cohort landing page**; email invites and campaigns are two ways
of sending people to it. A campaign link carries only its tag (e.g. `facebook-dec`), not
anything about who clicked: Facebook and other apps don't pass that on. Clicks and payments are
counted per tag; who paid is known from the verified contact.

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
- **Payment fails:** the payment is `failed`; they can try again from the same link without a
  new OTP while the pending checkout lives.
- **Capture fails or its answer is lost:** the checkout stays `paying`; a job asks Razorpay for
  the payment's status and finishes or releases it.
- **Wrong contact:** can't happen after OTP; if they typed the wrong one, the code never
  arrives and they use "Change email" before paying.
- **Already enrolled, or a teacher's email:** refused in the modal before payment opens.
- **Cohort deleted or unpublished:** links stop working; pending orders are not captured.

### Build order

1. **Price and seats:** `price_paise`, `currency` and `capacity` on cohorts, the seat check
   and the free-cohorts-only rule against the plan, and the form's "Pricing & Seats" step.
2. **Invites and joining free cohorts:** invites table, invite email, landing page with Open
   Graph tags, the OTP modal, account and enrollment, and signing in to the front end. Needs an
   email provider before it goes live.
3. **Payments:** Razorpay orders with manual capture, the webhook, cleanup, and "you're in"
   for paid cohorts. Needs Razorpay test keys.
4. **Campaign links:** tags, click counts, generated captions and one-tap sharing.

### Open questions

- Does manual capture work with UPI? Razorpay's docs only rule out bank transfers; check in test
  mode before step 3.
- Does all money go to the platform for now, with Route payouts to teachers later?
- Can a student find and join a public cohort without any link?
- Should a campaign link have its own use limit, or only the seat cap?
