defmodule PhoenixServerWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :phoenix_server

  @rate_limit_window_ms 60_000
  @rate_limit_limit 500
  @rate_limit_table :phoenix_server_rate_limit

  socket "/socket/ws", PhoenixServerWeb.UserSocket,
    websocket: true,
    longpoll: false

  socket "/socket", PhoenixServerWeb.UserSocket,
    websocket: true,
    longpoll: false

  plug :basic_rate_limit
  plug :allow_cors
  plug PhoenixServerWeb.Router

  defp basic_rate_limit(conn, _opts) do
    ensure_rate_limit_table!()

    ip = conn.remote_ip |> Tuple.to_list() |> Enum.join(".")
    bucket = div(System.system_time(:millisecond), @rate_limit_window_ms)
    key = {ip, bucket}

    count = :ets.update_counter(@rate_limit_table, key, {2, 1}, {key, 0})

    if count > @rate_limit_limit do
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(429, ~s({"error":"rate_limit_exceeded"}))
      |> Plug.Conn.halt()
    else
      conn
    end
  end

  defp ensure_rate_limit_table! do
    case :ets.whereis(@rate_limit_table) do
      :undefined ->
        :ets.new(@rate_limit_table, [:named_table, :public, :set, read_concurrency: true])

      _tid ->
        :ok
    end
  end

  defp allow_cors(conn, _opts) do
    conn
    |> Plug.Conn.put_resp_header("access-control-allow-origin", "*")
    |> Plug.Conn.put_resp_header("access-control-allow-headers", "content-type, authorization")
    |> Plug.Conn.put_resp_header("access-control-allow-methods", "GET,POST,PUT,PATCH,DELETE,OPTIONS")
  end
end
