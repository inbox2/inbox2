class SecurityEventSerializer < ::ApplicationSerializer
  attributes :kind, :ip_address, :user_agent, :metadata, :created_at

  # Who it happened to: public id and username, nil once the account is gone.
  attribute(:user) { |event| event.user && { id: event.user.key, username: event.user.username } }
  attribute(:organization_id) { |event| event.organization&.key }
end
