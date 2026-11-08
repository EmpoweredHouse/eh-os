# Run by test/cluster/compute_test.exs in the governance pod, with `bin/ehos eval`, after a prelude
# that binds `action` and what it needs, administrator.exs and environment.exs. What the prelude
# binds is read from `binding()`, since this file is compiled whole and each action binds only its
# own. The release is not started there: it opens the repository itself, as Ehos.Release does, and
# starts Ehos.PubSub, which a decision broadcasts its moves on. It prints one line,
# `COMPUTE <json>`.
#
# Everything goes through the functions the console calls, so each is decided and recorded as it is
# there (D-143):
#
# - `"refuse"`, with `run` (a number unique to the run), `image` and `manifest` (an
#   `ehos.manifest/v8` whose workload asks for 1Gi of memory): the ephemeral environment
#   `ledger-small-<run>`, made from the template `candidates`, which names no quota of its own and
#   so has the chart's ephemeral one, refuses the deployment. Prints the refusal and the reasons it
#   was recorded with. Ledger's environments of these names that an interrupted run left over an
#   hour ago are removed first, since an application may have only three ephemeral environments
#   (D-98).
# - `"run"`, with `production`, `run`, `image` and `manifest`, once the operator has made
#   `ledger-small-<run>`, since one removed while it is still being made can leave its namespace
#   behind (#1058):
#   - `ledger-small-<run>` is removed;
#   - the template `compute`, given a quota of its own within `environments.ephemeral.ceiling`,
#     makes `ledger-compute-<run>`, where the image is deployed and becomes active: the candidate;
#   - the production environment `production`, served by `shared` (environment.exs), given a quota
#     of its own too narrow for it, refuses the candidate's promotion; given a wider one, within
#     `environments.ceiling`, it takes it, approved by ledger's process owner as environment.exs's
#     `approved` has it, and the deployment becomes active.
#
#   Prints the promotion's refusal, the candidate's and production's deployments, the quota
#   production was given, and the audit record's decisions on production's quota since the action
#   began. Production's quota is narrowed again each run, so each shows the refusal.
#
#   The names are new each run: a removed environment's database binding, and so its schema's
#   name, stays until the operator has taken its data down.
# - `"remove"`, with `run`: removes `ledger-small-<run>` and `ledger-compute-<run>` where they are,
#   as their application's deployer would. Prints whether they were.

import Ecto.Query, only: [from: 2]

alias Ehos.Accounts.Scope
alias Ehos.Applications
alias Ehos.Audit.Event
alias Ehos.Deployments
alias Ehos.Environments
alias Ehos.Environments.Templates
alias Ehos.Repo

given = Map.new(binding())

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

small = "ledger-small-#{given.run}"
large = "ledger-compute-#{given.run}"

# A template's own quota, within the chart's ephemeral ceiling (by default `environments.quota`):
# room for the workload's 1Gi, a second copy during a rollout, and the grants Job beside it.
template_quota = %{"requests.memory" => "3Gi", "limits.memory" => "4Gi"}
# Production's own quota: one too narrow for 1Gi with the grants Job beside it, and one within
# `environments.ceiling` (by default `environments.quota`, 4Gi) that holds it.
narrow = %{"requests.memory" => "1Gi"}
wide = %{"requests.memory" => "3Gi"}

removed = fn admin, name ->
  case Environments.get_environment_by_name(name) do
    nil -> :none
    environment -> Ehos.EnvironmentLifecycle.remove(admin, environment, environment.name)
  end
end

# A name removed just before is refused until the operator has deleted its namespace: waited for,
# up to two minutes.
created = fn admin, name, application, template ->
  attributes = %{"name" => name, "application" => application, "template" => template}

  Enum.reduce_while(1..60, nil, fn _try, _ ->
    case Ehos.EnvironmentLifecycle.create_ephemeral(admin, attributes) do
      {:ok, environment} ->
        {:halt, environment}

      {:error, :being_removed} ->
        Process.sleep(2_000)
        {:cont, nil}

      {:error, reason} ->
        raise "#{name} was refused: #{inspect(reason)}"
    end
  end) || raise "#{name} was still being removed after two minutes"
end

template_named = fn admin, name, trial ->
  template =
    Templates.get_template_by_name(name) ||
      case Templates.create(admin, %{"name" => name}) do
        {:ok, template} -> template
        {:error, reason} -> raise "the template #{name} was refused: #{inspect(reason)}"
      end

  {:ok, _binding} = Ehos.Resources.bind_template(admin, template, trial)
  template
end

refusal = fn
  {:error, reason, opts} -> %{reason: inspect(reason), details: Keyword.get(opts, :details)}
  {:error, reason} -> %{reason: inspect(reason)}
  {:ok, made} -> %{made: made.id}
