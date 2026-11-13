defmodule Ehos.Operator.SessionRoleController do
  @moduledoc """
  Watches the sessions' roles' `DatabaseRole`s in `ehos-data`, by their session label (D-171), so
  that what CloudNativePG says of a role reaches its session at once: each change reconciles the
  role's `EhosSession`.

  The periodic list, every 30 seconds, reconciles no session, which its own periodic pass does. A
  role whose `EhosSession` is gone is ended and dropped (`Ehos.Operator.SessionRole.finish/3`):
  each such role is seen when the operator starts, at the periodic list every 30 seconds, and at
  each change of its object.
  """

  use Bonny.ControllerV2

  require Logger

  alias Bonny.Axn
  alias Ehos.Operator.{Binding, Environment, Kube, Session, SessionController, SessionRole}

  step(:handle_event)

  @doc "The watch this controller is given: the operator's `DatabaseRole`s that name a session."
  @spec query() :: K8s.Operation.t()
  def query do
    {managed_by, operator} = Environment.managed_by()

    K8s.Client.watch("postgresql.cnpg.io/v1", "DatabaseRole", namespace: Binding.data_namespace())
    |> K8s.Selector.label(%{managed_by => operator})
    |> K8s.Selector.label_exists(Session.session_label())
  end

  @doc false
  @spec handle_event(Axn.t(), keyword()) :: Axn.t()
  def handle_event(%Axn{action: action, resource: role} = axn, _opts)
      when action in [:add, :modify, :reconcile, :delete] do
    name = get_in(role, ["metadata", "labels", Session.session_label()])

    case session(axn.conn, name) do
      # The session's own periodic pass covers it: the periodic list here only finds orphans.
      {:ok, _session} when action == :reconcile ->
        :ok

      {:ok, session} ->
        Bonny.Operator.run({:reconcile, session}, {SessionController, []}, axn.operator, axn.conn)

      :gone when action != :delete ->
        orphan_finished(axn.conn, role)

      :gone ->
        :ok

      {:error, message} ->
        Logger.warning("Reading the session #{name}: #{message}")
    end

    axn
  end

  def handle_event(axn, _opts), do: axn

  defp session(conn, name) when is_binary(name) do
    case Kube.current().get(
           conn,
           "#{Ehos.Cluster.group()}/v1alpha1",
           "EhosSession",
           Ehos.Cluster.namespace(),
           name
         ) do
      {:ok, session} -> {:ok, session}
      {:error, :not_found} -> :gone
      {:error, reason} -> {:error, Ehos.Cluster.describe(reason)}
    end
  end

  defp session(_conn, _name), do: :gone

  defp orphan_finished(conn, %{"metadata" => %{"name" => name}}) do
    case SessionRole.finish(conn, name, DateTime.utc_now()) do
      :dropped ->
        :ok

      {_step, what} ->
        Logger.info("The role of the session #{name}, which is gone, is ending: #{what} (D-171).")
    end
  end
end
