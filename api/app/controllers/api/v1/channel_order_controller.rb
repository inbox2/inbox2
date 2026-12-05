module Api
  module V1
    # The order of the channel icons, synced across the person's devices.
    # Each client maps its own channels onto the stable ids (User::CHANNEL_ORDER_MAX).
    class ChannelOrderController < BaseController
      # GET /api/v1/account/channel-order
      def show
        render json: ChannelOrderSerializer.new(current_user).serialize
      end

      # PUT /api/v1/account/channel-order  { channel_order: ["dom_…", "gmail:mira@orchard.test"] }
      def update
        order = params.permit(channel_order: [])[:channel_order]
        if order.nil? || !current_user.update(channel_order: order.uniq)
          return render json: ErrorSerializer.serialize("channel_order must be a list of ids", status: 422),
                        status: :unprocessable_content
        end

        render json: ChannelOrderSerializer.new(current_user).serialize
      end
    end
  end
end
