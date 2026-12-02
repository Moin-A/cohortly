# frozen_string_literal: true

class MediaFilesController < ApplicationController
  before_action :authenticate_user!, only: :update

  def new
    @media_file = MediaFile.new
  end

  def create
    @media_file = MediaFile.new(media_file_params)
    # Associate the current user so the header component's
    # find_or_initialize_by(user: current_user) can load it back (and its image).
    @media_file.user = current_user

    if @media_file.save
      redirect_to root_path, notice: "Media file created."
    else
      # Re-render the form with validation errors (422 so Turbo replaces it).
      render :new, status: :unprocessable_entity
    end
  end

  # Once the user has a saved media file, the component's form_with switches to
  # PATCH, so it lands here — lets them replace their file/description.
  def update
    @media_file = current_user.media_files.find(params[:id])

    if @media_file.update(media_file_params)
      redirect_to root_path, notice: "Media file updated."
    else
      render :new, status: :unprocessable_entity
    end
  end

  private

  # Whitelist the fields the form is allowed to submit. Matches the nesting
  # from `form_with model: media_file` → params[:media_file][:description].
  def media_file_params
    params.require(:media_file).permit(:description, :file, :focus_x, :focus_y)
  end
end
