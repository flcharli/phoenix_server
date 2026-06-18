defmodule PhoenixServer.ReportStore do
  use Agent

  @max_reports 200

  def start_link(_opts \\ []) do
    Agent.start_link(
      fn -> %{next_report_numbers: %{"SITREP" => 1, "LACE" => 1}, reports: []} end,
      name: __MODULE__
    )
  end

  def next_report_number(report_kind) do
    Agent.get_and_update(__MODULE__, fn state ->
      normalized_kind =
        report_kind
        |> to_string()
        |> String.trim()
        |> String.upcase()

      counters = Map.get(state, :next_report_numbers, %{})
      next_number = Map.get(counters, normalized_kind, 1)
      updated_counters = Map.put(counters, normalized_kind, next_number + 1)

      {next_number, Map.put(state, :next_report_numbers, updated_counters)}
    end)
  end

  def add_report(report_payload, unit \\ nil) when is_map(report_payload) do
    Agent.update(__MODULE__, fn state ->
      unit_value = normalize_unit(unit || Map.get(report_payload, :unit) || Map.get(report_payload, "unit"))

      payload_with_unit =
        report_payload
        |> Map.put(:unit, unit_value)

      updated_reports =
        [payload_with_unit | Map.get(state, :reports, [])]
        |> Enum.take(@max_reports)

      Map.put(state, :reports, updated_reports)
    end)
  end

  def list_reports(destination_channel, unit \\ "DEFAULT") do
    normalized_unit = normalize_unit(unit)
    normalized_destination =
      destination_channel
      |> to_string()
      |> String.trim()
      |> String.upcase()

    Agent.get(__MODULE__, fn state ->
      state
      |> Map.get(:reports, [])
      |> Enum.filter(fn report ->
        report_destination =
          Map.get(report, :channel) || Map.get(report, "channel")

        report_unit = Map.get(report, :unit) || Map.get(report, "unit")

        destination_matches =
          report_destination
          |> to_string()
          |> String.trim()
          |> String.upcase() == normalized_destination

        unit_matches =
          normalized_destination == "CHARLIE" or
            normalize_unit(report_unit) == normalized_unit

        destination_matches and unit_matches
      end)
      |> Enum.reverse()
    end)
  end

  defp normalize_unit(nil), do: "DEFAULT"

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
