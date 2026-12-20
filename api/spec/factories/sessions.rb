FactoryBot.define do
  factory :session do
    user
    ip_address { "127.0.0.1" }
    user_agent { "RSpec" }
    last_active_at { Time.current }
    second_factor_at { Time.current } # passed its second factor (C14)
  end
end
