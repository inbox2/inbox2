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

Rows SEC-EX-002 to SEC-EX-006 do not change what the workflow does today: brakeman fails on High
confidence only. They are written down so that nobody triages them a second time. If the gate is ever
tightened, their fingerprints go into `api/config/brakeman.ignore` with the same reason.
