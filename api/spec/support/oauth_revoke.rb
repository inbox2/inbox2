# Deleting a stored grant calls its provider (OauthProvider.revoke). No spec
# reaches the network for it; spec/services/oauth_provider_revoke_spec.rb
# calls the real method against a stubbed connection.
RSpec.configure do |config|
  config.before { allow(OauthProvider).to receive(:revoke) }
end
