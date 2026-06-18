defmodule PhoenixServerWeb do
  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end

  def controller do
    quote do
      use Phoenix.Controller,
        formats: [:html, :json],
        layouts: [html: PhoenixServerWeb.Layouts]

      import Plug.Conn
      unquote(verified_routes())
    end
  end

  def html do
    quote do
      use Phoenix.Component

      import Phoenix.Controller,
        only: [get_csrf_token: 0, get_flash: 2, view_module: 1, view_template: 1]

      unquote(html_helpers())
    end
  end

  def router do
    quote do
      use Phoenix.Router
      import Plug.Conn
      import Phoenix.Controller
      import Phoenix.LiveView.Router
    end
  end

  def verified_routes do
    quote do
      use Phoenix.VerifiedRoutes,
        endpoint: PhoenixServerWeb.Endpoint,
        router: PhoenixServerWeb.Router,
        statics: PhoenixServerWeb.static_paths()
    end
  end

  def static_paths do
    ~w(assets fonts images favicon.ico robots.txt)
  end

  defp html_helpers do
    quote do
      import Phoenix.Component
      import Phoenix.HTML
      import Phoenix.HTML.Form
      use PhoenixHTMLHelpers
      use Gettext, backend: PhoenixServerWeb.Gettext

      alias Phoenix.LiveView.JS

      unquote(verified_routes())
    end
  end
end
