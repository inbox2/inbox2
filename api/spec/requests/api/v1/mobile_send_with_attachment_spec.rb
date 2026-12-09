require "rails_helper"

# The sequence the mobile apps run to send a new mail with a file: create a
# draft, upload to it, send naming the keys into the draft's thread, delete the
# draft. As a rules-only member (own mailbox only), who is not the owner.
RSpec.describe "Mobile send with an attachment", type: :request do
  let(:owner) { create(:user) }
  let(:org) { create(:organization, owner: owner, domain: "orchard.example") }
  let!(:owner_m) { create(:membership, user: owner, organization: org, role: Membership::ROLE_OWNER, status: Membership::STATUS_ACTIVE) }
  let(:user) { create(:user) }
  let!(:member) { create(:membership, user: user, organization: org, role: Membership::ROLE_MEMBER, status: Membership::STATUS_ACTIVE) }
  let!(:box) { create(:mailbox, membership: member, domain: org.default_domain, local_part: "pear") }
  let(:headers) { auth_headers(user) }
  let(:storage) { instance_double(S3StorageService, upload: "orgs/x/file.pdf") }

  before { allow(S3StorageService).to receive(:new).and_return(storage) }

  it "sends the file with the mail, and it stays after the draft is deleted" do
    post "/api/v1/orgs/#{org.key}/drafts", headers: headers, as: :json,
         params: { from_address: "pear@orchard.example", to_address: "c@example.com", subject: "Offer", body_plain: "See file" }
    expect(response).to have_http_status(:created)
    draft = response.parsed_body["draft"]

    post "/api/v1/orgs/#{org.key}/attachments", headers: headers,
         params: { message_id: draft["id"], file: Rack::Test::UploadedFile.new(StringIO.new("%PDF-1.4"), "application/pdf", original_filename: "offer.pdf") }
    expect(response).to have_http_status(:created)
    key = response.parsed_body["attachment"]["id"]

    post "/api/v1/orgs/#{org.key}/messages", headers: headers, as: :json,
         params: { conversation_id: draft["conversation_id"], from_address: "pear@orchard.example", to_address: "c@example.com",
                   subject: "Offer", body_plain: "See file", attachment_keys: [key] }
    expect(response).to have_http_status(:created)
    sent = Message.find_by!(key: response.parsed_body["message"]["id"])

    delete "/api/v1/orgs/#{org.key}/drafts/#{draft["id"]}", headers: headers
    expect(response).to have_http_status(:no_content)
    expect(sent.reload.attachments.pluck(:filename)).to eq(["offer.pdf"])
  end
end
