defmodule PhoenixServer.OrderStore do
  use Agent

  @max_orders 100

  def start_link(_opts \\ []) do
    Agent.start_link(fn -> %{orders: [], next_order_number: 1} end, name: __MODULE__)
  end

  def next_order_id do
    Agent.get_and_update(__MODULE__, fn state ->
      next_number = Map.get(state, :next_order_number, 1)
      {"ORD-#{next_number}", Map.put(state, :next_order_number, next_number + 1)}
    end)
  end

  def add_order(order_payload, unit \\ nil) when is_map(order_payload) do
    Agent.update(__MODULE__, fn state ->
      unit_value = normalize_unit(unit || Map.get(order_payload, :unit) || Map.get(order_payload, "unit"))
      payload_with_unit = Map.put(order_payload, :unit, unit_value)

      updated_orders =
        [payload_with_unit | Map.get(state, :orders, [])]
        |> Enum.take(@max_orders)

      Map.put(state, :orders, updated_orders)
    end)
  end

  def list_orders(unit \\ "DEFAULT") do
    normalized_unit = normalize_unit(unit)

    Agent.get(__MODULE__, fn state ->
      state
      |> Map.get(:orders, [])
      |> Enum.filter(&(normalize_unit(Map.get(&1, :unit) || Map.get(&1, "unit")) == normalized_unit))
      |> Enum.reverse()
    end)
  end

  def add_ack(order_id, user_id, unit \\ nil) when is_binary(order_id) and is_binary(user_id) do
    normalized_unit = normalize_unit(unit)

    Agent.update(__MODULE__, fn state ->
      updated_orders =
        state
        |> Map.get(:orders, [])
        |> Enum.map(fn order ->
        matches_order_id =
          Map.get(order, :order_id) == order_id or Map.get(order, "order_id") == order_id

        matches_unit =
          is_nil(normalized_unit) or
            normalize_unit(Map.get(order, :unit) || Map.get(order, "unit")) == normalized_unit

          if matches_order_id and matches_unit do
            acked_by =
              order
              |> get_order_field("acked_by")
              |> List.wrap()

            updated_acked_by =
              if user_id in acked_by do
                acked_by
              else
                acked_by ++ [user_id]
              end

            order
            |> put_order_field("acked_by", updated_acked_by)
            |> put_order_field("ack_count", length(updated_acked_by))
          else
            order
          end
        end)

      Map.put(state, :orders, updated_orders)
    end)
  end

  defp get_order_field(order, key) do
    Map.get(order, key) || Map.get(order, String.to_atom(key))
  end

  defp put_order_field(order, key, value) do
    cond do
      Map.has_key?(order, key) -> Map.put(order, key, value)
      Map.has_key?(order, String.to_atom(key)) -> Map.put(order, String.to_atom(key), value)
      true -> Map.put(order, key, value)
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