end

# The decisions on `action` recorded since `since`, oldest first.
recorded = fn action, since ->
  Repo.all(
    from e in Event,
      where: e.action == ^action and e.occurred_at >= ^since,
      order_by: e.occurred_at,
      select: %{outcome: e.outcome, details: e.details}
  )
end

deployment = fn d ->
  Map.take(d, [:id, :state, :image, :manifest_digest, :environment_id, :object])
end

# The candidate deployed in `large`, active; a refusal raises with the reasons it recorded.
deployed_in_large = fn admin, in_large, since ->
  case Deployments.deploy(admin, in_large, given.image, given.manifest) do
    {:ok, made} ->
      active.(made)

    {:error, reason} ->
      why =
        for %{outcome: :refused, details: %{"environment" => ^large} = details} <-
              recorded.("deployment.deploy", since),
            do: details

      raise "the candidate was refused: #{inspect(reason)}, #{inspect(why)}"
  end
end

approved_active = fn admin, candidate, production ->
  case approved.(admin, candidate, production) do
    {:ok, made} -> active.(made)
    {:error, reason} -> raise "the promotion was refused: #{inspect(reason)}"
  end
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    admin = Scope.for_person(administrator.())
    since = DateTime.utc_now()

    result =
      case given.action do
        "refuse" ->
          {:ok, version, _known} = Applications.submit_manifest(admin, given.manifest)
          application = Repo.get!(Applications.Application, version.application_id)

          # Older than a run may last, its waits and the tests after it together, so no running
          # one loses its own; ledger's alone, named as a run names them.
          started_before = DateTime.add(DateTime.utc_now(), -60, :minute)

          for %{type: :ephemeral, name: name} = leftover <- Environments.list_environments(),
              leftover.application_id == application.id,
              name =~ ~r/\Aledger-(small|compute)-[0-9]+\z/,
              DateTime.before?(leftover.inserted_at, started_before) do
            Ehos.EnvironmentLifecycle.remove(admin, leftover, leftover.name)
          end

          trial = classified_trial.(admin)

          # The chart's ephemeral quota holds no 1Gi workload beside the grants Job.
          template_named.(admin, "candidates", trial)
          in_small = created.(admin, small, application.name, "candidates")

          small_refused =
            refusal.(Deployments.deploy(admin, in_small, given.image, given.manifest))

          # The reasons the decision recorded, which the refusal itself does not carry.
          small_reasons =
            recorded.("deployment.deploy", since)
            |> Enum.filter(&(&1.outcome == :refused and &1.details["environment"] == small))
            |> Enum.flat_map(&(&1.details["room"] || []))

          %{small_refused: small_refused, small_reasons: small_reasons}

        "run" ->
          {:ok, version, _known} = Applications.submit_manifest(admin, given.manifest)
          application = Repo.get!(Applications.Application, version.application_id)
          trial = classified_trial.(admin)

          # The first is removed once the operator has made it (the test waits for that), so the
          # run holds one of ledger's three at a time.
          {:ok, _removed} = removed.(admin, small)

          # A template of its own, its quota raised through EHOS.
          template = template_named.(admin, "compute", trial)
          {:ok, template} = Templates.update(admin, template, %{"quota" => template_quota})
          in_large = created.(admin, large, application.name, template.name)

          candidate = deployed_in_large.(admin, in_large, since)

          production = served_by_shared.(admin, given.production)

          {:ok, _narrowed} =
            Ehos.EnvironmentLifecycle.set_quota(admin, production, %{"quota" => narrow})

          narrow_promotion = refusal.(approved.(admin, candidate, production))

          {:ok, %{environment: widened}} =
            Ehos.EnvironmentLifecycle.set_quota(admin, production, %{"quota" => wide})

          promoted = approved_active.(admin, candidate, production)

          %{
            template_quota: template.quota,
            candidate: deployment.(candidate),
            candidate_environment: large,
            narrow_promotion: narrow_promotion,
            production_quota: widened.quota,
            production: deployment.(promoted),
            quota_decisions:
              Enum.filter(
                recorded.("environment_quota.set", since),
                &(&1.details["environment_id"] == production.id)
              )
          }

        "remove" ->
          left =
            for name <- [small, large],
                result = removed.(admin, name),
                not match?({:ok, _removed}, result) and result != :none,
                do: "#{name}: #{inspect(result)}"

          if left == [], do: %{removed: true}, else: %{removed: false, why: Enum.join(left, "; ")}
      end

    Jason.encode!(result)
  end)

IO.puts("COMPUTE " <> printed)
