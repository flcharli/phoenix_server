defmodule PhoenixServer.AccountabilitySupervisor do
  use GenServer

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, [], Keyword.put_new(opts, :name, __MODULE__))
  end

  # Public API
  def start_session(orders, roster, creator) do
    session_id = "ACCT-" <> Integer.to_string(:erlang.unique_integer([:positive]))

    session = %{
      id: session_id,
      orders: orders,
      roster: MapSet.new(roster),
      check_ins: %{},
      status: "ACTIVE",
      creator: creator,
      created_at: DateTime.utc_now()
    }

    GenServer.cast(__MODULE__, {:create, session})
    {:ok, session_id}
  end

  def check_in(session_id, soldier_id) do
    GenServer.cast(__MODULE__, {:checkin, session_id, soldier_id})
  end

  # Server Callbacks
  def init([]) do
    {:ok, %{}} # Store sessions: %{"ACCT-..." => session_map}
  end

  def handle_cast({:create, session}, sessions) do
    schedule_timeout(session.id)
    # Broadcast to DELTA & LIMA
    broadcast_to(["DELTA", "LIMA"], %{
      type: "accountability_initiated",
      session_id: session.id,
      text: "[SYS] Check-in started for: #{session.orders}"
    })
    {:noreply, Map.put(sessions, session.id, session)}
  end

  def handle_cast({:checkin, session_id, soldier_id}, sessions) do
    case Map.get(sessions, session_id) do
      nil ->
        {:noreply, sessions} # Session not found
      session when session.status != "ACTIVE" ->
        {:noreply, sessions}
      session ->
        if MapSet.member?(session.roster, soldier_id) and not Map.has_key?(session.check_ins, soldier_id) do
          new_check_ins = Map.put(session.check_ins, soldier_id, DateTime.utc_now())
          count = map_size(new_check_ins)

          broadcast_to(["DELTA"], %{
            type: "checkin_status",
            text: "#{soldier_id} ✅ Checked In (#{count}/#{MapSet.size(session.roster)})"
          })

          if count >= MapSet.size(session.roster) do
            finalize_report(session_id, false, sessions)
            {:noreply, Map.delete(sessions, session_id)}
          else
            {:noreply, Map.put(sessions, session_id, %{session | check_ins: new_check_ins})}
          end
        else
          {:noreply, sessions}
        end
    end
  end

  def handle_info({:timeout, session_id}, sessions) do
    case Map.get(sessions, session_id) do
      nil -> {:noreply, sessions}
      _session ->
        finalize_report(session_id, true, sessions)
        {:noreply, Map.delete(sessions, session_id)}
    end
  end

  defp schedule_timeout(session_id) do
    Process.send_after(self(), {:timeout, session_id}, 10 * 60 * 1000) # 10 mins
  end

  defp finalize_report(session_id, timeout?, sessions) do
    session = Map.get(sessions, session_id)
    present = Map.keys(session.check_ins)
    absent = Enum.filter(session.roster, &(&1 not in present))

    report = """
    📊 FINAL REPORT [#{session_id}]
    Orders: #{session.orders}
    Status: #{length(present)}/#{MapSet.size(session.roster)} Present
    #{if timeout?, do: "TIMEOUT REACHED", else: "ALL PRESENT"}
    Absent: #{if Enum.empty?(absent), do: "None", else: Enum.join(absent, ", ")}
    """

    broadcast_to(["ROMEO", "LIMA"], %{
      type: "accountability_report",
      text: report
    })
  end

  defp broadcast_to(channels, message) do
    Enum.each(channels, fn ch ->
      Phoenix.PubSub.broadcast(PhoenixServer.PubSub, "rooms:#{ch}", {"event", message})
    end)
  end
end
