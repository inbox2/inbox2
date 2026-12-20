# Deletes every stored object of a deleted organization (attachments, brand
# images, exports and its Disk files all live under "org_x/") or of a deleted
# person (their avatar, under "users/usr_x/"). Enqueued after the rows are gone.
# Running it again finds nothing.
class PurgeStoragePrefixJob < ApplicationJob
  queue_as :default

  # Anything else as a prefix could reach another tenant's objects, or all of them.
  OWNER = %r{\A(org_[\w-]+|users/usr_[\w-]+)\z}

  def perform(owner)
    raise ArgumentError, "not a storage owner: #{owner.inspect}" unless owner.to_s.match?(OWNER)

    prefix = "#{owner}/"
    S3StorageService.new.delete_prefix(prefix)

    disk = Disk::Storage.current
    keys = []
    disk.each_object(prefix: prefix) { |key, _size, _at| keys << key }
    disk.delete(keys)
  end
end
