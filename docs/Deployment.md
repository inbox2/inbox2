# Deployment

How inbox2 gets to the cloud. There is **one environment: production.** Since
November 2026 it runs on **Pushleft** (our own platform, `~/Development/pushleft`,
migration in its `docs/robot-migration-plan.md`, phase 3). The Rancher "empire"
cluster (`rancher.erip.me`) is **dead**: no kubectl, no kubeconfig, no Terraform
apply against it; its Terraform was deleted on 2026-12-09. GitHub Actions deploys every push to `main`
with `pl up --production` and publishes the web app to Cloudflare Pages.

## Topology

| Thing | Value |
|---|---|
| Platform | Pushleft production, project `inbox2`, region `fsn1` (`.pl.yaml` at the repo root) |
| Image | one image for every role, `deploy/pushleft/Dockerfile`, built and scanned by Pushleft |
| Database | Pushleft managed PostgreSQL, database `inbox2` (`data.postgres` in `.pl.yaml`) |
| Public API host | `https://api.inbox2.com` + `visit.inbox2.com` (the `api` role's route, Cloudflare-proxied) |
| Mail host | `mx.inbox2.com` = failover IP `138.201.227.97` (PTR `mx.inbox2.com`), TCP 25 → the `mail` role |
| Public web host | `https://mail.inbox2.com` (Cloudflare Pages — see below) |
| Git remote / CI | github.com/inbox2/inbox2 (public), GitHub Actions (`.github/workflows/`) |

Roles in `.pl.yaml` (each runs its command through `deploy/pushleft/run`, which
exports secrets from `/run/secrets/*` and maps Pushleft's `PG*` and
`PUSHLEFT_ROLE_<ROLE>_HOST` variables onto inbox2's own names):

| Role | Kind | Command | Notes |
|---|---|---|---|
| `release` | release | create Solid schemas, `rails db:prepare` | runs before each rollout: **migrations run here** |
| `api` | web | `puma` | port 4000, `/up`, no volume, so deploys roll with no downtime; desktop releases are in a Pushleft bucket (docs/Desktop-Release.md) |
| `worker` | worker | `rake solid_queue:start` | background jobs + recurring schedule |
| `nats-subscriber` | worker | `ruby lib/nats_subscriber.rb` | inbound-mail consumer + MX domain-lookup responder |
| `nats` | private | `nats-server --js` | JetStream on a 20 GiB volume (the streams reserve ~12.3 GB) |
| `rspamd` | private | `inbox2-rspamd` (unbound + `rspamd -f`) | spam scoring; bayes on the managed Valkey, DNS through its own unbound (Spamhaus/DNSWL refuse shared resolvers) |
| `mail` | worker | `mx` + `smtp` | inbound SMTP (public 25 → 2525) and the outbound sender, from `138.201.227.97` |

Roles reach each other by private name (`<role>.inbox2.internal`). Mail
attachments live in a Pushleft bucket (`pl storage`, `S3_*` env; the garage
role was dropped 2026-11-17). Disk files live in Cloudflare R2 (`DISK_S3_*`).

## CI auto-deploy

> **Every push to `main` deploys prod once its tests pass.** There is no path
> filter — even a docs-only commit on `main` redeploys.

The Pushleft CI standard (pushleft `docs/ci-pipelines.md`, 2026-11-27).
`.github/workflows/ci.yml`, on every push:

1. **test:rust**, **test:frontend**, **test:backend** — the fast tests (cargo
   test of the desktop engine, lint + vitest, rspec). The full suite (rspec,
   vitest, pytest, the Disk e2e) runs nightly in the Pushleft `tests` schedule.
2. **build:production** (main) — `ci/install-pl.sh` installs the newest signed
   `pl`, then `pl up --production --hold` runs next to the tests: Pushleft
   uploads the checkout (minus `.plignore`), builds `deploy/pushleft/Dockerfile`,
   scans the image and holds the release. The live release keeps serving.
3. **deploy:production** (main) — needs build:production and every test:* job,
   then `pl release --production --commit $GITHUB_SHA`: the `release` role runs,
   then every role rolls. A failed test leaves the build held (expires in 24 h).
   A newer push cancels the older run and its held build.

`.github/workflows/site.yml`: **deploy:site** — the web app and marketing site
to Cloudflare Pages (see Frontend below); the website only when `website/`
changed.

The other workflows: `desktop.yml`
(desktop release on every push, docs/Desktop-Release.md), `ios.yml` (TestFlight),
`android.yml` (Firebase App Distribution), `cli-release.yml`. Pushleft also scans the deployed
source and image (`SECURITY.md`, "Automated scanning").

`.github/workflows/security.yml` runs on every push to `main` and on every pull request.
It is a separate workflow, so it never holds the deploy in `ci.yml`. Its five jobs:

| Job | Scope | Tools | Fails on |
|---|---|---|---|
| **scan:ruby** | `api/` | bundler-audit, Brakeman | High and Critical advisories; High-confidence warnings |
| **scan:js** | `ui/web` | `yarn audit` | high and critical |
| **scan:rust** | `ui/desktop/Cargo.lock` | `cargo audit` | every vulnerability |
| **scan:go** | `mta/` | govulncheck | every called vulnerability |
| **scan:secrets** | the pushed range | gitleaks (`.github/gitleaks.toml`) | every finding |

An accepted finding gets one row in `.github/security-exceptions.md`: an id, the reason and an expiry date.
Change that file and the tool's ignore file in the same commit.

Pushleft has no stored token. A job with `id-token: write` and `PUSHLEFT_ORG=inbox2`
trades its GitHub ID token for a one-hour Pushleft token (build:production,
deploy:production, the site deploy, desktop publish). The organization trusts
`inbox2/inbox2` on `main` as admin: `pl --org inbox2 ci trust list`.

Secrets (Settings → Secrets and variables → Actions, repository secrets):

| Variable | Content |
|---|---|
| `CLOUDFLARE_API_TOKEN` | token with **Pages:Edit** on the inbox2 account (Pages deploy) |
| `CLOUDFLARE_ACCOUNT_ID` | Cloudflare account id owning the Pages projects |
| `TAURI_SIGNING_PRIVATE_KEY`, `TAURI_SIGNING_PRIVATE_KEY_PASSWORD` | desktop updater key |
| `APPLE_CERTIFICATE`, `APPLE_CERTIFICATE_PASSWORD` | Developer ID Application identity (.p12, base64) |
| `IOS_SIGNING_P12`, `IOS_SIGNING_P12_PASSWORD` | Apple Development + Distribution identities (.p12, base64) |
| `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` | App Store Connect API key (notarization, provisioning, TestFlight upload) |
| `ANDROID_KEYSTORE_B64`, `ANDROID_KEYSTORE_PASSWORD` | Android upload key (alias `upload`) |
| `FIREBASE_SERVICE_ACCOUNT_JSON`, `FIREBASE_ANDROID_APP_ID` | Firebase App Distribution |

### No demo data in prod

1. The `release` role runs `db:prepare` only — create + migrate, **never seed**.
2. `api/db/seeds.rb` seeds Plan config and then **stops** when
   `RAILS_ENV=production`, unless `ALLOW_DEMO_SEED=1`.

Do not run `db:seed` against prod.

## Operating prod (`pl`)

`pl login` once (personal token; `pl exec`, `pl cp` and `pl tunnel` need the
Admin role). From the repo root:

```sh
pl logs --production                                  # service logs, last day
pl logs --production --role api --since 2026-11-16T06:30:00Z --until 2026-11-16T06:41:00Z  # a time window
pl storage ls|cp|rm <bucket>[:<key>] --production     # files in a bucket (desktop releases)
pl exec api --production -- bin/rails console
pl exec api --production                               # a shell
pl cp ./file api:/rails/tmp --production               # copy into a running role
pl db connect <database id>                            # psql to the managed database
pl secrets set NAME --production < file                # a secret (write-only)
pl volume ...                                          # volume usage / resize
pl up --production                                     # what CI runs
```

Restarting after an out-of-band `ALTER` (Rails caches the column list per
process): redeploy with `pl up --production` (or push to `main`).

Config: plain env lives in `.pl.yaml` (`env:` and per-role `env:`); secrets are
listed per role under `secrets:` and set with `pl secrets set`. A change to
either ships with the next `pl up`.

Server switches, read by Rails. Each is off when unset, and none is set in `.pl.yaml` today:

| Variable | Feature it turns on |
|---|---|
| `APP_OAUTH_ENABLED` | The App-OAuth broker (docs/App-OAuth.md). Off: every broker and app-registration route answers 404. |
| `MAIL_IMPORT_GOOGLE_ENABLED` | The server-side Gmail import (`MailImport`). |
| `DISK_IMPORT_GOOGLE_ENABLED` | The Google Drive source of the Disk importer (`Disk::ImportSource`). |

`GmailPushVerifier` checks `GMAIL_PUBSUB_VERIFICATION_TOKEN` and `GMAIL_PUBSUB_SERVICE_ACCOUNT`, each when it is set.
Production needs at least one of them. With both unset every Gmail push is refused.
`.pl.yaml` lists the token and does not list `GMAIL_PUBSUB_SERVICE_ACCOUNT`. The OIDC check starts only after the secret is set and its name is added to `.pl.yaml`.

`.pl.yaml` still holds an `operator` role, a leftover of the retired `/api/v1/saas` plane.
It serves nothing the `api` role does not, and it goes with the next deploy change.

## Frontend — Cloudflare Pages (`mail.inbox2.com`)

The web app (`ui/web`) is a static SPA (Vite + React, no SSR), served by
**Cloudflare Pages**, not Pushleft. Auth is token-based (no cookies), so it
talks to the API **cross-origin** (`mail.inbox2.com` → `api.inbox2.com`) cleanly.

- **Build:** `yarn install --ignore-scripts && yarn build:pages`, output `dist`,
  `NODE_VERSION=22`. `build:pages` = `vite build --mode pages`, loading
  `ui/web/env.pages` (`VITE_API_ORIGIN=https://api.inbox2.com`; `build:pages` copies it to `.env.pages`, because Pushleft leaves `.env` files out of an upload). `--ignore-scripts`
  sidesteps the known `sharp` postinstall failure. The default `yarn build` (Tauri
  desktop bundle) is unchanged and stays same-origin.
- **Cross-origin wiring:** `ui/web/src/lib/apiOrigin.js` centralizes the origin;
  `api.js` / `oauthProvider.js` / `cable.js` read it. When `VITE_API_ORIGIN` is
  unset (dev / desktop) requests stay relative (`/api/v1`, `${host}/cable`).
- **API side (`.pl.yaml` `env:`):** `FRONTEND_URL` (CORS), `CABLE_ALLOWED_ORIGINS`
  (ActionCable `wss://api.inbox2.com/cable`), `WEBAUTHN_ORIGIN` include
  `https://mail.inbox2.com`.
- **SPA routing:** `ui/web/public/_redirects` (`/*  /index.html  200`).
- No client-side AI runs on the web (Tauri-only), so no COOP/COEP headers needed.

**Deploy is through Pushleft**: the `web` role of the root `.pl.yaml` has
`pages:` and its own image (`ui/web/Dockerfile.pages`: `yarn build:pages`, the
built app in `/site`, the Pages Function in `/app/functions`). Each production
release runs `wrangler pages deploy` once from that image, to the Pages project
`inbox2`. CI copies the Pages token into the Pushleft secret
`CLOUDFLARE_API_TOKEN` after the build. When wrangler fails, the release fails
and the live app stays.

The marketing site (`website/`, inbox2.com, Pages project `inbox2-marketing`)
deploys through Pushleft instead: project `inbox2-site`, manifest
`website/.pl.yaml`, image `website/Dockerfile`. The `site.yml` job runs
`pl up --production --hold --path website`, copies the Pages token into the
Pushleft secret `CLOUDFLARE_API_TOKEN`, then `pl release`; the release runs
`wrangler pages deploy` from the image. The manifest also holds the
`www.inbox2.com` → `inbox2.com` redirect (`pl domain redirects`).

> **One-time, in the Cloudflare dashboard/API:** attach the custom domain
> `mail.inbox2.com` to the `inbox2` Pages project (Wrangler deploys content but
> doesn't bind the domain). After that, every push to `main` redeploys the web app.

## Secrets policy

The repo is headed for open source — **no credentials in git, ever**.

| Secret | Lives at |
|---|---|
| App secrets (master key, OAuth, APNs/FCM, DKIM, S3/R2 keys, Web Bot Auth, …) | Pushleft secrets of production (`pl secrets set`), listed in `.pl.yaml` |
| CI tokens and signing keys | GitHub Actions repository secrets (table above) |
| Cloudflare API token | the CI secret + `deploy/dns/.envrc` in the private inbox2/internal repo |
| Rails master key | `api/config/master.key` (gitignored, Rails default) |
| Dev OAuth / push secrets | `api/.env` (gitignored, never tracked) |

Pushleft secret values are write-only: nothing prints one back, so keep the
source files local.

## DNS

`deploy/dns` (Cloudflare Terraform, token in `deploy/dns/.envrc`) manages the
inbox2.com service records: `mx.inbox2.com` (DNS-only A → `138.201.227.97`, the
`mail` role; the MX record names the hostname, never an address), `_spf`
(`v=spf1 ip4:138.201.227.97 ~all`), DKIM, DMARC and the SES records.

Not managed there, on purpose: `api.inbox2.com` and `visit.inbox2.com` are
Pushleft route domains (`pl domain list` shows "DNS: pushleft applied"), so
Pushleft owns their proxied records through its Cloudflare connection;
`mail.inbox2.com` is owned by the Cloudflare Pages project. Adding any of them
back to `variables.tf` would fight the owner on every apply.

`terraform apply` on 2026-11-07 dropped the dead Rancher node `168.119.64.32`
from `_spf`; state and the live records agree. The token in `deploy/dns/.envrc`
is a scoped Cloudflare account token ("inbox2 deploy/dns terraform", id
`a30d8c0d…`, DNS Write + Zone Read on inbox2.com only), minted the same day from
the account token Pushleft uses. Mint a new one the same way if it is ever lost.

## Client host configuration (which app points where)

All clients now default to **prod** (`api.inbox2.com`); all are overridable.

| Client | Default API base | Override |
|---|---|---|
| iOS (`AppConfig.swift`) | `api.inbox2.com` | UserDefaults `inbox2_cloud_api_base` |
| Android (`AppConfig.kt`) | `api.inbox2.com` | `apiBase` / build config |
| Desktop Instagram redirect (`oauth.rs`) | `api.inbox2.com` | `INBOX2_CLOUD_API_BASE` |
| Web app dev proxy (`vite.config.js`) | `api.inbox2.com` | `INBOX2_API_ORIGIN` env |
| Web app Pages build (`.env.pages`) | `api.inbox2.com` | Pages dashboard env var |

## Go-live constraints

Standing up the infra is not the whole story — the third-party integrations
(Google/Microsoft OAuth verification, Gmail Pub/Sub hardening, email
deliverability DNS, APNs prod tokens) have their own checklist with real lead
time. See **[Go-Live.md](Go-Live.md)** for the full production-readiness analysis
and the launch-blocker summary.
