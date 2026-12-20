# SaaS Operations (platform admin)

The platform operator surface runs inbox2 as a SaaS. An operator manages every organization and user from one place.
The operator suspends and wipes organizations, sets plans and limits, offboards users and starts password resets.

It is separate from the tenant admin surface (`AdminController`, `AdminUsersController`).
There, org owners and admins manage their own domains.
The operator surface acts across tenants and takes no inbox2 login.

**The old operator API is retired (2026-12-20).** `/api/v1/saas`, its controllers, the `AdminCredential` model
and the `ui/admin-cli` terminal client are deleted. No route answers under `/api/v1/saas`.
The `operator` role is still listed in `.pl.yaml` as a leftover. It serves nothing the `api` role does not.
The one operator surface is the signed admin surface below.

## The Pushleft Admin page

The operator back office is the **Admin page of the Pushleft console**. The `api` role serves it
under `/_pushleft/admin` (`admin: { role: api }` in `.pl.yaml`). One controller implements it:
`PushleftAdminController`, with its spec in `api/spec/requests/pushleft_admin_spec.rb`.
The protocol is Pushleft's App admin, version 1.

- **Who gets in.** A person signed in to Pushleft as Owner or Admin of the organization. Pushleft
  signs each request for that one request (ES256). The method, the path with its query string and
  the SHA-256 of the body are claims. The token lives 60 seconds. The controller verifies all of it
  against `PUSHLEFT_ADMIN_JWKS` and `PUSHLEFT_ADMIN_AUDIENCE`. Without both values every path under
  the prefix answers 404. The app holds no secret.
- **What applies on the path.** Nothing of the app's own: no session, cookie, API key,
  organization scope or rate limit (safelisted in `config/initializers/rack_attack.rb`).
- **What it reads.** Lists and single records of users, organizations, memberships, domains, plans
  and the waitlist, plus an overview of the dashboard counts (`Saas::DashboardMetrics`).
  An organization shows usage as counts and bytes.
- **What it writes.** Organization name, mailbox limit and disk quota as fields. Suspend,
  Unsuspend, Set plan and Wipe on an organization. Reset password, Reset second factor, Disable,
  Enable and Offboard on a user. Remove on a membership. Invite on a waitlist signup.
- **What it cannot do.** It has no resource for conversations, messages, attachments or Disk files, so it
  cannot read mail. It has no impersonation and starts no session for a user. Reset links and
  invitation links are mailed to the person and never returned to the operator. It cannot create
  an organization or add a member.
- **Audit.** Each write is a `SaasAuditLog` row. The person's Pushleft email is
  `metadata.operator` and the request id is `metadata.request_id`. A second-factor reset also
  writes a `SecurityEvent`.
- **Last sign-in.** `users.last_sign_in_at` is set when a session is created
  (`ApplicationController#create_session_for`). The users list sorts on it.

## Auth model: a signed request

There is no bearer or user auth on this surface, and no client certificate. `PushleftAdminController#verified_claims`
accepts a request only when all of these hold:

1. The token header names ES256.
2. The signature verifies with the key that `kid` names in `PUSHLEFT_ADMIN_JWKS`.
3. `iss` is Pushleft and `aud` equals `PUSHLEFT_ADMIN_AUDIENCE`.
4. `exp` is not past and `iat` is not ahead, with at most 30 seconds of clock difference.
5. The method and path claims match this request.
6. The body claim is the SHA-256 of the bytes received.

A malformed key set refuses every request. There is no replay memory inside the 60 seconds of one token.

## Audit trail
Every write stores a `SaasAuditLog` (`sal_…`) with the action (constants on the model), the target's
public key and type, and a JSON metadata blob. It is separate from the org-scoped `audit_logs`.
It stores the target by key, so the row survives a hard wipe.
The model has no code that edits or deletes a row. The database does not enforce append-only.
The `admin_credential_id` column is a leftover and is always nil.

## Endpoints

All under `/_pushleft/admin`. The JSON shapes are the protocol's own. Ids are public keys (`usr_…`, `org_…`).

| Method & path | Purpose |
|---|---|
| `GET /schema` | The resources, fields and actions the console may show |
| `GET /overview` | Dashboard counts as tiles |
| `GET /:resource` | List with search, filter, sort and paging |
| `GET /:resource/:id` | One record |
| `PATCH /:resource/:id` | Organization only: name, mailbox limit, disk quota |
| `POST /:resource/:id/actions/:action_name` | One of the actions listed above |

Resources: `users`, `organizations`, `memberships`, `domains`, `plans`, `waitlist`.
Any other path under the prefix answers 404, and only to a valid token.

Reused services: `UserOffboarder`, `SessionRevoker`, `PasswordResetService`, `WaitlistMailerService`.

