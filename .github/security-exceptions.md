# Security scan exceptions

The scans in `.github/workflows/security.yml` fail on a high or critical finding. A finding that is
accepted gets one row here: an id, the reason and an expiry date. After the expiry date the row is
reviewed again or removed. Change this file and the tool's ignore file in the same commit, with review.

| Id | Tool | Finding | Reason | How it is ignored | Expiry |
|---|---|---|---|---|---|
| SEC-EX-001 | gitleaks | `generic-api-key` in `ui/desktop/core/testdata/*.json`, `ui/web/src/lib/**/__tests__/**/*.json` and `api/spec/requests/api/v1/push_subscriptions_spec.rb:13` | Test fixture: fixed crypto test vectors and spec values. No live credential. | Path allow-list in `.github/gitleaks.toml` | 2027-06-30 |
| SEC-EX-002 | brakeman | SQL Injection, `api/app/services/address_folders.rb:55` (Medium confidence) | False positive: the interpolated text is the frozen constants `TO_SQL`/`FROM_SQL`. Values go through `?` binds. | Below the gate (High confidence only, `-w3`) | 2027-06-30 |
| SEC-EX-003 | brakeman | SQL Injection, `api/app/models/conversation.rb:140` (Weak) | False positive: the interpolated text is a literal column name. Addresses go through `:own` binds. | Below the gate | 2027-06-30 |
| SEC-EX-004 | brakeman | SQL Injection, `api/app/services/disk/listing.rb:33` (Weak) | False positive: `subtree_ids_sql` over an integer id. The user query goes through `sanitize_sql_like` and a bind. | Below the gate | 2027-06-30 |
| SEC-EX-005 | brakeman | SQL Injection, `api/app/controllers/api/v1/search_controller.rb:110` (Weak) | False positive: the column is a literal, the SQL is only `ILIKE ?` joined with `OR`, values are binds. | Below the gate | 2027-06-30 |
| SEC-EX-006 | brakeman | Redirect, `api/app/controllers/link_controller.rb:21` (Weak) | By design: the click-tracking redirect. The target is stored at compose time and looked up by token, an unknown token gives 404, the scheme is limited to http and https. | Below the gate | 2027-06-30 |
| SEC-EX-007 | cargo audit | `zip` 4.6.1, RUSTSEC-2026-0367, -0368, -0369, -0429, -0545, -0548 | No stable fix: `tauri-plugin-updater` 2.x pins `zip` 4, and only the 3.0 alpha moves to `zip` 9. The updater is the only user, and it extracts only the app's own update archive after the signature check (`tauri.release.conf.json`, `pubkey`). | `--ignore` in `security.yml` | 2027-03-31 |
| SEC-EX-008 | cargo audit | `libsqlite3-sys` 0.30.1, RUSTSEC-2026-0459 | No stable fix: `tauri-plugin-sql` 2.x uses `sqlx` 0.8, which pins `libsqlite3-sys` 0.30, and `rusqlite` must link the same one (`ui/desktop/core/Cargo.toml:62`). Exposure needs a database with a `-wal` file of another page size, written by another party. The app opens its own files in its data folder, and on macOS it also opens WhatsApp Desktop's live database with its `-wal` and two attached databases, read only (`ui/desktop/src-tauri/src/whatsapp.rs:70-78`). Those files sit in WhatsApp's own container and are written by WhatsApp Desktop, not by a chat partner: message content cannot set the page size of a file. A program that can write there already runs as the person and can read inbox2's data folder directly. Residual risk: stale memory of the inbox2 process in WhatsApp query results, for an attacker who already has that local write access. | `--ignore` in `security.yml` | 2027-03-31 |
| SEC-EX-009 | cargo audit | `rkyv` 0.7.46, RUSTSEC-2026-0235 | In `Cargo.lock` only. No target builds it: `cargo tree --target all -e all -i rkyv` prints nothing. | `--ignore` in `security.yml` | 2027-06-30 |
| SEC-EX-010 | cargo audit | `rsa` 0.9.10, RUSTSEC-2023-0071 | In `Cargo.lock` only (the MySQL driver of `sqlx`, not enabled). `cargo tree --target all -e all -i rsa` prints nothing. No fixed stable release exists. | `--ignore` in `security.yml` | 2027-06-30 |
| SEC-EX-011 | cargo audit | `curve25519-dalek` 4.1.3, RUSTSEC-2026-0620 | Affects the AVX-512 backend only, which 4.1.3 compiles on nightly Rust alone. Releases build on stable. The fix needs `crypto_box` 0.10, a pre-release, in the end-to-end encryption code. | `--ignore` in `security.yml` | 2027-03-31 |

Rows SEC-EX-002 to SEC-EX-006 do not change what the workflow does today: brakeman fails on High
confidence only. They are written down so that nobody triages them a second time. If the gate is ever
tightened, their fingerprints go into `api/config/brakeman.ignore` with the same reason.
