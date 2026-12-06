module Sync
  # The list row, plus what a local mirror needs and the list UI doesn't:
  # the domain (per-domain tabs filter on it), the thread version, and for
  # address folders the member's folder key and whether the thread was given or
  # assigned to them (`direct`: in their Inbox whatever its folder), and
  # whether its new mail rings for them (`rings`).
  class ConversationSerializer < ::ConversationSerializer
    attribute(:domain_id) { |conv| conv.domain&.key }
    attribute(:change_seq) { |conv| conv.change_seq.to_i }
    attribute(:folder) { |conv| params[:folders]&.[](conv.id) }
    attribute(:direct) { |conv| params[:direct]&.include?(conv.id) || false }
    # New mail in this thread alerts the member: it is in a folder whose bell is on.
    # A mirror raises its own alerts from pulled mail and must follow the same bells.
    attribute(:rings) { |conv| params[:rings].nil? || params[:rings].include?(conv.id) }
  end
end
