require "rails_helper"

# An organization wipe also deletes its objects from the object store.
RSpec.describe PurgeStoragePrefixJob do
  let(:attachments) { instance_double(S3StorageService, delete_prefix: nil) }
  let(:disk) { instance_double(Disk::Storage, delete: nil) }

  before do
    allow(S3StorageService).to receive(:new).and_return(attachments)
    allow(Disk::Storage).to receive(:current).and_return(disk)
    allow(disk).to receive(:each_object).with(prefix: anything) do |prefix:, &block|
      [ "#{prefix}aa11", "#{prefix}bb22" ].each { |key| block.call(key, 10, Time.current) }
    end
  end

  it "is enqueued by an organization wipe and deletes that organization's objects only" do
    org = create(:organization)
    key = org.key

    expect { org.destroy! }.to have_enqueued_job(described_class).with(key)
    described_class.perform_now(key)

    expect(attachments).to have_received(:delete_prefix).with("#{key}/")
    expect(disk).to have_received(:each_object).with(prefix: "#{key}/")
    expect(disk).to have_received(:delete).with([ "#{key}/aa11", "#{key}/bb22" ])
  end

  it "is enqueued for a deleted person's avatar" do
    user = create(:user)
    expect { user.destroy! }.to have_enqueued_job(described_class).with("users/#{user.key}")
  end

  it "refuses anything that is not one organization or one person" do
    [ "", "org_", "users/", "org_abc/../org_def", "global" ].each do |bad|
      expect { described_class.perform_now(bad) }.to raise_error(ArgumentError), bad
    end
    expect(attachments).not_to have_received(:delete_prefix)
  end
end
