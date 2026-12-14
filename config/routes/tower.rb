Rails.application.routes.draw do
  namespace :tower do
    resources :dealers
    # Add more routes related to positions here
  end
end