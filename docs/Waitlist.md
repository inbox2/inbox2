# Waitlist & invite-only signups

Pre-launch, direct self-serve signup is **blocked behind an invite-only waitlist**.
Prospects fill a public form; an operator invites them from the SaaS surface; the
invite email links them to a normal account-creation screen. The whole gate is a
single env flag (`INVITE_ENABLED`) so it flips off for the open prod rollout.

This doc covers the feature surface and — primarily — the **deployment / ops runbook**
(env vars, Cloudflare Turnstile, Terraform wiring, the prod apply procedure, and the
DB-table step). Operator-API detail also lives in [SaaS.md](SaaS.md).

---

## How it works

```
  mail.inbox2.com/waitlist ──POST /api/v1/waitlist──▶ WaitlistSignup (pending)
        (Turnstile-gated)                                    │
                                                             ├─▶ notify email → WAITLIST_NOTIFY_EMAIL
                                                             ▼
  admin-cli (press w) / SaaS API ──POST …/invite──▶ token + status=invited
                                                             │
                                                             ├─▶ invite email → prospect
                                                             ▼
  mail.inbox2.com/signup?invite=<token> ──POST /auth/signup (INVITE_ENABLED)──▶ User
                                                             ▼
                                                  WaitlistSignup → registered (linked)
```

- **Public form** — `POST /api/v1/waitlist` (no auth). Captures name, company, email,
  industry + note, which email services (Gmail count, Office 365, free-form others),
  and social business accounts. **Cloudflare Turnstile** bot-gate (`TurnstileVerifier`,
  a no-op when `TURNSTILE_SECRET` is unset). **Deduped on email without leaking
  existence** — input is validated independently of existence and the response is
  always `202`, new or not (same enumeration guard as `auth#reset_password_request`).
