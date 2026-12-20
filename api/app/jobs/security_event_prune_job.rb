# Deletes security events older than SecurityEvent::RETENTION (H8).
class SecurityEventPruneJob < ApplicationJob
  queue_as :default

  def perform = SecurityEvent.prune!
end
