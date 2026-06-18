defmodule PhoenixServer.MedevacSupervisor do
  use GenServer

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, [], Keyword.put_new(opts, :name, __MODULE__))
  end

  def request_medevac(unit, requester, original_text) do
    GenServer.call(__MODULE__, {:request, normalize_unit(unit), requester, original_text})
  end

  def handle_complete(unit, user, text) do
    GenServer.cast(__MODULE__, {:complete, normalize_unit(unit), user, text})
  end

  def init([]) do
    {:ok, %{sessions: %{}, next_medevac_number: 1}}
  end

  def handle_call({:request, unit, requester, text}, _from, state) do
    id = "MED-" <> Integer.to_string(Map.get(state, :next_medevac_number, 1))

    session = %{
      id: id,
      unit: unit,
      requester: requester,
      text: text,
      status: "OPEN"
    }

    new_state =
      state
      |> put_in([:sessions, id], session)
      |> Map.put(:next_medevac_number, Map.get(state, :next_medevac_number, 1) + 1)

    {:reply, {:ok, id}, new_state}
  end

  def handle_cast({:complete, unit, user, _text}, state) do
    sessions = Map.get(state, :sessions, %{})

    # Find most recent open MEDEVAC request for this unit.
    done =
      sessions
      |> Enum.filter(fn {_, s} -> s.status == "OPEN" and normalize_unit(Map.get(s, :unit)) == unit end)

    latest_id = List.last(done) && elem(List.last(done), 0)

    if latest_id do
      broadcast_all(unit, "[#{latest_id}] MEDEVAC COMPLETE - Reported by #{user}")
      {:noreply, put_in(state, [:sessions, latest_id], %{Map.get(sessions, latest_id) | status: "COMPLETE"})}
    else
      {:noreply, state}
    end
  end

  defp broadcast_msg(unit, to, text, id) do
    topics = if is_list(to), do: to, else: [to]

    Enum.each(topics, fn topic ->
      Phoenix.PubSub.broadcast(
        PhoenixServer.PubSub,
        "rooms:#{normalize_unit(unit)}:#{topic}",
        {"event", %{type: "medevac_alert", text: text, medevac_id: id}}
      )
    end)
  end

  defp broadcast_all(unit, text) do
    ["ROMEO", "LIMA", "CHARLIE", "DELTA"] |> Enum.each(&broadcast_msg(unit, &1, text, nil))
  end

  defp normalize_unit(unit) do
    unit
    |> to_string()
    |> String.trim()
    |> String.upcase()
    |> case do
      "" -> "DEFAULT"
      value -> value
    end
  end
end
