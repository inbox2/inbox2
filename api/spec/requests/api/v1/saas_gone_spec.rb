require "rails_helper"

# D9: the old operator API is gone, in every environment.
RSpec.describe "The retired /api/v1/saas plane", type: :request do
  it "answers 404 on what used to be its routes, headers or not" do
    headers = { "ssl-client-verify" => "SUCCESS", "ssl-client-fingerprint" => "aa" * 32 }
    [
      [ :get, "/api/v1/saas/dashboard" ], [ :get, "/api/v1/saas/organizations" ], [ :get, "/api/v1/saas/users" ],
      [ :get, "/api/v1/saas/waitlist_signups" ], [ :get, "/api/v1/saas/search?q=a" ],
      [ :post, "/api/v1/saas/organizations" ], [ :delete, "/api/v1/saas/organizations/org_x/wipe" ],
      [ :post, "/api/v1/saas/users/usr_x/reset_password" ]
    ].each do |verb, path|
      public_send(verb, path, headers: headers)
      expect(response).to have_http_status(:not_found), "#{verb} #{path}"
    end
    expect(Rails.application.routes.routes.map { |route| route.path.spec.to_s }.grep(/saas/)).to be_empty
    expect(defined?(AdminCredential)).to be_nil
  end
end
