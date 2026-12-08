# frozen_string_literal: true

# Cloudflare Realtime (SFU), for live streaming. Both values come from the
# Realtime app in the Cloudflare dashboard. In production they come from the
# cloudflare-realtime-secrets Secret (k8s/README.md). The token stays on the
# server: browsers never see it.
Rails.application.configure do
  config.x.cloudflare_realtime.app_id = ENV["CLOUDFLARE_REALTIME_APP_ID"].presence
  config.x.cloudflare_realtime.app_token = ENV["CLOUDFLARE_REALTIME_APP_TOKEN"].presence
end
