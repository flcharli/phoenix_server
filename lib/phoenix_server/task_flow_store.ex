defmodule PhoenixServer.TaskFlowStore do
  use Agent

  @max_tasks 200

  def start_link(_opts \\ []) do
    Agent.start_link(fn -> [] end, name: __MODULE__)
  end

  def register_task(%{task_id: task_id} = task_payload, unit \\ nil) when is_binary(task_id) do
    Agent.update(__MODULE__, fn tasks ->
      unit_value = normalize_unit(unit || Map.get(task_payload, :unit) || Map.get(task_payload, "unit"))
      payload_with_unit = Map.put(task_payload, :unit, unit_value)

      [payload_with_unit |
       Enum.reject(tasks, fn task ->
         task.task_id == task_id and normalize_unit(Map.get(task, :unit)) == unit_value
       end)]
      |> Enum.take(@max_tasks)
    end)
  end

  def list_tasks(unit \\ "DEFAULT") do
    normalized_unit = normalize_unit(unit)

    Agent.get(__MODULE__, fn tasks ->
      tasks
      |> Enum.filter(&(normalize_unit(Map.get(&1, :unit)) == normalized_unit))
      |> Enum.reverse()
    end)
  end

  def latest_open_task(channel \\ "TANGO", unit \\ "DEFAULT") do
    normalized_unit = normalize_unit(unit)

    Agent.get(__MODULE__, fn tasks ->
      Enum.find(tasks, fn task ->
        task.channel == channel and task.status == "OPEN" and
          normalize_unit(Map.get(task, :unit)) == normalized_unit
      end)
    end)
  end

  def get_task(task_id, unit \\ "DEFAULT") when is_binary(task_id) do
    normalized_unit = normalize_unit(unit)

    Agent.get(__MODULE__, fn tasks ->
      Enum.find(tasks, &(&1.task_id == task_id and normalize_unit(Map.get(&1, :unit)) == normalized_unit))
    end)
  end

  def complete_task(task_id, completed_by, unit \\ "DEFAULT")
      when is_binary(task_id) and is_binary(completed_by) do
    normalized_unit = normalize_unit(unit)

    Agent.get_and_update(__MODULE__, fn tasks ->
      case Enum.find(tasks, &(&1.task_id == task_id and normalize_unit(Map.get(&1, :unit)) == normalized_unit)) do
        nil ->
          {{:error, :not_found}, tasks}

        %{status: "COMPLETE"} = task ->
          {{:error, :already_completed, task}, tasks}

        task ->
          updated =
            task
            |> Map.put(:status, "COMPLETE")
            |> Map.put(:completed_by, completed_by)
            |> Map.put(:completed_at, DateTime.utc_now() |> DateTime.to_unix())

          new_tasks =
            [updated |
             Enum.reject(tasks, fn task ->
               task.task_id == task_id and normalize_unit(Map.get(task, :unit)) == normalized_unit
             end)]
          {{:ok, updated}, new_tasks}
      end
    end)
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
