Rails.application.routes.draw do
  devise_for :users, controllers: { sessions: "sessions" }

  # Gives form_with model: media_file a URL to post to (media_files_path).
  resources :media_files, only: [ :new, :create, :update ]

  # Browser recordings: the page records, these JSON endpoints open the S3
  # upload, sign each part, and finish or cancel it (RecordingsController).
  resources :recordings, only: [ :new, :create, :show, :destroy ] do
    member do
      post :parts
      post :complete
    end
  end
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  mount LetterOpenerWeb::Engine, at: "/letter_opener" if Rails.env.development?

  # Live job dashboard (queues, running jobs, retries, cron). Open in
  # development; elsewhere it asks for the username and password in
  # SidekiqWebAuth.
  require "sidekiq/web"
  require "sidekiq/cron/web"
  unless Rails.env.development?
    Sidekiq::Web.use(Rack::Auth::Basic, "Sidekiq") { |user, password| SidekiqWebAuth.valid?(user, password) }
  end
  mount Sidekiq::Web, at: "/sidekiq"

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  root "home#index"
end
