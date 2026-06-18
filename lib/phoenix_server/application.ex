defmodule PhoenixServer.Application do
  use Application

  @impl true
  def start(_type, _args) do
    children = [
      {Phoenix.PubSub, name: PhoenixServer.PubSub},
      PhoenixServer.OrderStore,
      PhoenixServer.ReportStore,
      PhoenixServer.RemoteAccountabilityStore,
      PhoenixServer.TaskFlowStore,
      PhoenixServer.UnitDirectory,
      PhoenixServer.MedevacSupervisor,
      PhoenixServer.AccountabilitySupervisor,
      PhoenixServerWeb.Endpoint
    ]

    opts = [strategy: :one_for_one, name: PhoenixServer.Supervisor]
    Supervisor.start_link(children, opts)
  end

  @impl true
  def config_change(changed, _new, removed) do
    PhoenixServerWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
