# Run by the cluster tests in the governance pod, with `bin/ehos eval`, after a prelude that binds
# `action` and what it needs, administrator.exs and environment.exs. What the prelude binds is read
# from `binding()`, since this file is compiled whole and each action binds only its own. The
# release is not started there, so the poller does not run in it: the governance server's own
# poller moves what this decides. It opens the repository itself, as Ehos.Release does, and starts
# Ehos.PubSub, which a decision broadcasts its moves on. It prints one line, `DEPLOYMENTS <json>`.
#
# - `"deploy"`, with `environment`, `image` and `manifest`: deploys the image there with the
#   manifest as an administrator, through `Ehos.Deployments.deploy/5` as the console does, in an
#   environment served by `shared` (environment.exs). Prints the deployment.
# - `"abandon"`, with the same: decides the deployment as `"deploy"` does, then its writer dies
#   before it writes anything, so the deployment stays pending and its objects unwritten until the
#   poller finds it (D-65). Prints the deployment, pending.
# - `"states"`, with `ids`: each deployment's state and failure, by id.

alias Ehos.Accounts.Scope
alias Ehos.Deployments
alias Ehos.Deployments.Deployment
alias Ehos.Repo

defmodule Ehos.ClusterTest.DyingWriter do
  # The writer's cluster: it dies at the first write, once the decision has committed.
  @behaviour Ehos.Deployments.Cluster

  @impl true
  def apply_application(_name), do: exit(:killed)

  @impl true
  def apply_deployment(_spec), do: exit(:killed)

  @impl true
  def deployment_spec(_name), do: exit(:killed)

  @impl true
  def deployment_objects, do: exit(:killed)
end

given = Map.new(binding())

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

listed = fn %Deployment{} = deployment ->
  Map.take(deployment, [:id, :state, :failure, :image, :image_digest, :object, :inserted_at])
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    case given.action do
      "states" ->
        import Ecto.Query, only: [from: 2]

        Repo.all(from d in Deployment, where: d.id in ^given.ids)
        |> Map.new(&{&1.id, listed.(&1)})
        |> Jason.encode!()

      deciding when deciding in ["deploy", "abandon"] ->
        admin = Scope.for_person(administrator.())
        there = served_by_shared.(admin, given.environment)

        if deciding == "abandon",
          do: Application.put_env(:ehos, :deployments_cluster, Ehos.ClusterTest.DyingWriter)

        decided =
          try do
            Deployments.deploy(admin, there, given.image, given.manifest)
          catch
            :exit, :killed -> :abandoned
          end

        case {deciding, decided} do
          {"deploy", {:ok, deployment}} ->
            Jason.encode!(listed.(deployment))

          {"abandon", :abandoned} ->
            import Ecto.Query, only: [from: 2]

            Repo.one!(
              from d in Deployment,
                where: d.environment_id == ^there.id,
                order_by: [desc: d.inserted_at],
                limit: 1
            )
            |> listed.()
            |> Jason.encode!()

          {_action, other} ->
            raise "the deployment was not decided as #{deciding} expects: #{inspect(other)}"
        end
    end
  end)

IO.puts("DEPLOYMENTS " <> printed)
