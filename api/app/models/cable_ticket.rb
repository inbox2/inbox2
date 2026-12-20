# A single-use, 60-second pass for opening the WebSocket (see the contract at
# the top of app/channels/application_cable/connection.rb). Kept in Rails.cache:
# Solid Cache in production, so every process sees the same tickets. Only the
# digest is stored.
# ponytail: development uses a per-process memory store, fine for one Puma;
# a table if dev ever runs several.
module CableTicket
  TTL = 60.seconds
  # The WebSocket subprotocol value that carries a ticket.
  PROTOCOL_PREFIX = "inbox2-ticket.".freeze

  def self.issue(user)
    raw = SecureRandom.urlsafe_base64(32)
    Rails.cache.write(cache_key(raw), user.id, expires_in: TTL)
    raw
  end

  # The ticket's user, once. The delete decides: of two simultaneous claims
  # only one removes the entry.
  def self.claim(raw)
    return nil if raw.blank?

    user_id = Rails.cache.read(cache_key(raw))
    User.find_by(id: user_id) if user_id && Rails.cache.delete(cache_key(raw))
  end

  def self.cache_key(raw) = "cable_ticket:#{Digest::SHA256.hexdigest(raw)}"
end
