# frozen_string_literal: true

# The installable-app plumbing: web app manifest and service worker.
#
# Served by a controller rather than from public/ for two reasons: the
# manifest names fingerprinted icons through asset_path, and the worker has to
# live at the site root - a worker only controls URLs under its own path, so
# /assets/service-worker-<digest>.js could never control /dashboard.
#
# ActionController::Base, not ApplicationController: the browser fetches these
# signed out and on its own schedule, and none of them needs a user or tenant.
class PwaController < ActionController::Base
  # GET /manifest.webmanifest?scheme=light|dark
  #
  # The installed app's icon follows the device's light/dark setting. A
  # manifest cannot say "this icon in dark mode", so the page asks for the
  # variant that matches the device (layouts/shared/_pwa_head points the
  # manifest link at ?scheme=dark or ?scheme=light and keeps it in step).
  # The browser reads the icon when the app is installed; Chrome on Android
  # re-checks the manifest from time to time and updates the installed icon
  # when it changes. Without the parameter, Chromium's
  # Sec-CH-Prefers-Color-Scheme hint decides, then light.
  def manifest
    @scheme = params[:scheme].presence_in(%w[light dark]) ||
              request.headers['Sec-CH-Prefers-Color-Scheme'].to_s.presence_in(%w[light dark]) ||
              'light'
    response.headers['Vary'] = 'Sec-CH-Prefers-Color-Scheme'
    expires_in 1.hour, public: true
    render template: 'pwa/manifest', formats: [:json], content_type: 'application/manifest+json'
  end

  # GET /service-worker.js
  # no-cache so a deploy's new worker is picked up on the next visit; the
  # browser also re-checks it at least daily on its own.
  def service_worker
    response.headers['Cache-Control'] = 'no-cache'
    response.headers['Service-Worker-Allowed'] = '/'
    render template: 'pwa/service_worker', formats: [:js], content_type: 'text/javascript'
  end
end
