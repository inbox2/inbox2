class AddPlatformsToWaitlistSignups < ActiveRecord::Migration[8.1]
  def change
    add_column :waitlist_signups, :platforms, :string, array: true, default: [], null: false, if_not_exists: true
  end
end