## Per-org plan & mailbox model

Billing was historically **per owner-user** (`Subscription belongs_to :user`). We
added a **per-org override**:

- `organizations.plan_id` — optional override. `Organization#effective_plan` =
  `plan || owner.subscription.plan || Plan.free`. The three former owner-plan call
  sites now read the org's effective plan: `members_controller`,
  `inbound_mail_processor` (spam-filter gate), `nats_subscriber` (inbound size).
- `organizations.mailbox_limit` — optional cap (a "mailbox" = an active
  membership). Presets in `Organization::MAILBOX_LIMIT_PRESETS`
  (`single`=1, `team`=5, `unlimited`=`Plan::UNLIMITED`).

**Enforcement precedence:** an explicit `mailbox_limit` override **supersedes**
plan gating and is enforced on every membership-creating path —
`members#invite`, `members#invite_mx` and `admin_users#assign`
(`Organization#mailbox_override_reached?`). With no override, the legacy
free-plan rule stands (Free = 1 collaborator, any paid plan = unlimited).

## Email (password reset)

Reset mail goes through **Messy** (`https://api.messy.sh`, the fixed default;
override with `MESSY_API_URL`). `MessyClient` is a stdlib `net/http` client for email only.
`PasswordResetService` enqueues `PasswordResetJob` with the user id. The job makes the token
(`User#generate_reset_token!`) and triggers the `password.reset` template with
`{ name, reset_url, token }`. The database keeps only a digest of the token, and the link works for one hour.
The same service backs the public `POST /auth/password/reset-request`.

> The `password.reset` template + its variables must exist on the Messy account
> the API key belongs to.

## Waitlist (invite-only signups)

Pre-launch, direct signups are gated behind a waitlist. The public, unauthenticated
form (`POST /api/v1/waitlist`, web `/waitlist`) captures a prospect — name, company,
email, industry + note, which email services (Gmail count, Office 365, free-form
others), and social business accounts. It is **bot-gated by Cloudflare Turnstile**
(`TurnstileVerifier`, a no-op when `TURNSTILE_SECRET` is unset) and **deduped on
email without leaking existence**: input is validated independently of existence and
the response is always `202` whether the email is new or already present (mirrors the
`reset_password_request` enumeration guard). A new signup enqueues an on-brand
notification email to `WAITLIST_NOTIFY_EMAIL`.

Operators browse and invite from the Waitlist resource of the Admin page. The Invite action calls
`WaitlistSignup#generate_invite_token!` (status → `invited`) and audits
`SaasAuditLog::ACTION_WAITLIST_INVITE`. It mails a link to `{WEB_APP_URL}/signup?invite=<token>`.
The server stores only a digest of the token. The invitation ends after 14 days.

Both emails are **raw on-brand HTML** rendered from in-repo ERB
(`app/views/waitlist_mailer/{admin_notification,invite}.html.erb`) and sent via
`MessyClient#send_message` (`WaitlistMailerService`) — so unlike `password.reset`,
the design lives in the repo, not on the Messy account.

Signup gating lives in `auth#signup`: when `INVITE_ENABLED`, a valid outstanding
invite token is required (email/display name taken from the waitlist row), and
redeeming it flips the row to `registered` + links the new `User`. Flip
`INVITE_ENABLED` off for the open prod rollout.

## Environment variables

| Var | Purpose |
|---|---|
| `TRUSTED_PROXIES` | CIDR list of ingress/edge hops so `remote_ip` is the real client |
| `PUSHLEFT_ADMIN_JWKS` | Public keys (a JSON Web Key Set) that verify the Pushleft Admin page's requests. Set by Pushleft on the `api` role; unset = `/_pushleft/admin` answers 404 |
| `PUSHLEFT_ADMIN_AUDIENCE` | The `aud` those requests must carry (`<organization id>/inbox2/<environment>`). Set by Pushleft |
| `MESSY_API_KEY` | Messy transactional-email API key (secret_env) — the only required Messy var |
| `MESSY_API_URL` | Optional override; defaults to the fixed `https://api.messy.sh` |
| `WEB_APP_URL` | Base for the reset + invite links in the email |
| `INVITE_ENABLED` | Gate `auth#signup` to invite-only (default off) |
| `TURNSTILE_SECRET` | Cloudflare Turnstile server-verify secret (waitlist form); unset = no bot check |
| `TURNSTILE_SITE_KEY` | Turnstile site key, served to the SPA via `GET /waitlist/config` |
| `WAITLIST_NOTIFY_EMAIL` | Recipient of new-signup notifications (set in `.pl.yaml`) |

## Admin CLI

Removed on 2026-12-20 with `/api/v1/saas`. `ui/admin-cli/` is no longer in the repository.
