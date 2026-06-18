defmodule PhoenixServer.UnitDirectory do
  @moduledoc """
  Tracks known units and participating users for in-app discovery.
  """

  use GenServer

  @type unit_summary :: %{unit: String.t(), user_count: non_neg_integer()}

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, %{}, name: __MODULE__)
  end

  @spec register_user(String.t(), String.t(), String.t(), String.t()) :: :ok
  def register_user(unit, user_id, rank, mos) do
    GenServer.cast(__MODULE__, {:register_user, unit, user_id, rank, mos})
  end

  @spec list_units(keyword()) :: [unit_summary()]
  def list_units(opts \\ []) do
    query = opts |> Keyword.get(:query, "") |> to_string()
    exclude_unit = opts |> Keyword.get(:exclude_unit, nil)
    GenServer.call(__MODULE__, {:list_units, query, exclude_unit})
  end

  @spec unit_exists?(String.t()) :: boolean()
  def unit_exists?(unit) do
    normalized = normalize_unit(unit)

    if normalized == "" do
      false
    else
      GenServer.call(__MODULE__, {:unit_exists, normalized})
    end
  end

  @spec list_unit_users(String.t()) :: [map()]
  def list_unit_users(unit) do
    GenServer.call(__MODULE__, {:list_unit_users, normalize_unit(unit)})
  end

  @impl true
  def init(_initial_state) do
    {:ok, %{units: %{}}}
  end

  @impl true
  def handle_cast({:register_user, unit, user_id, rank, mos}, state) do
    normalized_unit = normalize_unit(unit)
    normalized_user = normalize_user_id(user_id)

    if normalized_unit == "" or normalized_user == "" do
      {:noreply, state}
    else
      timestamp = DateTime.utc_now() |> DateTime.to_unix()

      users_for_unit =
        state
        |> get_in([:units, normalized_unit, :users])
        |> Kernel.||(%{})
        |> Map.put(normalized_user, %{
          user_id: normalized_user,
          rank: rank |> to_string() |> String.trim() |> String.upcase(),
          mos: mos |> to_string() |> String.trim() |> String.upcase(),
          seen_at: timestamp
        })

      next_state =
        state
        |> put_in([:units, normalized_unit, :users], users_for_unit)
        |> put_in([:units, normalized_unit, :updated_at], timestamp)

      {:noreply, next_state}
    end
  end

  @impl true
  def handle_call({:list_units, query, exclude_unit}, _from, state) do
    normalized_query = query |> to_string() |> String.trim() |> String.upcase()
    normalized_excluded = normalize_unit(exclude_unit)

    units =
      state
      |> Map.get(:units, %{})
      |> Enum.map(fn {unit, unit_data} ->
        users = unit_data |> Map.get(:users, %{}) |> map_size()
        %{unit: unit, user_count: users}
      end)
      |> Enum.filter(fn %{unit: unit} ->
        passes_query = normalized_query == "" or String.contains?(unit, normalized_query)
        passes_exclusion = normalized_excluded == "" or unit != normalized_excluded
        passes_query and passes_exclusion
      end)
      |> Enum.sort_by(& &1.unit)

    {:reply, units, state}
  end

  @impl true
  def handle_call({:unit_exists, normalized_unit}, _from, state) do
    exists = state |> Map.get(:units, %{}) |> Map.has_key?(normalized_unit)
    {:reply, exists, state}
  end

  @impl true
  def handle_call({:list_unit_users, normalized_unit}, _from, state) do
    users =
      state
      |> get_in([:units, normalized_unit, :users])
      |> Kernel.||(%{})
      |> Map.values()
      |> Enum.sort_by(& &1.user_id)

    {:reply, users, state}
  end

  defp normalize_unit(unit) do
    unit
    |> to_string()
    |> String.trim()
    |> String.upcase()
    |> String.replace(~r/[^A-Z0-9_-]/, "_")
  end

  defp normalize_user_id(user_id) do
    user_id
    |> to_string()
    |> String.trim()
  end
end
