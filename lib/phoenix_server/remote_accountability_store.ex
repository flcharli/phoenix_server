defmodule PhoenixServer.RemoteAccountabilityStore do
  use Agent

  @max_sessions 100

  def start_link(_opts \\ []) do
    Agent.start_link(fn -> [] end, name: __MODULE__)
  end

  def register_session(%{order_id: _order_id} = session_payload, unit \\ nil) do
    Agent.update(__MODULE__, fn sessions ->
      unit_value = normalize_unit(unit || Map.get(session_payload, :unit) || Map.get(session_payload, "unit"))

      [session_payload
       |> Map.put(:acked_by, MapSet.new())
       |> Map.put(:status, "OPEN")
       |> Map.put(:unit, unit_value) | sessions]
      |> Enum.take(@max_sessions)
    end)
  end

  def ack(order_id, user_id, unit \\ nil) when is_binary(order_id) and is_binary(user_id) do
    normalized_unit = normalize_unit(unit)

    Agent.get_and_update(__MODULE__, fn sessions ->
      case split_by_order_id(sessions, order_id, normalized_unit) do
        {nil, _rest} ->
          {{:error, :not_found}, sessions}

        {session, rest} ->
          acked_by = Map.get(session, :acked_by, MapSet.new())

          if MapSet.member?(acked_by, user_id) do
            {{:ok, session, false}, [session | rest]}
          else
            updated = Map.put(session, :acked_by, MapSet.put(acked_by, user_id))
            {{:ok, updated, true}, [updated | rest]}
          end
      end
    end)
  end

  def end_session(order_id, ended_by, unit \\ nil) when is_binary(order_id) and is_binary(ended_by) do
    normalized_unit = normalize_unit(unit)

    Agent.get_and_update(__MODULE__, fn sessions ->
      case split_by_order_id(sessions, order_id, normalized_unit) do
        {nil, _rest} ->
          {{:error, :not_found}, sessions}

        {%{status: "ENDED"} = session, rest} ->
          {{:error, :already_ended, session}, [session | rest]}

        {session, rest} ->
          updated =
            session
            |> Map.put(:status, "ENDED")
            |> Map.put(:ended_by, ended_by)
            |> Map.put(:ended_at, DateTime.utc_now() |> DateTime.to_unix())

          {{:ok, updated}, [updated | rest]}
      end
    end)
  end

  defp split_by_order_id(sessions, order_id, unit) do
    case Enum.split_with(sessions, fn session ->
           session.order_id == order_id and
             (is_nil(unit) or normalize_unit(Map.get(session, :unit)) == unit)
         end) do
      {[], rest} -> {nil, rest}
      {[session | _], rest} -> {session, rest}
    end
  end

  defp normalize_unit(nil), do: nil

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
