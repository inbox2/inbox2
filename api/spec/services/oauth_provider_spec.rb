require "rails_helper"

# G2: the scopes a connected mailbox asks for are defined once, on OauthProvider.
# Google reviews the app against this exact list, so a change here is a change to
# the consent screen and must be made on purpose.
RSpec.describe OauthProvider do
  it "asks Google for exactly the approved scopes" do
    expect(described_class::GOOGLE_SCOPES).to eq(%w[
      https://www.googleapis.com/auth/gmail.modify
      https://www.googleapis.com/auth/calendar.events
      https://www.googleapis.com/auth/calendar.calendars
      https://www.googleapis.com/auth/calendar.calendarlist
      email
      profile
    ])
    expect(described_class.scopes("google")).to eq(described_class::GOOGLE_SCOPES.join(" "))
  end

  it "does not ask Microsoft for contacts" do
    expect(described_class.scopes("microsoft")).to eq(
      "Mail.ReadWrite Mail.Send Calendars.ReadWrite User.Read offline_access openid"
    )
  end

  it "reports the required scopes a grant lacks, reading the long userinfo forms" do
    granted = "https://www.googleapis.com/auth/gmail.modify openid " \
              "https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/userinfo.profile"
    expect(described_class.missing_google_scopes(granted)).to eq(%w[
      https://www.googleapis.com/auth/calendar.events
      https://www.googleapis.com/auth/calendar.calendars
      https://www.googleapis.com/auth/calendar.calendarlist
    ])
    expect(described_class.missing_google_scopes(nil)).to eq(described_class::GOOGLE_SCOPES)
  end

  # A Google scope anywhere else in the app is a second definition. These files
  # ask for their own narrow grants (or a service account's) and are known.
  it "keeps every other Google scope string in a known file" do
    allowed = %w[
      app/services/oauth_provider.rb
      app/models/conferencing_connection.rb
      app/services/mail_importer/google.rb
      app/services/disk/import_source.rb
      app/services/disk/importer/google.rb
      app/services/fcm_client.rb
    ]
    found = Dir[Rails.root.join("app/**/*.rb")].select { |path| File.read(path).include?("googleapis.com/auth/") }
                                                .map { |path| Pathname(path).relative_path_from(Rails.root).to_s }
    expect(found - allowed).to eq([])
  end
end
