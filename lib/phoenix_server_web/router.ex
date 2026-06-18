defmodule PhoenixServerWeb.Router do
  use PhoenixServerWeb, :router

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", PhoenixServerWeb do
    pipe_through :api

    options "/*path", HealthController, :preflight
    get "/api/status/accountability", HealthController, :accountability_status
    get "/api/status/medevac", HealthController, :medevac_status
    get "/", HealthController, :index
  end
end
