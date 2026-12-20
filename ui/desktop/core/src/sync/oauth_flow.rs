//! Connecting and revoking a provider grant from Rust.
//!
//! Connect: the desktop and the CLI used to build the consent URL and exchange
//! the code themselves, without PKCE. Here the state and the PKCE verifier are
//! made and kept in Rust (`oauth_begin`), and the code is exchanged through the
//! Rails proxy with the verifier (`oauth_finish`). The tokens go to the caller
//! in Rust, which stores them; they are never handed to a webview.
//!
//! Revoke: `revoke_account_grant` ends an account's Google grant at Google. One
//! revoke ends the grant on every device, so removing an account never does it
//! on its own; the person is asked first.

use std::time::{Duration, Instant};

use base64::Engine as _;
use sha2::{Digest as _, Sha256};

use crate::sync::engine::SyncEngine;
use crate::sync::error::{Result, SyncError};
use crate::sync::model::{ProviderCredentials, ProviderType};

const GOOGLE_REVOKE_URL: &str = "https://oauth2.googleapis.com/revoke";
const GMAIL_PROFILE_URL: &str = "https://gmail.googleapis.com/gmail/v1/users/me/profile";
const MICROSOFT_PROFILE_URL: &str = "https://graph.microsoft.com/v1.0/me";
/// How long a consent screen may stay open before its state is forgotten.
const PENDING_TTL: Duration = Duration::from_secs(600);

/// Result of `revoke_account_grant`.
pub const REVOKED: &str = "revoked";
/// The provider has no endpoint that revokes one grant (Microsoft, IMAP, Meta).
pub const REVOKE_NOT_SUPPORTED: &str = "not_supported";

/// One consent screen that is open: what `oauth_finish` needs to close it.
pub(crate) struct PendingOAuth {
    provider: ProviderType,
    verifier: String,
    redirect_uri: String,
    api_base: String,
    login_hint: Option<String>,
    started: Instant,
}

/// A finished sign-in. Deliberately neither `Serialize` nor `Debug`: the tokens
/// are stored by the caller and must not reach a webview or a log.
pub struct OAuthGrant {
    pub provider: ProviderType,
    pub email: String,
    pub display_name: String,
    pub access_token: String,
    pub refresh_token: Option<String>,
}

fn http() -> reqwest::Client {
    reqwest::Client::builder().timeout(Duration::from_secs(30)).build().unwrap_or_default()
}

/// The proxy path segment of a provider that signs in with OAuth.
fn segment(provider: &ProviderType) -> Result<&'static str> {
    match provider {
        ProviderType::Gmail => Ok("google"),
        ProviderType::Microsoft => Ok("microsoft"),
        other => Err(SyncError::Other(format!("{} does not sign in with OAuth", other.as_str()))),
    }
}

/// `base64url(SHA256(verifier))` without padding (PKCE S256, RFC 7636).
fn pkce_challenge(verifier: &str) -> String {
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()))
}

/// POST the token to Google's revoke endpoint, in the form body (never the URL).
/// A token Google no longer knows (`invalid_token`) counts as revoked.
pub(crate) async fn revoke_google_token(client: &reqwest::Client, revoke_url: &str, token: &str) -> Result<()> {
    let resp = client.post(revoke_url).form(&[("token", token)]).send().await?;
    let status = resp.status();
    if status.is_success() {
        return Ok(());
    }
    let error = resp
        .json::<serde_json::Value>()
        .await
        .ok()
        .and_then(|v| v.get("error").and_then(|e| e.as_str()).map(str::to_string))
        .unwrap_or_default();
    if status == reqwest::StatusCode::BAD_REQUEST && error == "invalid_token" {
        return Ok(());
    }
    Err(SyncError::Other(format!("Google did not revoke the sign-in: HTTP {} {error}", status.as_u16())))
}

