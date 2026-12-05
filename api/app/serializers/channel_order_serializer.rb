# `{ channel_order: ["dom_…", "gmail:mira@orchard.test", …] }` — empty until the person arranges their channels.
class ChannelOrderSerializer
  include Alba::Resource

  attribute(:channel_order) { |user| user.channel_order }
end
