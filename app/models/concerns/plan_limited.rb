# frozen_string_literal: true

# A row the teacher's plan limits (a cohort, an activity): creating one is
# refused once the teacher already has as many as their subscription allows.
# The limit is read from the teacher's live subscription, never from the
# plan; a null limit means no cap. Rows are counted when the new one is
# saved, so there is no counter to drift out of step.
module PlanLimited
  extend ActiveSupport::Concern

  class_methods do
    # limit:   the subscription column, e.g. :max_activities_per_chapter
    # teacher: the teacher whose plan applies (nil skips the check; the
    #          model's own validations catch a missing parent)
    # count:   the rows already using the limit
    #
    #   limited_by :max_cohorts, teacher: -> { teacher }, count: -> { teacher.cohorts }
    def limited_by(limit, teacher:, count:)
      validate on: :create do
        plan_limit_reached(limit, instance_exec(&teacher)) { instance_exec(&count).count }
      end
    end
  end

  private

  def plan_limit_reached(limit, teacher)
    return if teacher.nil?

    subscription = teacher.current_subscription
    return errors.add(:base, :no_plan) if subscription.nil?

    maximum = subscription.public_send(limit)
    return if maximum.nil? || yield < maximum

    errors.add(:base, limit, count: maximum)
  end
end
