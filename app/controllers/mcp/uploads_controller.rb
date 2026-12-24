# frozen_string_literal: true

module Mcp
  # File upload for agents, next to the JSON-RPC endpoint and with the same
  # bearer token. Same intake as the composer; the token reaches only its own
  # user's accounts. The account's signer has to approve, so the answer is 202
  # and the agent polls #show until it reads "completed" or "failed".
  class UploadsController < BaseController
    rate_limit to: 20, within: 1.minute, by: -> { current_user&.id || request.remote_ip },
               only: :create, with: :rate_limited

    rescue_from ActiveRecord::RecordNotFound do
      render json: { error: "not found" }, status: :not_found
    end

    def create
      account = current_user.accounts.find(params[:account_id].to_s)
      result = BlossomUploadIntake.new(current_user, account).accept(params[:file], alt: params[:alt])
      return render json: { error: result.error, status: "failed" }, status: result.status unless result.ok?

      render json: payload(result.upload), status: :accepted
    end

    def show
      render json: payload(current_user.blossom_uploads.find(params[:id]).fail_if_stuck!)
    end

    private

    def payload(upload)
      upload.as_status_json.merge(
        upload_id: upload.id, account_id: upload.account_id, status_url: mcp_upload_url(upload),
        alt: upload.alt, content_type: upload.content_type, byte_size: upload.byte_size, sha256: upload.sha256,
        width: upload.width, height: upload.height,
        locations: upload.locations, skipped_servers: upload.skipped_servers
      )
    end

    def rate_limited
      render json: { error: I18n.t("blossom_uploads.errors.rate_limited"), status: "failed" }, status: :too_many_requests
    end
  end
end
