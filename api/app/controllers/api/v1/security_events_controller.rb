module Api
  module V1
    # The security event trail (H8), newest first, paged with page/per_page.
    class SecurityEventsController < BaseController
      before_action :require_organization!, only: :index

      # GET /api/v1/orgs/:org_id/security-events: owners and admins. The org's
      # own events and the account events of its members.
      def index
        require_role!(*Membership::ADMIN_ROLES)

        render_events(SecurityEvent.for_organization(current_organization))
      end

      # GET /api/v1/account/security-events: the person's own.
      def mine
        render_events(current_user.security_events)
      end

      private

      def render_events(scope)
        scope = scope.where(kind: params[:kind]) if SecurityEvent::KINDS.include?(params[:kind])
        events, meta = paginate(scope.order(created_at: :desc, id: :desc).includes(:user, :organization),
                                default_per_page: 50, max_per_page: 200)
        render json: { security_events: events.map { |e| SecurityEventSerializer.new(e).to_h }, meta: meta }
      end
    end
  end
end
