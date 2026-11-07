# Run by the cluster tests in the governance pod, with `bin/ehos eval`, after a prelude that binds
# `action` and what it needs, administrator.exs and environment.exs. What the prelude binds is read
# from `binding()`, since this file is compiled whole and each action binds only its own. The
# release is not started there, so the poller does not run in it: the governance server's own
# poller moves what this decides. It opens the repository itself, as Ehos.Release does, and starts
# Ehos.PubSub, which a decision broadcasts its moves on. It prints one line, `DEPLOYMENTS <json>`.
#
# - `"deploy"`, with `environment`, `image` and `manifest`: deploys the image there with the
#   manifest as an administrator, through `Ehos.Deployments.deploy/5` as the console does, in an
#   ephemeral environment of no application served by `trial` (environment.exs): what is tested is
#   how a deployment moves, which is the same in production, where only a promotion deploys
#   (D-105). Prints the deployment.
# - `"abandon"`, with the same: decides the deployment as `"deploy"` does, then its writer dies
#   before it writes anything, so the deployment stays pending and its objects unwritten until the
#   poller finds it (D-65). Prints the deployment, pending.
# - `"unbound"`, with the same: deploys the image as `"deploy"` does, but in `environment` of the
#   type ephemeral with no resource bound, made if it is not there and kept for the next run, so
#   that the database the manifest asks for cannot be bound (FM-28). Prints the refusal, the audit
#   record's event for it, and how many deployments the environment has.
# - `"states"`, with `ids`: each deployment's state and failure, by id.
# - `"remove"`, with `environment`: removes it as the release command does, taking it down whole
#   (D-133), when it is there. Prints whether it was.

alias Ehos.Accounts.Scope
alias Ehos.Audit.Event
alias Ehos.Deployments
alias Ehos.Deployments.Deployment
alias Ehos.Environments
alias Ehos.Repo
alias Ehos.Resources

given = Map.new(binding())

# The writer's cluster for "abandon": it dies at the first write, once the decision has
# committed. The release chose Ehos.Deployments.ClusterImpl when it was built (D-160), so this VM,
# which ends with the script and serves no one, replaces that module itself (#1216).
dying_writer =
  quote do
    defmodule Ehos.Deployments.ClusterImpl do
      @behaviour Ehos.Deployments.Cluster

      @impl true
      def apply_application(_name), do: exit(:killed)

      @impl true
      def apply_deployment(_spec), do: exit(:killed)

      @impl true
      def deployment_spec(_name), do: exit(:killed)

      @impl true
      def deployment_objects, do: exit(:killed)

      @impl true
      def delete_deployment(_name), do: exit(:killed)
    end
  end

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

      "remove" ->
        case Environments.get_environment_by_name(given.environment) do
          nil ->
            Jason.encode!(%{removed: false})

          there ->
            case Ehos.EnvironmentLifecycle.remove(Scope.release(), there, nil) do
              {:ok, _removed} -> Jason.encode!(%{removed: true})
              refused -> raise "#{given.environment} was not removed: #{inspect(refused)}"
            end
        end

      "unbound" ->
        import Ecto.Query, only: [from: 2]

        admin = Scope.for_person(administrator.())

        there =
          case Environments.get_environment_by_name(given.environment) do
            nil ->
              # D-98: one that belongs to no application, as only the release command makes.
              {:ok, created} =
                Ehos.EnvironmentLifecycle.create(Scope.release(), %{
                  name: given.environment,
                  type: "ephemeral"
                })

              created

            existing ->
              kept.(existing)
          end

        if Resources.bindings(there) != [],
          do: raise("#{given.environment} has a resource bound, so its database could be bound")

        # The environment, and its refusals, are kept from run to run: only this one's counts, by
        # the database's clock, which stamps the refusal.
        %{rows: [[before]]} = Repo.query!("SELECT clock_timestamp()")

        refusal =
          case Deployments.deploy(admin, there, given.image, given.manifest) do
            {:error, reason} -> reason
            other -> raise "the deployment was not refused: #{inspect(other)}"
          end

        event =
          Repo.one!(
            from e in Event,
              where:
                e.action == "deployment.deploy" and e.outcome == :refused and
                  fragment("?->>'environment'", e.details) == ^there.name and
                  e.occurred_at >= ^before,
              order_by: [desc: e.occurred_at],
              limit: 1
          )

        Jason.encode!(%{
          refusal: refusal,
          event: Map.take(event, [:reason, :details, :occurred_at]),
          deployments:
            Repo.aggregate(from(d in Deployment, where: d.environment_id == ^there.id), :count)
        })

      deciding when deciding in ["deploy", "abandon"] ->
        # A writer renamed since would leave the real one in place, and the deployment written:
        # refused before anything is made.
        if deciding == "abandon" and
             Ehos.Deployments.Cluster.current() != Ehos.Deployments.ClusterImpl,
           do:
             raise("the release writes deployments with another module than this script replaces")

        admin = Scope.for_person(administrator.())
        there = served_by_trial.(admin, given.environment)

        if deciding == "abandon" do
          Code.put_compiler_option(:ignore_module_conflict, true)
          Code.compile_quoted(dying_writer)
        end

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
