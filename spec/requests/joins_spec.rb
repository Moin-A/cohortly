# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Joining a cohort from its link", type: :request do
  let(:teacher) { Teacher.create!(email: "teacher@example.com", password: "password123", name: "Asha") }
  let(:student) { Student.create!(email: "student@example.com", password: "password123") }
  let!(:cohort) { Cohort.create!(teacher:, title: "Product Design", description: "Design things.", capacity: 2).tap(&:submit) }
  let(:path) { "/join/#{cohort.join_link.token}" }

  def page = response.parsed_body
  def give_email(email) = post("#{path}/account", params: { cohort_join: { email: } })
  def give_code(email, otp: "123456") = post("#{path}/verify", params: { cohort_join: { email:, otp: } })
  def create_account(**fields) = post(path, params: { cohort_join: fields })

  # A new student's last step, after their code.
  def join_as_new(email: "new@example.com", name: "Priya", password: "password123", password_confirmation: password)
    give_code(email)
    proof = page.at_css('input[name="cohort_join[proof]"]')["value"]
    create_account(proof:, name:, password:, password_confirmation:)
  end

  # The one-time code in the "Go to my cohort" link.
  def sign_in_code
    fragment = page.at_css("a.join-button")["href"].split("#").last
    Rack::Utils.parse_query(fragment).fetch("token")
  end

  describe "the page" do
    it "shows the cohort to anyone, and what WhatsApp needs for a preview" do
      cohort.chapters.create!(title: "Research")
      get path

      expect(response).to have_http_status(:ok)
      expect(page.text).to include("Product Design", "with Asha", "Design things.", "Research", "2 of 2")
      expect(page.at_css('meta[property="og:title"]')["content"]).to eq("Product Design")
      expect(page.text).not_to include(teacher.email)
    end

    it "is a 404 for a wrong, switched-off or unpublished link" do
      get "/join/nope"
      expect(response).to have_http_status(:not_found)

      cohort.join_link.update!(active: false)
      get path
      expect(response).to have_http_status(:not_found)

      cohort.join_link.update!(active: true)
      cohort.update!(status: "draft")
      get path
      expect(response).to have_http_status(:not_found)
    end

    it "has no Join button once it's full, finished or the teacher's plan has ended" do
      { -> { cohort.update!(capacity: 1) && cohort.enroll(student) } => "This cohort is full.",
        -> { cohort.update!(ends_at: 1.day.ago) } => "This cohort has finished.",
        -> { teacher.current_subscription.cancel! } => "This cohort isn't taking new students." }.each do |close, message|
        close.call
        get path

        expect(page.text).to include(message)
        expect(page.at_css("[popovertarget]")).to be_nil
      end
    end
  end

  describe "the email" do
    it "leads to the code, whether or not they have an account" do
      [ "new@example.com", " #{student.email.upcase} " ].each do |email|
        give_email(email)
        expect(page.text).to include("Enter your code")
      end
    end

    it "refuses a teacher's, and one that isn't an email" do
      give_email(teacher.email)
      expect(response).to have_http_status(:unprocessable_content)
      expect(page.text).to include("belongs to a teacher account")

      give_email("nope")
      expect(page.text).to include("Enter a valid email address.")
    end
  end

  describe "joining" do
    it "creates a new student, enrolled, and signs them in to the React app once" do
      expect { join_as_new(email: "New@Example.com") }.to change(Student, :count).by(1)

      priya = Student.find_by!(email: "new@example.com")
      expect(priya.name).to eq("Priya")
      expect(priya).to be_valid_password("password123")
      expect(cohort).to be_enrolled(priya)
      expect(page.at_css("a.join-button")["href"]).to start_with("https://app.cohortly.test/welcome#")

      code = sign_in_code
      post "/api/session/exchange", params: { token: code }, as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.dig("user", "email")).to eq("new@example.com")
      expect(response.headers["Set-Cookie"]).to include("refresh_token=")

      post "/api/session/exchange", params: { token: code }, as: :json
      expect(response).to have_http_status(:unauthorized)
    end

    it "enrols an existing student straight after the code, without a password" do
      student

      expect { give_code(student.email) }.not_to change(User, :count)
      expect(page.text).to include("You're in!")
      expect(cohort).to be_enrolled(student)
    end

    it "needs a six-digit code" do
      [ "", "12345", "abcdef" ].each do |otp|
        give_code(student.email, otp:)
        expect(page.text).to include("Enter the 6 digits.")
      end
      expect(cohort).not_to be_enrolled(student)
    end

    it "never lets a teacher in by code" do
      give_code(teacher.email)

      expect(page.text).to include("belongs to a teacher account")
    end

    it "creates nothing when the details are wrong" do
      { { name: "" } => "Enter your name.", { password: "abc" } => "Password is too short",
        { password_confirmation: "different" } => "Password confirmation doesn't match" }.each do |fields, message|
        expect { join_as_new(**fields) }.not_to change(User, :count)
        expect(page.text).to include(message)
      end
    end

    it "creates nothing without an accepted code, or with one from another cohort" do
      other = Cohort.create!(teacher: Teacher.create!(email: "t2@example.com", password: "password123"), title: "SaaS", capacity: 5)
      from_other = CohortJoin.new(cohort: other, email: "new@example.com", otp: "123456").tap(&:code_accepted?).proof

      [ nil, "made-up", from_other ].each do |proof|
        expect { create_account(proof:, email: "new@example.com", name: "Priya", password: "password123", password_confirmation: "password123") }
          .not_to change(User, :count)
        expect(page.text).to include("That took too long.")
      end
    end

    it "creates no account when the last seat goes first" do
      give_code("new@example.com")
      proof = page.at_css('input[name="cohort_join[proof]"]')["value"]
      cohort.update!(capacity: 1)
      cohort.enroll(student)

      expect { create_account(proof:, name: "Priya", password: "password123", password_confirmation: "password123") }.not_to change(User, :count)
      expect(page.text).to include("This cohort is full.")
    end

    it "lets a student who's already in through, even when it's full" do
      cohort.update!(capacity: 1)
      cohort.enroll(student)

      expect { give_code(student.email) }.not_to change(Enrollment, :count)
      expect(page.text).to include("You're in!")
    end

    it "gives one who left the same enrollment back" do
      enrollment = cohort.enrollments.create!(student:, status: "cancelled", ended_at: 1.day.ago)

      give_code(student.email)

      expect(enrollment.reload).to have_attributes(status: "active", ended_at: nil)
    end
  end

  it "refuses a sign-in code that's old or made up" do
    code = student.generate_token_for(:sign_in)

    travel(Globals::SIGN_IN_TOKEN_TTL + 1.second) { post "/api/session/exchange", params: { token: code }, as: :json }
    expect(response).to have_http_status(:unauthorized)

    post "/api/session/exchange", params: { token: "made-up" }, as: :json
    expect(response).to have_http_status(:unauthorized)
  end
end
