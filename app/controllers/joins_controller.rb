# frozen_string_literal: true

# A cohort's public landing page, opened from its join link (JoinLink), and the
# Join dialog on it:
#
#   GET  /join/:token          the page
#   POST /join/:token/account  an email   → asks for its code
#   POST /join/:token/verify   the code   → an existing student is in; a new one
#                                           is asked for a name and password
#   POST /join/:token          those      → in
#
# Being in ends with a link into the React app, signed in.
#
# The dialog is a Turbo Frame, so each answer replaces only its contents. Not
# an ApplicationController: that turns away older browsers, and people open
# these links wherever they were shared.
class JoinsController < ActionController::Base
  layout "join"

  before_action :set_cohort

  # Per email rather than per address: behind the tunnel every visitor has the
  # same one.
  rate_limit to: Globals::JOIN_ATTEMPTS, within: Globals::JOIN_ATTEMPTS_WINDOW, only: :verify,
             by: -> { join_params[:email].to_s.strip.downcase },
             with: -> { too_many_attempts }

  def show
    @join = CohortJoin.new(cohort:)
  end

  def account
    @join = CohortJoin.new(cohort:, email: join_params[:email])

    return render_failed_step unless @join.email_accepted?

    render :code
  end

  def verify
    @join = CohortJoin.new(cohort:, email: join_params[:email], otp: join_params[:otp])

    return render_failed_step unless @join.code_accepted?

    @join.new_student? ? render(:account) : finish
  end

  def create
    # No email here: it comes from the proof, so it can't be swapped.
    @join = CohortJoin.new(
      cohort:,
      proof: join_params[:proof],
      name: join_params[:name],
      password: join_params[:password],
      password_confirmation: join_params[:password_confirmation]
    )
    finish
  end

  private

  # Private, or Rails would treat these as actions. Views read @cohort.
  attr_accessor :cohort

  def finish
    return render_failed_step unless @join.save

    @welcome_url = welcome_url(@join.student)
    render :joined
  end

  def render_failed_step = render(@join.failed_step, status: :unprocessable_content)

  def set_cohort
    self.cohort = JoinLink.find_by(token: params[:token], active: true)&.cohort
    render :not_found, status: :not_found unless cohort&.published?
  end

  def too_many_attempts
    @join = CohortJoin.new(cohort:, email: join_params[:email])
    @join.errors.add(:base, :too_many_attempts)
    render :email, status: :too_many_requests
  end

  def join_params
    params.expect(cohort_join: %i[email otp proof name password password_confirmation])
  end

  # Into the React app, signed in. The code goes after the #, which browsers
  # don't send, so it stays out of server logs.
  def welcome_url(student)
    fragment = { token: student.generate_token_for(:sign_in), cohort: cohort.id }.to_query
    "#{Rails.configuration.x.app_url}/welcome##{fragment}"
  end
end