- **Signup gate** — `auth#signup`: when `INVITE_ENABLED`, a valid outstanding invite
  token is required; the account's email/display name come from the waitlist row, and
  redeeming the token flips the row to `registered` + links the `User`. With
  `INVITE_ENABLED` off, signup is open (today's behavior).
- **Operator** — SaaS `/waitlist_signups` (index/show/invite) and the admin-cli
  **Waitlist** screen (`w` to open, `i` to invite). Invite mints a single-use token,
  audits `SaasAuditLog::ACTION_WAITLIST_INVITE`, and sends the invite email.
- **Emails** — both the admin notification and the invite are **raw on-brand HTML
  rendered from in-repo ERB** (`app/views/waitlist_mailer/{admin_notification,invite}.html.erb`)
  and sent via `MessyClient#send_message` (`WaitlistMailerService`). Unlike
  `password.reset`, the design lives in the repo, not on the Messy account.

### Endpoints

| Method & path | Auth | Purpose |
|---|---|---|
| `POST /api/v1/waitlist` | public | Submit the form (Turnstile-gated; always `202`) |
| `GET /api/v1/waitlist/config` | public | `{ invite_enabled, turnstile_site_key }` for the SPA |
| `GET /api/v1/waitlist/invite?token=` | public | Prefill (`{ email, name }`) for the account-creation screen |
| `GET /api/v1/saas/waitlist_signups?q=` | mTLS | List/search prospects |
| `GET /api/v1/saas/waitlist_signups/:id` | mTLS | Show one + everything submitted |
| `POST /api/v1/saas/waitlist_signups/:id/invite` | mTLS | Mint token + send invite (re-invitable) |

### Source map

| Concern | Path |
|---|---|
| Model (status lifecycle, token, dedupe, `invite_only?`) | `api/app/models/waitlist_signup.rb` |
| Public endpoints | `api/app/controllers/api/v1/waitlist_controller.rb` |
| Signup gate | `api/app/controllers/api/v1/auth_controller.rb#signup` |
| SaaS operator endpoints | `api/app/controllers/api/v1/saas/waitlist_signups_controller.rb` |
| Turnstile verify | `api/app/services/turnstile_verifier.rb` |
| Email compose/send | `api/app/services/waitlist_mailer_service.rb` + `api/app/views/waitlist_mailer/*` |
| Web form + primitives | `ui/web/src/pages/auth/WaitlistPage.jsx`, `components/management/{MgmtSelect,MgmtStepper}.jsx` |
| Web signup gate | `ui/web/src/pages/auth/SignupPage.jsx` |
| admin-cli | `ui/admin-cli/inbox2_saas/{screens.py,api.py}` (Waitlist screen) |

---

## Environment variables

| Var | Where | Purpose | Default |
|---|---|---|---|
| `INVITE_ENABLED` | `.pl.yaml` `env:` | Gate `auth#signup` to invite-only | `true` |
| `TURNSTILE_SITE_KEY` | **secret**, written by Pushleft (`turnstile:` in `.pl.yaml`) | Public Turnstile key, served via `/waitlist/config` | `""` = no challenge |
| `TURNSTILE_SECRET` | **secret**, written by Pushleft (`turnstile:` in `.pl.yaml`) | Turnstile server-verify secret | unset = no challenge |
| `WAITLIST_NOTIFY_EMAIL` | `.pl.yaml` `env:` | New-signup notification recipient | `waseem@sadiq.nl` |
| `WEB_APP_URL` | `.pl.yaml` `env:` (reused) | Base for the invite link (`…/signup?invite=`) | `https://app.inbox2.com` |
| `MESSY_API_KEY` | **secret** (reused) | Messy transactional-email key (already set for password reset) | — |

Pushleft makes the widget (its domains: the environment's custom domains plus `inbox2.com` and
`mail.inbox2.com`) and writes both keys. Both are unset
→ the form works with **no** bot challenge (graceful), so dev needs nothing.

---

## Cloudflare Turnstile setup

Pushleft makes the prod widget from the `turnstile:` block in `.pl.yaml` and writes
both keys as secrets. The widget is bound to its hostnames, so a key pair only validates
challenges served from the listed domains. To test the form locally, make a widget by hand
in the Cloudflare dashboard (**Turnstile → Add widget**, hostname `localhost`, mode
Managed) and put its keys in `api/.env`.

---

## Prod deployment

Prod is the Pushleft project `inbox2` (`api.inbox2.com` is the `api` role;
`mail.inbox2.com` web on Cloudflare Pages). See [Deployment.md](Deployment.md).

- `INVITE_ENABLED` and `WAITLIST_NOTIFY_EMAIL` are plain env in `.pl.yaml` `env:`.
- `TURNSTILE_SITE_KEY` and `TURNSTILE_SECRET` are written by Pushleft from the
  `turnstile:` block in `.pl.yaml`.
- The `waitlist_signups` table comes from the migrations, which the `release`
  role runs (`rails db:prepare`) before each rollout.

### Verify

```sh
curl -s https://api.inbox2.com/api/v1/waitlist/config
# → {"invite_enabled":true,"turnstile_site_key":"0x4AAAA…"}

curl -s -o /dev/null -w "%{http_code}\n" -X POST https://api.inbox2.com/api/v1/auth/signup \
  -d username=x -d password=password123
# → 422  (Signups are invite-only)

curl -s -o /dev/null -w "%{http_code}\n" -X POST https://api.inbox2.com/api/v1/waitlist \
  -d name=x -d email=x@example.com
# → 422  (Verification failed — Turnstile rejects a tokenless submit)
```

---

## Operations

**Invite a prospect** — `ui/admin-cli` (`inbox2-saas`), press `w` → select → `i`. Or
`POST /api/v1/saas/waitlist_signups/<key>/invite`. Re-inviting re-sends a fresh link.

**Go open (lift invite-only)** — set `INVITE_ENABLED: "false"` in `.pl.yaml` and push. `/auth/signup` immediately accepts again and the web `/signup` shows the normal
form (it reads `/waitlist/config` on load).

**Rotate / disable Turnstile** — set `TURNSTILE_SITE_KEY` + `TURNSTILE_SECRET` with
`pl --org inbox2 secrets set NAME --production`. Clearing both disables the challenge without code changes.

**Funnel** — the marketing landing page (`website/index.html`) CTAs point to
`mail.inbox2.com/waitlist`; the web `/signup` route self-gates via `/waitlist/config`.

> See [project memory `project_prod_tf_envvar_apply`] for the image-pin trap and the
> targeted-apply recipe, and [SaaS.md](SaaS.md) for the operator-API auth model.
