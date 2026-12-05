class AddChannelOrderToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :channel_order, :jsonb, default: [], null: false, if_not_exists: true
  end
end
