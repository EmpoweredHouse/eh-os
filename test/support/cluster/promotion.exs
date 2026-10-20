# Run by test/cluster/promotion_test.exs in the governance pod, with `bin/ehos eval`, after a prelude
# that binds `action` and what it needs, administrator.exs and environment.exs. What the prelude
# binds is read from `binding()`, since this file is compiled whole and each action binds only its
# own. The release is not started there: it opens the repository itself, as Ehos.Release does, and
# starts Ehos.PubSub, which a decision broadcasts its moves on. It prints one line,
# `PROMOTION <json>`.
#
# Everything goes through the functions the console calls, so each is decided and recorded as it is
# there:
#
# - `"promote"`, with `production`, `image` and `manifest` (an `ehos.manifest/v2`): in the
#   production environment `production`, served by `shared` (environment.exs), deploys the image
#   directly as the platform's administrator, which D-105 refuses; then takes ledger's candidate
#   (environment.exs), which the administrator deployed, asks to promote it there as the
#   administrator, approves it as the administrator, which four eyes refuses, and approves it as
#   ledger's process owner, `promotion-owner@ehos.test`, invited on the first run and bound
#   `ehos.process_owner` on ledger and `ehos.registrar` on ledger in `production`, as the
#   generated guide has the administrator bind them (D-119). Prints whether four eyes holds, each
#   outcome, the candidate's and production's deployments, and the audit record's decisions on
#   them since the action began.
# - `"expire"`, with `ephemeral`, `image` and `manifest`: makes `ephemeral`, an ephemeral
#   environment of ledger's from the template `candidates` (environment.exs), deploys the image
#   there as the administrator and waits until it is active, then sets its expiry a minute in the
#   past and has the governance plane take it down as its expirer does (`Environments.expire/2`,
#   D-98, D-100). Prints the outcome, the environment's removal and the audit record's decision.
# - `"remove"`, with `ephemeral`: removes that environment, as its application's deployer would.
#   Prints whether it was, or why it was refused, so a test's exit does not fail on it.

import Ecto.Query, only: [from: 2]

alias Ehos.Accounts
alias Ehos.Accounts.Scope
alias Ehos.Applications.Application, as: App
alias Ehos.Audit.Event
alias Ehos.Deployments
alias Ehos.Environments
alias Ehos.Environments.Environment
alias Ehos.Promotions
alias Ehos.Repo
alias Ehos.RoleBindings

given = Map.new(binding())

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

# The decisions on `actions` recorded since `since`, oldest first, as the test reads them.
decisions = fn actions, since, keep ->
  Repo.all(
    from e in Event,
      where: e.action in ^actions and e.occurred_at >= ^since,
      order_by: e.occurred_at
  )
  |> Enum.filter(keep)
  |> Enum.map(fn event ->
    %{
      action: event.action,
      outcome: event.outcome,
      reason: event.reason,
      actor_id: event.actor_id,
      environment_id: event.environment_id
    }
  end)
end

deployment = fn d ->
  Map.take(d, [:id, :state, :image, :image_digest, :manifest_digest, :environment_id, :object])
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    admin = Scope.for_person(administrator.())
    since = DateTime.utc_now()

    result =
      case given.action do
        "promote" ->
          production = served_by_shared.(admin, given.production)

          # D-105: production is reached by promotion alone, whoever asks.
          direct =
            case Deployments.deploy(admin, production, given.image, given.manifest) do
              {:ok, made} -> %{deployed: made.id}
              {:error, reason} -> %{refused: inspect(reason)}
            end

          candidate = candidate.(admin, given.manifest, given.image)
          application = Repo.get!(App, candidate.application_id)

          email = "promotion-owner@ehos.test"
          owner = Accounts.get_person_by_email(email) || invite.(email)

          for {role, where} <- [
                {"ehos.process_owner", {:application, application.id}},
                {"ehos.registrar", {:application, application.id, production.id}}
              ] do
            case RoleBindings.bind(admin, owner.id, role, where) do
              {:ok, _binding} -> :ok
              {:error, :already_bound} -> :ok
            end
          end

          {:ok, promotion} =
            Promotions.request(admin, application.name, candidate.id, production.name)

          own =
            case Promotions.approve(admin, promotion.id) do
              {:ok, _approved} -> %{approved: true}
              {:error, reason} -> %{refused: inspect(reason)}
            end

          {:ok, approved} = Promotions.approve(Scope.for_person(owner), promotion.id)

          %{
            four_eyes: Promotions.four_eyes?(),
            direct: direct,
            own_approval: own,
            promotion: %{id: approved.id, state: approved.state},
            owner_id: owner.id,
            administrator_id: admin.person.id,
            candidate: deployment.(candidate),
            production: deployment.(approved.deployment),
            production_id: production.id,
            decisions:
              decisions.(
                ["deployment.deploy", "promotion.request", "promotion.approve"],
                since,
                # A direct deployment is refused before it is scoped to the environment, which its
                # details name.
                &(&1.environment_id == production.id or
                    &1.details["environment"] == production.name)
              )
          }

        "expire" ->
          {_candidates, version} = candidate_environment.(admin, given.manifest)
          application = Repo.get!(App, version.application_id)

          environment =
            case Environments.create_ephemeral(admin, %{
                   "name" => given.ephemeral,
                   "application" => application.name,
                   "template" => "candidates"
                 }) do
              {:ok, created} -> created
              {:error, reason} -> raise "#{given.ephemeral} was refused: #{inspect(reason)}"
            end

          deployed =
            case Deployments.deploy(admin, environment, given.image, given.manifest) do
              {:ok, made} -> active.(made)
              {:error, reason} -> raise "ledger was refused there: #{inspect(reason)}"
            end

          due =
            environment
            |> Ecto.Changeset.change(
              expires_at: DateTime.add(DateTime.utc_now(:second), -60, :second)
            )
            |> Repo.update!()

          expired =
            case Environments.expire(due) do
              {:ok, gone} -> %{removed_at: gone.removed_at}
              {:error, reason} -> %{refused: inspect(reason)}
            end

          %{
            deployment: deployment.(deployed),
            expired: expired,
            current: Environments.get_environment_by_name(given.ephemeral) != nil,
            decisions:
              decisions.(
                ["environment.expire"],
                since,
                &(&1.details["name"] == given.ephemeral)
              )
          }

        "remove" ->
          case Environments.get_environment_by_name(given.ephemeral) do
            nil ->
              %{removed: false}

            %Environment{} = environment ->
              case Environments.remove(admin, environment, given.ephemeral) do
                {:ok, _removed} -> %{removed: true}
                {:error, reason} -> %{refused: inspect(reason)}
              end
          end
      end

    Jason.encode!(result)
  end)

IO.puts("PROMOTION " <> printed)
