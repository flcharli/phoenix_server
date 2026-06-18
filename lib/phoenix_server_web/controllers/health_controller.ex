defmodule PhoenixServerWeb.HealthController do
  use PhoenixServerWeb, :controller

  def preflight(conn, _params) do
    send_resp(conn, 204, "")
  end

  def index(conn, _params) do
    json(conn, %{status: "CHARLIE Server Online", channels: ["ROMEO", "LIMA", "CHARLIE", "DELTA", "TANGO", "DM"]})
  end

  def accountability_status(conn, _params) do
    # In a real app, query the GenServer state via Registry or GenServer.call
    json(conn, %{active_sessions: 0, message: "Use WS for real-time data"})
  end

  def medevac_status(conn, _params) do
    json(conn, %{active_requests: 0, message: "Use WS for real-time data"})
  end
end
