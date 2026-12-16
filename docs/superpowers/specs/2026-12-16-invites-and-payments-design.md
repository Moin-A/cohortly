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
- "Join" opens a small modal on the landing page: the visitor enters an email or phone number
  and verifies it with an OTP, then pays the cohort price. No sign-up page before paying
  (guest checkout). An email invite pre-fills the email.
- Once Razorpay confirms the payment, Cohortly provisions the Student account from the verified
  contact (or attaches to the existing account with that contact) and creates an active
  enrollment, giving access to all of the cohort's resources: chapters, lessons, live sessions
  and the rest.
- A new student gets a one-time "set your password" link and from then on signs in on the
  front-end login page. There is no second sign-in page in Rails.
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
- **Emails don't block requests:** every email and SMS is sent from a background job.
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
| `POST /join/:token/otp` | Sends an OTP to the email or phone (modal step 1). |
| `POST /join/:token/otp/verify` | Checks the code; creates the pending checkout (modal step 2). |
| `POST /join/:token/order` | Checks seats, creates the Razorpay order and a `created` payment; returns what Checkout needs. |
| `GET /join/:token/done` | "You're in" page, or "payment pending" until the webhook lands. |
| `GET /welcome/:token` | One-time link: confirms the account, sets the password, signs in to the front end. |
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
| `contact_type`, `contact` | `email` or `phone`, and the value. |
| `verified_at` | Set when the OTP passes. |
| `source_type`, `source_id` | The invite or campaign link. |
| `token` | Random; kept in a signed cookie so only this browser continues the checkout. |

Not a user. Deleted by the daily cleanup if no payment succeeds (see "Cleanup").

### `otp_codes`

| Column | Notes |
|---|---|
| `contact` | Email or phone. |
| `code_digest` | Hashed, never the code itself. |
| `expires_at`, `attempts` | 10 minutes, 5 attempts. |

### `payments` (one per checkout attempt)

| Column | Notes |
|---|---|
| `pending_checkout_id` | The verified contact it was paid from. |
| `student_id` | Set once the account is provisioned. |
| `cohort_id` | |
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
3. They click **Join** and the modal opens: email or phone → OTP → verified. A pending
   checkout is saved with the verified contact.
4. The modal closes and Razorpay Checkout opens straight away, with the contact pre-filled.
   The server has already checked seats and created the order and a `created` payment.
5. Razorpay sends `payment.captured`. The job marks the payment `paid` and, in one transaction
   with the cohort row locked: finds the Student with that email or phone, or creates one
   (unconfirmed, no password); checks seats again; creates the active enrollment. An invite
   moves to `accepted`.
6. The done page confirms it. A new student gets a one-time "set your password" link by email
   or SMS; an existing student gets "You're in, sign in to see it". Either way they continue in
   the front-end app.

A cohort with price 0 skips the payment: the enrollment is created right after the OTP.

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

### Join flow: guest checkout in Rails

The student path, landing page → join modal → Razorpay → done, is server-rendered Rails, not
the React app (cohortly-ui). It uses guest checkout, the pattern Gumroad, Teachable and Podia
use: verify a contact, take the payment, create the account afterwards. This avoids a second
sign-in page; the front-end login stays the only one.

**Join modal.** A `<dialog>` with a Turbo Frame on the landing page, plus a small Stimulus
controller:

1. "Email or phone" and "Send code". The cohort's price and seats left are shown in the modal.
2. Six OTP boxes in the same modal: auto-submit on the sixth digit, "Resend in 30s", "Change
   email". `autocomplete="one-time-code"` lets phones fill an SMS code in one tap.
3. Once verified, the modal closes and Razorpay Checkout (`checkout.js`) opens with the contact
   pre-filled.

Skipped when the browser already has a verified pending checkout for this cohort, or the
visitor is already signed in on the same domain (the front end's refresh cookie). An email
invite pre-fills the email, so it is one click to send the code.

**After payment.** The enrollment still comes only from the webhook; the done page waits for
it (Turbo Stream or a short refresh). The account is provisioned from the verified contact:

- **New contact:** a Student is created, unconfirmed and with no password, and gets a one-time
  link (`/welcome/:token`, 24 hours, can be re-sent). Opening it confirms the account, sets a
  password and signs them in to the front end by issuing the refresh cookie that
  `Api::SessionsController` sets (or a one-time sign-in token if the apps are on different
  domains). The OTP already proved the contact, so the link is a convenience, not the check.
- **Existing account with that contact:** the enrollment is attached to it, and nobody is
  signed in by checkout; they sign in on the front end as usual and see the new cohort.

**OTP delivery.** Email codes go through the transactional mail provider. Phone codes need an
SMS provider (MSG91 or Twilio) and India's DLT template registration, which takes a few days,
so email OTP can launch first and phone follow.

### Cleanup

A daily job deletes pending checkouts (and their OTP codes) that never got a successful payment
and are older than **2 days**. Not sooner: Razorpay can confirm a payment late, or a retry can
succeed, and deleting the contact too early would leave a paid student unreachable. The
`payments` rows are kept for accounting and Razorpay reconciliation, with the contact removed.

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
- **Wrong contact:** can't happen after OTP; if they typed the wrong one, the code never
  arrives and they use "Change email" before paying.
- **Already enrolled contact:** after OTP, the modal says they already have access instead of
  opening payment.
- **Cohort deleted or unpublished:** links stop working; pending orders are not captured.

### Build order

1. **Cohort price and capacity** columns, plus the seat check against the plan.
2. **Payments:** Razorpay orders, checkout, webhook, enrollment on payment.
3. **Join flow and email invites:** landing page with Open Graph tags, the OTP join modal (email first), pending checkouts and cleanup, account provisioning and the welcome link, invites table, mailer, status tracking.
   Phone OTP follows once the SMS provider and DLT templates are ready.
4. **Campaign links:** tags, click counts, generated captions and one-tap sharing.

### Open questions

- Does all money go to the platform for now, with Route payouts to teachers later?
- Can a student find and join a public cohort without any link?
- Should a campaign link have its own use limit, or only the seat cap?
