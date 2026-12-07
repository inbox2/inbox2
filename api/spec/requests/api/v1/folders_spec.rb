require "rails_helper"

# Address folders (AddressFolders): Inbox = mail for you, the rest one click away.
RSpec.describe "Api::V1::Folders", type: :request do
  let(:boss_user) { create(:user, username: "boss") }
  let(:org) { create(:organization, owner: boss_user, domain: "shipyard.example", with_default_domain: true) }
  let(:domain) { org.default_domain }
  let!(:boss) { create(:membership, user: boss_user, organization: org, role: "owner", status: "active") }
  let(:ali_user) { create(:user, username: "ali") }
  let!(:ali) { create(:membership, user: ali_user, organization: org, role: "member", status: "active", send_as_addresses: ["info@shipyard.example"]) }
  let!(:ali_box) { Mailbox.create!(membership: ali, domain: domain, local_part: "ali") }
  let(:other_org) { create(:organization, domain: "else.com", with_default_domain: true) }

  before { domain.update!(shared_addresses: [{ "local_part" => "info" }, { "local_part" => "support" }]) }

  def thread(to:, owner: nil, read: false, from: "c@example.com")
    org.conversations.create!(domain: domain, subject: "S #{to}", status: Conversation::STATUS_OPEN, read: read,
                              to_address: to, from_address: from, personal_membership_id: owner&.id)
  end

  let!(:boss_mail) { thread(to: "boss@shipyard.example", owner: boss) }
  let!(:boss_receipt) { thread(to: "boss+receipts@shipyard.example", owner: boss) }
  let!(:info_mail) { thread(to: "info@shipyard.example") }
  let!(:support_mail) { thread(to: "support@shipyard.example") }
  let!(:stray) { thread(to: "jobs@shipyard.example") }
  let!(:ali_mail) { thread(to: "ali@shipyard.example", owner: ali) }

  def keys(headers, **params)
    get "/api/v1/orgs/#{org.key}/conversations", params: params, headers: headers
    expect(response).to have_http_status(:ok)
    response.parsed_body["conversations"].map { |c| c["id"] }
  end

  describe "GET folders" do
    it "gives the owner own, tag, shared and other folders with counts and reply rights" do
      get "/api/v1/orgs/#{org.key}/folders", params: { domain: domain.key }, headers: auth_headers(boss_user)
      expect(response).to have_http_status(:ok)
      f = response.parsed_body["folders"].index_by { |x| x["key"] }
      expect(f.keys).to eq(%w[inbox boss boss+receipts info support other])
      expect(f["inbox"]["unread"]).to eq(1)
      expect(f["boss+receipts"]).to include("kind" => "tag", "parent" => "boss", "in_inbox" => false)
      expect(f["info"]).to include("kind" => "shared", "can_reply" => false, "in_inbox" => false, "notify" => false)
      expect(f["other"]["unread"]).to eq(1)
      expect(f["inbox"]["notify"]).to be(true)
    end

    it "shows a member with reply-as their shared address in Inbox" do
      get "/api/v1/orgs/#{org.key}/folders", params: { domain: domain.key }, headers: auth_headers(ali_user)
      f = response.parsed_body["folders"].index_by { |x| x["key"] }
      expect(f["info"]).to include("can_reply" => true, "in_inbox" => true)
      expect(f["inbox"]["unread"]).to eq(2)
    end

    it "404s for a domain of another org (E3)" do
      get "/api/v1/orgs/#{org.key}/folders", params: { domain: other_org.default_domain.key }, headers: auth_headers(boss_user)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "sync payload folder keys" do
    def synced(user)
      get "/api/v1/orgs/#{org.key}/sync/pull", headers: auth_headers(user)
      expect(response).to have_http_status(:ok)
      response.parsed_body.dig("records", "conversations").index_by { |c| c["id"] }
    end

    it "stamps each thread with the member's folder, the same one ?folder= lists it in" do
      rows = synced(boss_user)
      expect(rows.transform_values { |c| c["folder"] }).to include(
        boss_mail.key => "boss", boss_receipt.key => "boss+receipts", info_mail.key => "info",
        support_mail.key => "support", stray.key => "other")
      h = auth_headers(boss_user)
      rows.values.group_by { |c| c["folder"] }.each do |folder, list|
        expect(keys(h, folder: folder, domain: domain.key)).to match_array(list.map { |c| c["id"] })
      end
    end

    it "re-stamps threads when a send-as grant or a mailbox changes" do
      seq = -> { [info_mail, stray].map { |c| c.reload.change_seq } }
      before = seq.()
      boss.update!(send_as_addresses: ["info@shipyard.example"])
      expect(info_mail.reload.change_seq).to be > before[0]
      expect(stray.reload.change_seq).to eq(before[1])
      sent = thread(to: "info@shipyard.example", from: "jobs@shipyard.example")
      sent_seq = sent.reload.change_seq
      Mailbox.create!(membership: boss, domain: domain, local_part: "jobs")
      expect(stray.reload.change_seq).to be > before[1]
      expect(sent.reload.change_seq).to be > sent_seq
    end

    it "gives a teammate's thread to your address no folder, like the folder lists" do
      theirs = thread(to: "boss@shipyard.example", owner: ali)
      ConversationAccess.create!(conversation: theirs, membership: boss)
      row = synced(boss_user)[theirs.key]
      expect(row).to include("folder" => nil, "direct" => true)
    end

    it "marks a thread assigned to the member as direct" do
      ConversationAssignee.create!(conversation: stray, membership: ali)
      rows = synced(ali_user)
      expect(rows[stray.key]).to include("direct" => true)
      expect(rows[info_mail.key]).to include("folder" => "info", "direct" => false)
    end
  end

  describe "conversations ?folder=" do
    it "Inbox is only the owner's own untagged mail" do
      expect(keys(auth_headers(boss_user), folder: "inbox")).to eq([boss_mail.key])
    end

    it "lists one folder of the domain" do
      h = auth_headers(boss_user)
      expect(keys(h, folder: "boss+receipts", domain: domain.key)).to eq([boss_receipt.key])
      expect(keys(h, folder: "info", domain: domain.key)).to eq([info_mail.key])
      expect(keys(h, folder: "other", domain: domain.key)).to eq([stray.key])
    end

    it "never lists a colleague's mail in a folder" do
      expect(keys(auth_headers(boss_user), folder: "ali", domain: domain.key)).to be_empty
    end

    it "keeps the old pool listing when no folder is asked for" do
      expect(keys(auth_headers(boss_user))).to include(info_mail.key, support_mail.key, boss_mail.key)
    end

    it "counts the Inbox badge with the same rule" do
      get "/api/v1/orgs/#{org.key}/conversations/unread-count", params: { folder: "inbox" }, headers: auth_headers(ali_user)
      expect(response.parsed_body["unread_count"]).to eq(2)
    end
  end

  describe "PATCH folders/prefs" do
    it "shows a tag in Inbox and turns its bell on" do
      h = auth_headers(boss_user)
      patch "/api/v1/orgs/#{org.key}/folders/prefs", params: { address: "boss+receipts@shipyard.example", inbox: true, notify: true }, headers: h
      expect(response).to have_http_status(:ok)
      expect(keys(h, folder: "inbox")).to contain_exactly(boss_mail.key, boss_receipt.key)
      expect(boss.reload.folder_prefs["boss+receipts@shipyard.example"]).to eq("inbox" => true, "notify" => true)
    end

    it "refreshes the app badge when a bell or Show in Inbox changes" do
      allow(MobilePushSender).to receive(:refresh_badge)
      h = auth_headers(boss_user)
      patch "/api/v1/orgs/#{org.key}/folders/prefs", params: { address: "boss+receipts@shipyard.example", notify: true }, headers: h
      patch "/api/v1/orgs/#{org.key}/folders/prefs", params: { address: "boss+receipts@shipyard.example", inbox: true }, headers: h
      expect(MobilePushSender).to have_received(:refresh_badge).with(boss_user).twice
    end

    it "re-stamps a folder's threads when its setting changes, so mirrors pull fresh stamps" do
      read_one = thread(to: "info@shipyard.example", read: true)
      seq = ->(c) { c.reload.change_seq }
      before = [seq.(info_mail), seq.(read_one), seq.(support_mail)]
      patch "/api/v1/orgs/#{org.key}/folders/prefs", params: { address: "info@shipyard.example", inbox: true }, headers: auth_headers(boss_user)
      expect(seq.(info_mail)).to be > before[0]
      expect(seq.(read_one)).to be > before[1]
      expect(seq.(support_mail)).to eq(before[2])
    end

    it "re-stamps the unread threads when the Inbox bell changes" do
      before = boss_mail.reload.change_seq
      patch "/api/v1/orgs/#{org.key}/folders/prefs", params: { address: "inbox", notify: false }, headers: auth_headers(boss_user)
      expect(boss_mail.reload.change_seq).to be > before
    end

    it "turns the Inbox bell off" do
      patch "/api/v1/orgs/#{org.key}/folders/prefs", params: { address: "inbox", notify: false }, headers: auth_headers(boss_user)
      expect(boss.reload.folder_prefs.dig("inbox", "notify")).to be(false)
    end

    it "refuses an address outside the member's domains" do
      patch "/api/v1/orgs/#{org.key}/folders/prefs", params: { address: "x@else.com", notify: true }, headers: auth_headers(boss_user)
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe "domain shared addresses" do
    let(:base) { "/api/v1/orgs/#{org.key}/domains/#{domain.key}/shared-addresses" }

    it "lists them with who replies" do
      get base, headers: auth_headers(boss_user)
      expect(response).to have_http_status(:ok)
      info = response.parsed_body["shared_addresses"].find { |a| a["local_part"] == "info" }
      expect(info["address"]).to eq("info@shipyard.example")
      expect(info["repliers"]).to eq([ali_user.display_name.presence || "ali"])
    end

    it "lets an admin replace the list" do
      put base, params: { shared_addresses: [{ local_part: "Sales", display_name: "Shipyard Sales" }] }, headers: auth_headers(boss_user)
      expect(response).to have_http_status(:ok)
      expect(domain.reload.shared_addresses).to eq([{ "local_part" => "sales", "display_name" => "Shipyard Sales" }])
    end

    it "refuses a member's own mailbox as a shared address" do
      put base, params: { shared_addresses: [{ local_part: "ali" }] }, headers: auth_headers(boss_user)
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "keeps a listed address the team's even when a username matches it" do
      domain.update!(shared_addresses: [{ "local_part" => "boss" }])
      t = thread(to: "boss@shipyard.example")
      expect(org.personal_membership_id_for("boss@shipyard.example")).to be_nil
      expect(org.conversations.visible_to(ali)).to include(t)
      expect(org.conversations.org_readable).to include(t)
      get "/api/v1/orgs/#{org.key}/folders", params: { domain: domain.key }, headers: auth_headers(boss_user)
      f = response.parsed_body["folders"].map { |x| [x["key"], x["kind"]] }
      expect(f).to include(["boss", "shared"])
    end

    it "refuses a mailbox named like a shared address" do
      expect(Mailbox.new(membership: ali, domain: domain, local_part: "info")).not_to be_valid
    end

    it "refuses a retired mailbox as a shared address" do
      MailboxAlias.create!(organization: org, domain: domain, local_part: "oldie", mode: MailboxAlias::MODE_BOUNCE)
      put base, params: { shared_addresses: [{ local_part: "oldie" }] }, headers: auth_headers(boss_user)
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "is admin-only" do
      put base, params: { shared_addresses: [] }, headers: auth_headers(ali_user)
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe "edges" do
    it "lists a tag folder for older unstamped mail to a tagged own address" do
      thread(to: "boss+news@shipyard.example")
      get "/api/v1/orgs/#{org.key}/folders", params: { domain: domain.key }, headers: auth_headers(boss_user)
      expect(response.parsed_body["folders"].map { |f| f["key"] }).to include("boss+news")
    end

    it "shows a mailbox-only member their older unstamped tagged mail" do
      ali.update!(all_domains: false, domains: [])
      t = thread(to: "ali+news@shipyard.example")
      h = auth_headers(ali_user)
      get "/api/v1/orgs/#{org.key}/folders", params: { domain: domain.key }, headers: h
      expect(response.parsed_body["folders"].map { |f| f["key"] }).to include("ali+news")
      expect(keys(h, folder: "ali+news", domain: domain.key)).to eq([t.key])
    end

    it "lists a tag folder whose mail is all read" do
      thread(to: "boss+old@shipyard.example", owner: boss, read: true)
      get "/api/v1/orgs/#{org.key}/folders", params: { domain: domain.key }, headers: auth_headers(boss_user)
      expect(response.parsed_body["folders"].map { |f| f["key"] }).to include("boss+old")
    end

    it "keeps a multi-part tag whole" do
      t = thread(to: "boss+travel+2026@shipyard.example", owner: boss)
      expect(keys(auth_headers(boss_user), folder: "boss+travel+2026", domain: domain.key)).to eq([t.key])
    end

    it "gives each own address its own folder" do
      Mailbox.create!(membership: boss, domain: domain, local_part: "waseem")
      w = thread(to: "waseem@shipyard.example", owner: boss)
      h = auth_headers(boss_user)
      get "/api/v1/orgs/#{org.key}/folders", params: { domain: domain.key }, headers: h
      expect(response.parsed_body["folders"].map { |f| f["key"] }).to include("boss", "waseem")
      expect(keys(h, folder: "waseem", domain: domain.key)).to eq([w.key])
      expect(keys(h, folder: "boss", domain: domain.key)).to eq([boss_mail.key])
    end

    it "keeps a thread assigned on another domain in the Inbox" do
      other = create(:domain, organization: org, name: "lalaaji.com")
      ali.update!(all_domains: false, domains: [domain])
      t = org.conversations.create!(domain: other, subject: "x", status: Conversation::STATUS_OPEN, to_address: "hello@lalaaji.com", from_address: "c@example.com")
      ConversationAssignee.create!(conversation: t, membership: ali)
      expect(keys(auth_headers(ali_user), folder: "inbox")).to include(t.key)
    end

    it "files a thread you started by its From when the recipient's host only contains the domain" do
      t = org.conversations.create!(domain: domain, subject: "x", status: Conversation::STATUS_OPEN, read: false,
        to_address: "client@notshipyard.example.au", from_address: "info@shipyard.example")
      expect(keys(auth_headers(boss_user), folder: "info", domain: domain.key)).to include(t.key)
    end

    it "shows only the tag you chose in Inbox, not the same tag on your other address" do
      Mailbox.create!(membership: boss, domain: domain, local_part: "waseem")
      other_tag = thread(to: "waseem+receipts@shipyard.example", owner: boss)
      h = auth_headers(boss_user)
      patch "/api/v1/orgs/#{org.key}/folders/prefs", params: { address: "boss+receipts@shipyard.example", inbox: true }, headers: h
      expect(keys(h, folder: "inbox")).to include(boss_receipt.key)
      expect(keys(h, folder: "inbox")).not_to include(other_tag.key)
    end

    it "keeps your mail to a tagged shared address in your own folder and Inbox" do
      t = thread(to: "info+press@shipyard.example", owner: boss, from: "boss@shipyard.example")
      h = auth_headers(boss_user)
      expect(keys(h, folder: "boss", domain: domain.key)).to include(t.key)
      expect(keys(h, folder: "inbox")).to include(t.key)
    end

    it "refuses a folder name as a shared address" do
      put "/api/v1/orgs/#{org.key}/domains/#{domain.key}/shared-addresses", params: { shared_addresses: [{ local_part: "inbox" }] }, headers: auth_headers(boss_user)
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "keeps tagged mail to a shared address out of Inbox, in the shared folder" do
      t = thread(to: "info+press@shipyard.example")
      h = auth_headers(ali_user)
      expect(keys(h, folder: "inbox")).not_to include(t.key)
      expect(keys(h, folder: "info", domain: domain.key)).to include(t.key)
    end
  end

  describe "unread counts and new-mail lists (?rings=true)" do
    def count(headers, **params)
      get "/api/v1/orgs/#{org.key}/conversations/unread-count", params: { rings: true, **params }, headers: headers
      response.parsed_body["unread_count"]
    end

    it "holds the Inbox by default, a folder once its bell is on, nothing with every bell off" do
      h = auth_headers(boss_user)
      expect(keys(h, rings: true)).to contain_exactly(boss_mail.key)
      expect(count(h)).to eq(1)

      boss.update!(folder_prefs: { "info@shipyard.example" => { "notify" => true } })
      expect(keys(h, rings: true)).to contain_exactly(boss_mail.key, info_mail.key)
      expect(count(h, domain: domain.key)).to eq(2)

      boss.update!(folder_prefs: { "inbox" => { "notify" => false } })
      expect(count(h)).to eq(0)
    end

    it "counts a thread with no domain, as the push rings for it" do
      org.conversations.create!(subject: "No domain", status: Conversation::STATUS_OPEN, read: false, from_address: "c@example.com")
      expect(count(auth_headers(boss_user))).to eq(2)
      expect(count(auth_headers(boss_user), domain: domain.key)).to eq(1)
    end

    it "counts the phone badge the same way" do
      device = PushDevice.new(user: boss_user, channel_unread: 0)
      expect(MobilePushSender.badge_count(device)).to eq(1)
      boss.update!(folder_prefs: { "info@shipyard.example" => { "notify" => true } })
      expect(MobilePushSender.badge_count(device)).to eq(2)
    end
  end

  describe "who gets a push (bells)" do
    def rung(conv) = MobilePushSender.conversation_recipients(conv)

    it "rings for Inbox mail by default, not for a shared folder outside Inbox" do
      expect(rung(boss_mail)).to include(boss_user)
      expect(rung(info_mail)).to include(ali_user)
      expect(rung(info_mail)).not_to include(boss_user)
    end

    it "rings for a folder once its bell is on, and stops when the Inbox bell is off" do
      boss.update!(folder_prefs: { "info@shipyard.example" => { "notify" => true }, "inbox" => { "notify" => false } })
      expect(rung(info_mail)).to include(boss_user)
      expect(rung(boss_mail)).not_to include(boss_user)
    end
  end
end
