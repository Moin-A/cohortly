# frozen_string_literal: true

module Api
  # GET /api/cohorts: the signed-in user's cohorts, the ones they teach or
  # the ones they're enrolled in, newest first.
  # POST /api/cohorts: a teacher creates a cohort (Create Cohort, step 1).
  class CohortsController < BaseController
    before_action :authenticate_user!
    before_action :require_teacher, only: :create

    def index
      render json: { cohorts: cohorts.order(created_at: :desc).map { cohort_json(it) } }
    end

    def create
      cohort = current_user.cohorts.new(cohort_params)

      if cohort.save
        render json: cohort_json(cohort), status: :created
      else
        render json: { errors: cohort.errors.to_hash }, status: :unprocessable_content
      end
    end

    private

    def cohorts
      current_user.is_a?(Teacher) ? current_user.cohorts : current_user.cohorts.merge(Enrollment.active)
    end

    def require_teacher
      render_error("teachers_only", :forbidden) unless current_user.is_a?(Teacher)
    end

    def cohort_params
      params.expect(cohort: %i[title description starts_at ends_at])
    end

    def cohort_json(cohort)
      cohort.as_json(only: %i[id title description starts_at ends_at teacher_id])
            .merge("schedule_status" => cohort.schedule_status, "image_url" => cohort_image_url(cohort))
    end
  end
end
