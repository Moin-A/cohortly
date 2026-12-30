Rails.application.routes.draw do
  devise_for :users, controllers: { sessions: "sessions" }

  # JSON API for the React app (cohortly-ui): access token + refresh cookie
  # (Api::BaseController).
  namespace :api, defaults: { format: :json } do
    resource :session, only: %i[create destroy] do
      post :refresh
      post :exchange
    end
    resources :users, only: :create

    # Live classes (docs/superpowers/specs/2026-12-07-live-streaming-sfu-design.md).
    resources :cohorts, only: %i[index create] do
      resource :image, only: %i[update destroy], controller: "cohort_images"
    end
    resources :live_sessions, only: [] do
      member do
        post :start
        post :publish
        post :end, action: :finish
      end
      resource :participant, only: :create, controller: "live_session_participants"
      resource :watch, only: %i[create update], controller: "live_session_watches"
      resources :recordings, only: :create
    end
    resources :recordings, only: [] do
      member do
        post :parts
        post :complete
        get "hls/*playlist", action: :hls, format: false, constraints: { playlist: %r{master\.m3u8|\w+/index\.m3u8} }
      end
    end

    # Questions about a class recording, answered by the embeddings service.
    resources :media_files, only: [] do
      resource :transcript_search, only: :create
    end
  end

  # A cohort's landing page, from the link its teacher shares.
  resource :join, path: "join/:token", only: %i[show create] do
    post :account
    post :verify
  end

  # GraphQL for app data (CohortlySchema); same access token as /api.
  post "/graphql", to: "graphql#execute"

  # Gives form_with model: media_file a URL to post to (media_files_path).
  resources :media_files, only: [ :new, :create, :update ]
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
