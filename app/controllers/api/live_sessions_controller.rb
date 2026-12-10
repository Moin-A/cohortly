# frozen_string_literal: true

module Api
  #   POST /api/cohorts/:cohort_id/live_sessions   the cohort's teacher starts a live class
  #
  # The class starts in "starting". Nobody is connected yet: the teacher then
  # connects like everyone else (LiveSessionParticipantsController).
  class LiveSessionsController < BaseController
    before_action :authenticate_user!
    before_action :set_cohort

    def create
      live_session = cohort.live_sessions.create!
      render json: live_session.as_json(only: %i[id cohort_id status]), status: :created
    rescue ActiveRecord::RecordNotUnique # one starting or live class per cohort
      render_error("live_session.already_live", :conflict)
    end

    private

    attr_accessor :cohort

    # Only the cohort's teacher gets past this; anyone outside the cohort
    # doesn't learn it exists.
    def set_cohort
      self.cohort = Cohort.find_by(id: cohort_id)
      return render_error(:not_found, :not_found) unless cohort&.member?(current_user)

      render_error(:teacher_only, :forbidden) unless cohort.taught_by?(current_user)
    end

    def cohort_id = params.expect(:cohort_id)
  end
end
