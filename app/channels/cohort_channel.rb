# frozen_string_literal: true

# Live updates for one cohort, e.g. a class going live or ending. Only its
# members (Cohort#member?: the teacher, or a student with an active
# enrollment) may subscribe. The server sends with
# CohortChannel.broadcast_to(cohort, { type: "...", ... }).
class CohortChannel < ApplicationCable::Channel
  def subscribed
    cohort = Cohort.find_by(id: params[:cohort_id])
    return reject unless cohort&.member?(current_user)

    stream_for cohort
  end
end