impl SyncEngine {
    /// Revoke an account's grant at its provider: `REVOKED` or `REVOKE_NOT_SUPPORTED`.
    /// Call it BEFORE `remove_account`, which deletes the token this needs. The
    /// account itself is left as it is.
    pub async fn revoke_account_grant(&self, account_key: &str) -> Result<&'static str> {
        self.revoke_account_grant_at(account_key, GOOGLE_REVOKE_URL).await
    }

    pub(crate) async fn revoke_account_grant_at(&self, account_key: &str, revoke_url: &str) -> Result<&'static str> {
        let account = self
            .store()
            .get_account(account_key)?
            .ok_or_else(|| SyncError::Other(format!("account not found: {account_key}")))?;
        if account.provider_type != ProviderType::Gmail {
            return Ok(REVOKE_NOT_SUPPORTED);
        }
        // The refresh token ends the whole grant; the access token is the fallback.
        let token = match self.store().get_credentials(account_key)? {
            Some(ProviderCredentials::OAuth2 { access_token, refresh_token, .. }) => {
                refresh_token.filter(|t| !t.is_empty()).or(Some(access_token).filter(|t| !t.is_empty()))
            }
            _ => None,
        }
        .ok_or_else(|| SyncError::Other("This account has no sign-in to revoke.".into()))?;
        revoke_google_token(&http(), revoke_url, &token).await?;
        log::info!("[oauth] {account_key}: grant revoked at Google");
        Ok(REVOKED)
    }

    /// Start a sign-in: make the state and the PKCE verifier, keep them, and
    /// return the consent URL from the Rails proxy. `api_base` defaults to the
    /// engine's API context.
    pub async fn oauth_begin(
        &self,
        provider: &ProviderType,
        redirect_uri: &str,
        login_hint: Option<&str>,
        api_base: Option<&str>,
    ) -> Result<String> {
        let seg = segment(provider)?;
        let api_base = match api_base.filter(|b| !b.is_empty()) {
            Some(b) => b.to_string(),
            None => self
                .api_context()
                .read()
                .await
                .as_ref()
                .map(|c| c.api_base.clone())
                .filter(|b| !b.is_empty())
                .ok_or_else(|| SyncError::Other("API base not set".into()))?,
        };
        let api_base = api_base.trim_end_matches('/').to_string();
        let mut random = [0u8; 64];
        rand::RngCore::fill_bytes(&mut rand::thread_rng(), &mut random);
        let verifier = base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(random);
        let state = nanoid::nanoid!(32);

        let mut query = vec![
            ("redirect_uri", redirect_uri.to_string()),
            ("state", state.clone()),
            ("code_challenge", pkce_challenge(&verifier)),
            ("code_challenge_method", "S256".to_string()),
        ];
        if let Some(hint) = login_hint.filter(|h| !h.is_empty()) {
            query.push(("login_hint", hint.to_string()));
        }
        let resp = http().get(format!("{api_base}/auth/{seg}/authorize")).query(&query).send().await?;
        if !resp.status().is_success() {
            return Err(SyncError::Other(format!("Couldn't start sign-in: HTTP {}", resp.status().as_u16())));
        }
        let auth_url = resp
            .json::<serde_json::Value>()
            .await?
            .get("auth_url")
            .and_then(|u| u.as_str())
            .map(str::to_string)
            .ok_or_else(|| SyncError::Other("Couldn't start sign-in: no consent URL".into()))?;

        let mut pending = self.pending_oauth.lock();
        pending.retain(|_, p| p.started.elapsed() < PENDING_TTL);
        pending.insert(
            state,
            PendingOAuth {
                provider: provider.clone(),
                verifier,
                redirect_uri: redirect_uri.to_string(),
                api_base,
                login_hint: login_hint.filter(|h| !h.is_empty()).map(str::to_string),
                started: Instant::now(),
            },
        );
        Ok(auth_url)
    }

    /// Finish a sign-in from the callback the browser was sent to (the full URL,
    /// or its path and query). The state must be one `oauth_begin` made; the code
    /// is exchanged with that sign-in's verifier.
    pub async fn oauth_finish(&self, callback_url: &str) -> Result<OAuthGrant> {
        self.oauth_finish_at(callback_url, None).await
    }

    pub(crate) async fn oauth_finish_at(&self, callback_url: &str, profile_url: Option<&str>) -> Result<OAuthGrant> {
        let parsed = url::Url::parse(callback_url)
            .or_else(|_| url::Url::parse(&format!("http://localhost/{}", callback_url.trim_start_matches('/'))))
            .map_err(|_| SyncError::Other("Sign-in didn't finish. Try again.".into()))?;
        let param = |name: &str| parsed.query_pairs().find(|(k, _)| k == name).map(|(_, v)| v.to_string());
        // Each state works once, and only within the time limit.
        let pending = param("state")
            .and_then(|s| self.pending_oauth.lock().remove(&s))
            .filter(|p| p.started.elapsed() < PENDING_TTL)
            .ok_or_else(|| SyncError::Other("Sign-in didn't match. Try again.".into()))?;
        let code = param("code").ok_or_else(|| SyncError::Other("Sign-in didn't finish. Try again.".into()))?;

        let seg = segment(&pending.provider)?;
        let client = http();
        let resp = client
            .post(format!("{}/auth/{seg}/token", pending.api_base))
            .json(&serde_json::json!({
                "code": code,
                "redirect_uri": pending.redirect_uri,
                "code_verifier": pending.verifier,
            }))
            .send()
            .await?;
        if !resp.status().is_success() {
            let status = resp.status().as_u16();
            // The proxy's error body names the reason (a declined scope, a used code).
            let body = resp.text().await.unwrap_or_default();
            return Err(SyncError::Other(format!("Couldn't finish sign-in: HTTP {status} {}", body.trim())));
        }
        let tokens: serde_json::Value = resp.json().await?;
        let access_token = tokens
            .get("access_token")
            .and_then(|t| t.as_str())
            .filter(|t| !t.is_empty())
            .ok_or_else(|| SyncError::Other("Couldn't finish sign-in: no access token".into()))?
            .to_string();
        let refresh_token = tokens.get("refresh_token").and_then(|t| t.as_str()).map(str::to_string);

        let default_profile = match pending.provider {
            ProviderType::Microsoft => MICROSOFT_PROFILE_URL,
            _ => GMAIL_PROFILE_URL,
        };
        let resp = client.get(profile_url.unwrap_or(default_profile)).bearer_auth(&access_token).send().await?;
        if !resp.status().is_success() {
            return Err(SyncError::Other(format!("Couldn't read the account's address: HTTP {}", resp.status().as_u16())));
        }
        let profile: serde_json::Value = resp.json().await?;
        let text = |name: &str| profile.get(name).and_then(|v| v.as_str()).filter(|v| !v.is_empty()).map(str::to_string);
        let email = match pending.provider {
            ProviderType::Microsoft => text("mail").or_else(|| text("userPrincipalName")),
            _ => text("emailAddress"),
        }
        .ok_or_else(|| SyncError::Other("Couldn't read the account's address.".into()))?;
        // A reconnect must come back as the same mailbox, or it would add a new
        // account and leave the expired one broken.
        if let Some(expected) = &pending.login_hint {
            if !expected.eq_ignore_ascii_case(&email) {
                return Err(SyncError::Other(format!("You signed in as {email}. Try again and pick {expected}.")));
            }
        }
        let display_name =
            text("displayName").unwrap_or_else(|| email.split('@').next().unwrap_or_default().to_string());
        Ok(OAuthGrant { provider: pending.provider, email, display_name, access_token, refresh_token })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sync::events::NullSink;
    use crate::sync::model::{AccountStatus, ExternalAccount};
    use crate::sync::store::SyncStore;
    use std::sync::Arc;
    use wiremock::matchers::{body_string, body_string_contains, method, path, query_param};
    use wiremock::{Mock, MockServer, ResponseTemplate};

    fn engine() -> SyncEngine {
        SyncEngine::new(Arc::new(SyncStore::new_in_memory().unwrap()), Arc::new(NullSink))
    }

    fn account(engine: &SyncEngine, provider: ProviderType, refresh: Option<&str>) -> String {
        let key = engine
            .store()
            .create_account(&ExternalAccount {
                key: String::new(),
                display_name: "Orchard".into(),
                email_address: "post@orchard.example".into(),
                provider_type: provider,
                host: None,
                port: None,
                use_tls: true,
                smtp_host: None,
                smtp_port: None,
                smtp_use_tls: true,
                auth_method: "oauth2".into(),
                status: AccountStatus::Disconnected,
                error_message: None,
                last_connected_at: None,
                sort_order: 0,
                avatar_url: None,
            })
            .unwrap();
        engine
            .store()
            .store_credentials(
                &key,
                &ProviderCredentials::OAuth2 {
                    username: "post@orchard.example".into(),
                    access_token: "access-1".into(),
                    refresh_token: refresh.map(str::to_string),
                },
            )
            .unwrap();
        key
    }

    #[tokio::test]
    async fn revoke_posts_the_refresh_token_in_the_body() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(path("/revoke"))
            .and(body_string("token=refresh-1"))
            .respond_with(ResponseTemplate::new(200))
            .expect(1)
            .mount(&server)
            .await;
        let engine = engine();
        let key = account(&engine, ProviderType::Gmail, Some("refresh-1"));

        let out = engine.revoke_account_grant_at(&key, &format!("{}/revoke", server.uri())).await.unwrap();

        assert_eq!(out, REVOKED);
        let requests = server.received_requests().await.unwrap();
        assert_eq!(requests[0].url.query(), None, "the token is never in the URL");
        // Revoking does not remove the account.
        assert!(engine.store().get_account(&key).unwrap().is_some());
    }

    #[tokio::test]
    async fn revoke_treats_an_invalid_token_as_done_and_falls_back_to_the_access_token() {
        let server = MockServer::start().await;
        Mock::given(method("POST"))
            .and(body_string("token=access-1"))
            .respond_with(ResponseTemplate::new(400).set_body_json(serde_json::json!({ "error": "invalid_token" })))
            .expect(1)
            .mount(&server)
            .await;
        let engine = engine();
        let key = account(&engine, ProviderType::Gmail, None);
        assert_eq!(engine.revoke_account_grant_at(&key, &server.uri()).await.unwrap(), REVOKED);
    }

    #[tokio::test]
    async fn revoke_reports_other_failures_and_skips_microsoft() {
        let server = MockServer::start().await;
        Mock::given(method("POST")).respond_with(ResponseTemplate::new(503)).mount(&server).await;
        let engine = engine();
        let gmail = account(&engine, ProviderType::Gmail, Some("refresh-1"));
        assert!(engine.revoke_account_grant_at(&gmail, &server.uri()).await.is_err());

        let engine = self::engine();
        let microsoft = account(&engine, ProviderType::Microsoft, Some("refresh-1"));
        assert_eq!(engine.revoke_account_grant_at(&microsoft, &server.uri()).await.unwrap(), REVOKE_NOT_SUPPORTED);
        assert_eq!(server.received_requests().await.unwrap().len(), 1, "nothing is sent for Microsoft");
    }

    /// Mount the proxy's authorize answer and begin a sign-in; returns the state.
    async fn begin(engine: &SyncEngine, server: &MockServer, login_hint: Option<&str>) -> String {
        Mock::given(method("GET"))
            .and(path("/api/v1/auth/google/authorize"))
            .and(query_param("code_challenge_method", "S256"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({ "auth_url": "https://consent.example/x" })))
            .mount(server)
            .await;
        let url = engine
            .oauth_begin(
                &ProviderType::Gmail,
                "http://localhost:4455/oauth-callback",
                login_hint,
                Some(&format!("{}/api/v1", server.uri())),
            )
            .await
            .unwrap();
        assert_eq!(url, "https://consent.example/x");
        engine.pending_oauth.lock().keys().next().unwrap().clone()
    }

    #[tokio::test]
    async fn finish_sends_the_verifier_that_matches_the_challenge() {
        let server = MockServer::start().await;
        let engine = engine();
        let state = begin(&engine, &server, None).await;
        Mock::given(method("POST"))
            .and(path("/api/v1/auth/google/token"))
            .and(body_string_contains("\"code\":\"code-1\""))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({ "access_token": "access-2", "refresh_token": "refresh-2" })))
            .mount(&server)
            .await;
        Mock::given(method("GET"))
            .and(path("/profile"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({ "emailAddress": "post@orchard.example" })))
            .mount(&server)
            .await;

        let grant = engine
            .oauth_finish_at(
                &format!("http://localhost:4455/oauth-callback?code=code-1&state={state}"),
                Some(&format!("{}/profile", server.uri())),
            )
            .await
            .unwrap();
        assert_eq!(grant.email, "post@orchard.example");
        assert_eq!(grant.refresh_token.as_deref(), Some("refresh-2"));

        let requests = server.received_requests().await.unwrap();
        let challenge = requests[0].url.query_pairs().find(|(k, _)| k == "code_challenge").unwrap().1.to_string();
        assert_eq!(requests[0].url.query_pairs().find(|(k, _)| k == "state").unwrap().1, state.as_str());
        let exchange: serde_json::Value = serde_json::from_slice(&requests[1].body).unwrap();
        assert_eq!(pkce_challenge(exchange["code_verifier"].as_str().unwrap()), challenge);
        assert_eq!(exchange["redirect_uri"], "http://localhost:4455/oauth-callback");
        // The state is spent: the same callback cannot be replayed.
        assert!(engine.oauth_finish(&format!("/oauth-callback?code=code-1&state={state}")).await.is_err());
    }

    #[tokio::test]
    async fn finish_refuses_a_state_it_did_not_make() {
        let server = MockServer::start().await;
        let engine = engine();
        begin(&engine, &server, None).await;

        let err = engine.oauth_finish("http://localhost:4455/oauth-callback?code=code-1&state=forged").await.err().unwrap();

        assert!(err.to_string().contains("didn't match"), "{err}");
        // Only the authorize call was made: no exchange for a forged state.
        assert_eq!(server.received_requests().await.unwrap().len(), 1);
    }

    #[tokio::test]
    async fn finish_refuses_another_mailbox_on_a_reconnect() {
        let server = MockServer::start().await;
        let engine = engine();
        let state = begin(&engine, &server, Some("post@orchard.example")).await;
        Mock::given(method("POST"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({ "access_token": "access-2" })))
            .mount(&server)
            .await;
        Mock::given(method("GET"))
            .and(path("/profile"))
            .respond_with(ResponseTemplate::new(200).set_body_json(serde_json::json!({ "emailAddress": "other@lantern.example" })))
            .mount(&server)
            .await;
        let out = engine
            .oauth_finish_at(&format!("/oauth-callback?code=c&state={state}"), Some(&format!("{}/profile", server.uri())))
            .await;
        assert!(out.err().unwrap().to_string().contains("other@lantern.example"));
    }
}
