Rails.application.routes.draw do
  namespace :pos do
    resources :sale_returns
    # Add more routes related to positions here
  end
end