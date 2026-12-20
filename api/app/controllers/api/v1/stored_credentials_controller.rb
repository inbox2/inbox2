module Api
  module V1
    # The credential vault (cloud backup of connected-mailbox credentials) is
    # retired (owner decision D7, 2026-12-20). Every route answers 410 so an old
    # client stops trying; PurgeCredentialVaultJob deleted what was stored.
    class StoredCredentialsController < BaseController
      def gone
        render json: ErrorSerializer.serialize("Cloud backup of credentials is no longer available", status: 410),
          status: :gone
      end
    end
  end
end
