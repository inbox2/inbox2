require "rails_helper"

# The credential vault is retired (owner decision D7, 2026-12-20).
RSpec.describe "Api::V1::StoredCredentials", type: :request do
  let(:user) { create(:user, username: "vaultuser") }
  let(:headers) { auth_headers(user) }

  it "answers 410 Gone on every vault route" do
    [
      [:get, "/api/v1/stored-credentials"],
      [:put, "/api/v1/stored-credentials"],
      [:get, "/api/v1/stored-credentials/scr_anything"],
      [:delete, "/api/v1/stored-credentials/scr_anything"],
      [:get, "/api/v1/stored-credentials/vault"],
      [:put, "/api/v1/stored-credentials/vault"],
      [:delete, "/api/v1/stored-credentials/vault"]
    ].each do |verb, path|
      public_send(verb, path, headers: headers)
      expect(response).to have_http_status(:gone), "#{verb} #{path}"
      expect(response.parsed_body).to include("status" => 410, "errors" => [ { "message" => a_string_matching(/no longer available/) } ])
    end
  end

  it "still asks for a sign-in first" do
    get "/api/v1/stored-credentials"
    expect(response).to have_http_status(:unauthorized)
  end

  it "the purge job empties both tables, and runs again without error" do
    user.stored_credentials.create!(provider: StoredCredential::PROVIDER_GMAIL, external_email: "pat@orchard.test",
                                    blob: "Y2lwaGVydGV4dA==", blob_nonce: "bm9uY2U=", blob_version: 1)
    user.create_credential_vault!(device_wrapped_dek: "ZGV2", passphrase_wrapped_dek: "cGFzcw==", argon_salt: "c2FsdA==")

    2.times { PurgeCredentialVaultJob.perform_now }

    expect(StoredCredential.count).to eq(0)
    expect(CredentialVault.count).to eq(0)
  end
end
