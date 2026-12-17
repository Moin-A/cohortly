# frozen_string_literal: true

module JoinsHelper
  # "Free" or "₹1,500", grouped the Indian way (₹1,00,000).
  def cohort_price(cohort)
    return t("joins.free") if cohort.price_paise.zero?

    rupees = cohort.price_paise / 100r
    number_to_currency(rupees, unit: "₹", precision: rupees.denominator == 1 ? 0 : 2,
                               delimiter_pattern: /(\d+?)(?=(\d\d)+(\d)(?!\d))/)
  end

  def cohort_dates(cohort)
    return unless cohort.starts_at

    [ cohort.starts_at, cohort.ends_at ].compact.map { |time| time.in_time_zone(Globals::COHORT_TIME_ZONE).strftime("%-d %b %Y") }.join(" – ")
  end

  def join_errors(join, field)
    messages = join.errors[field]
    tag.p(messages.to_sentence, class: "join-error", id: "join-#{field}-error", role: "alert") if messages.any?
  end
end
