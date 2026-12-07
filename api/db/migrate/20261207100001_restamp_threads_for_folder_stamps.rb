# Every mirror now lists its Inbox and its new mail by the `in_inbox` and `rings`
# stamps sync puts on each thread. Threads pulled before the stamps have none,
# so re-stamp them all once: each device pulls them again. Data only.
class RestampThreadsForFolderStamps < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE conversations SET change_seq = change_seq"
  end

  def down; end
end
