# frozen_string_literal: true

module Api
  # Questions about a class recording, from its cohort's members:
  #
  #   POST /api/media_files/:media_file_id/transcript_search  { query }
  #     → { answer, sources: [{ text, start, end }] }   no start or end for an assignment's text
  #
  # Rails is the only way in: it checks the cohort (TranscriptSearch), then
  # asks the embeddings service, which isn't reachable from outside.
  class TranscriptSearchesController < BaseController
    before_action :authenticate_user!

    rescue_from Embeddings::Error do
      render_error("transcript_search.unavailable", :bad_gateway)
    end

    def create
      search = TranscriptSearch.new(
        user: current_user,
        media_file: MediaFile.find_by(id: params.expect(:media_file_id)),
        query: params[:query].to_s.strip
      )
      return render_error(:not_found, :not_found) unless search.visible?
      return render_error("transcript_search.invalid_query", :unprocessable_content) unless search.valid?

      render json: search.results
    end
  end
end
