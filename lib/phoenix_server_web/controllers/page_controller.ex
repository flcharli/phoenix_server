defmodule PhoenixServerWeb.PageController do
  use PhoenixServerWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
