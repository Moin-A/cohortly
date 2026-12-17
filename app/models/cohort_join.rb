# frozen_string_literal: true

# A student joining a cohort from its landing page (JoinsController): an email,
# then a code that proves it's theirs. An existing student is in; a new one
# gives their name and a password first. Payment will go after the code.
class CohortJoin
  include ActiveModel::Model
  include SignsData

  attr_accessor :cohort, :email, :otp, :name, :password, :password_confirmation
  # Says the email's code was accepted, signed, so the last step can't be sent
  # with someone else's email.
  attr_accessor :proof

  # Whether this email can join; if not, errors says why.
  def email_accepted?
    if !email.to_s.strip.match?(Devise.email_regexp) then errors.add(:email, :invalid)
    elsif user && !user.is_a?(Student) then errors.add(:email, :not_a_student)
    elsif cohort.closed_reason && !cohort.enrolled?(user) then errors.add(:base, cohort.closed_reason)
    end
    errors.empty?
  end

  # TODO: codes aren't sent yet, so ANY six digits pass, for any student's
  # email. Compare with the code that was emailed before real students join.
  def code_accepted?
    return false unless email_accepted?
    return errors.add(:otp, :invalid) && false unless otp.to_s.strip.match?(/\A\d{#{Globals::OTP_LENGTH}}\z/)

    self.proof = verifier.generate(email, purpose:, expires_in: Globals::JOIN_PROOF_TTL)
    true
  end

  def new_student? = user.nil?

  # Once the code is accepted: creates the account if it's new, and enrols the
  # student, both or neither.
  def save
    return false unless verify_proof && email_accepted? && name_given?

    Student.transaction do
      save_student if new_student?
      take_seat if errors.empty?
      raise ActiveRecord::Rollback if errors.any?
    end
    errors.empty?
  end

  # The step to go back to, going by the errors: the start if the email can't
  # join (any more).
  def failed_step
    if errors.include?(:email) || errors.include?(:base) then :email
    elsif errors.include?(:otp) then :code
    else :account
    end
  end

  def student
    @student ||= user || Student.new(name: name.to_s.strip, email:, password:, password_confirmation: password_confirmation.to_s)
  end

  private

  # Devise strips and lowercases the email itself.
  def user
    return @user if defined?(@user)

    @user = User.find_for_authentication(email: email.to_s)
  end

  def purpose = "cohort_#{cohort.id}"

  # Takes the email from the proof; false if it's made up, expired or another
  # cohort's.
  def verify_proof
    self.email = verifier.verified(proof, purpose:)
    errors.add(:base, :expired) if email.nil?
    email.present?
  end

  # An existing student isn't asked for one.
  def name_given?
    errors.add(:name, :blank) if new_student? && name.blank?
    errors.empty?
  end

  def save_student
    return if student.save

    student.errors.each { |error| errors.add(error.attribute, "#{error.full_message}.") }
  end

  def take_seat
    errors.add(:base, cohort.closed_reason) unless cohort.enroll(student)
  end
end
