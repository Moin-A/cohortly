# frozen_string_literal: true

module Api
  #   PUT    /api/cohorts/:cohort_id/image   upload or replace the cohort's image (multipart "image")
  #   DELETE /api/cohorts/:cohort_id/image   remove it
  #
  # Only the cohort's teacher. The image must be a JPEG, PNG or WebP within
  # Globals::COHORT_IMAGE_MAX_BYTES (Cohort#acceptable_image).
  class CohortImagesController < BaseController
    before_action :authenticate_user!
    before_action :set_cohort

    def update
      return render_error(:image_missing, :unprocessable_content) unless image.is_a?(ActionDispatch::Http::UploadedFile)
      return render json: { errors: { image: [ t("errors.messages.image_type") ] } }, status: :unprocessable_content unless image_file?

      cohort.image = image
      if cohort.save
        render json: { image_url: cohort_image_url(cohort) }
      else
        render json: { errors: cohort.errors.to_hash }, status: :unprocessable_content
      end
    end

    def destroy
      cohort.image.purge_later
      head :no_content
    end

    private

    attr_accessor :cohort

    # Only the cohort's teacher gets past this; anyone outside the cohort
    # doesn't learn it exists.
    def set_cohort
      self.cohort = Cohort.find_by(id: params.expect(:cohort_id))
      return render_error(:not_found, :not_found) unless cohort&.member?(current_user)

      render_error(:teacher_only, :forbidden) unless cohort.taught_by?(current_user)
    end

    def image = params[:image]

    # Judged by the file's bytes alone. Active Storage also trusts the name and
    # the browser's declared type, so a text file called "photo.png" would
    # otherwise pass as an image.
    def image_file?
      Globals::COHORT_IMAGE_TYPES.include?(Marcel::MimeType.for(image.tempfile))
    ensure
      image.tempfile.rewind
    end
  end
end
