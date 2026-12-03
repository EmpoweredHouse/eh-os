# Read before every script the cluster tests run in the governance pod, after administrator.exs
# (Ehos.Dev.ServerCheck.governance_eval/4). It binds the functions below, which need the repository
# the script opens:
#
# - `served_by_shared.(admin, name)` is the environment `name`, of the type production, with the
#   chart's PostgreSQL instance `shared` as its default database and no binding of ledger's own
#   there to another instance. `shared` is classified to serve production (D-57) unless it is
#   already; an instance classified otherwise stops the script, since a class is set once. What a
#   cluster has already, from an earlier run, is used again.
# The ephemeral environments these make count against the installation's six (D-98): `unbound`
# (deployments.exs), `moves-<run>` and `failing-<run>` (served_by_trial, for
# deployment_status_test.exs and telemetry_test.exs, each removed when its test ends), and ledger's
# candidate environment, leaving room for isolation's or
# promotion_test.exs's, which never run at once, and for browser_sign_in.exs's, which it removes
# once its candidate is promoted, and for compute_test.exs's, one at a time, which it removes when
# its run ends, as utility_service_test.exs removes `converter-candidate` (and
# `converter-caller-candidate` as soon as its caller is promoted, and `converter-caller-preview`
# when its test ends); no two of these modules run at once. deployment_status_test.exs and
# landscape_test.exs make their own each run and remove it when done (D-133).
#
# - `kept.(environment)` is `environment`, one of no application kept from run to run, extended
#   to the installation's default life from now: the release command gives it an expiry (D-133),
#   and a run must not see it expire, or find its name still being removed, as it uses it.
#
# - `served_by_trial.(admin, name)` is the environment `name`, ephemeral and of no application, as
#   only the release command makes one (D-98), with `trial` as its default database: where the
#   tests of how a deployment moves deploy, since only a promotion deploys to production (D-105).
# - `created_ephemeral.(admin, attributes)` is a new ephemeral environment, as
#   `EnvironmentLifecycle.create_ephemeral/2` makes it from `attributes`. One a run just before
#   removed, as browser_sign_in.exs removes its own, is refused until the operator has deleted its
#   namespace: waited for, up to two minutes.
# - `candidate.(admin, manifest, image)` is a candidate of the manifest's application (D-105): the
#   image deployed with it in the ephemeral environment `<application>-candidate`, made from the
#   template `candidates`, whose default PostgreSQL is the chart's instance `trial`, classified to
#   serve non-production environments unless it is already (D-108), and seen active. The
#   application is registered first. An environment and a candidate an earlier run left are used
#   again while the candidate runs the same image and manifest.
# - `candidate_in.(admin, manifest, image, suffix)` is the same in `<application>-<suffix>`: for a
#   test whose image must not reach `<application>-candidate`'s database. An image's migrations
#   move that database on, and an earlier image may not start on it again (#803).
# - `candidate_carrying.(admin, manifest, image, suffix, opts)` is `candidate_in` deployed with
#   `opts`, those of `Ehos.Deployments.deploy/5`: `assistant:` for its assistant document (D-214),
#   which a promotion of the candidate carries. A candidate an earlier run left is used again only
#   without `opts`, since it may carry other ones.
# - `candidate_environment.(admin, manifest)` is that environment and the manifest's version, made
#   as `candidate` makes them, for a candidate deployed by other means (ehosctl_test.exs);
#   `candidate_environment_in.(admin, manifest, suffix)` the same in `<application>-<suffix>`; and
#   `active.(deployment)` that deployment once it is active.
# - `approved.(admin, candidate, production)` is a promotion of `candidate`, as `promoted` asks for
#   and approves it.
# - `promoted_through.(admin, production, image, manifest, suffix)` is `promoted`, its candidate in
#   `<application>-<suffix>`.
# - `promoted.(admin, production, image, manifest)` is a deployment to production by the only path
#   D-105 leaves: a candidate, a
#   promotion `admin` asks for, and its approval by a process owner, `process-owner@ehos.test`,
#   bound `ehos.process_owner` and `ehos.application_administrator` (which holds
#   `ehos.application.register`, for an authority that changes) on the application, invited on
#   the first run. `{:ok, deployment}`, the production deployment whatever the cluster did with it
#   (its state says), or `{:error, reason}` when the request or the approval was refused.

served_by_shared = fn admin, name ->
  alias Ehos.Environments
  alias Ehos.Resources

  resource =
    case Resources.get_resource_by_name("shared") do
      %{serves: nil} = unclassified ->
        {:ok, classified} = Resources.classify(admin, unclassified, :production)
        classified

      %{serves: :production} = classified ->
        classified

      nil ->
        raise "the chart registered no resource shared"

      other ->
        raise "the resource shared serves #{other.serves}, not production, and a class is set once"
    end

  environment =
    case Environments.get_environment_by_name(name) do
      nil ->
        {:ok, created} =
          Ehos.EnvironmentLifecycle.create(admin, %{name: name, type: "production"})

        created

      %{type: :production} = existing ->
        existing

      other ->
        raise "the environment #{name} is #{other.type}, not production"
    end

  # ledger's schema goes on shared: as the environment's default, and with no binding of its own
  # there to another instance.
  bindings = for b <- Resources.bindings(environment), b.kind == resource.kind, do: b

  case Enum.find(bindings, &is_nil(&1.application_id)) do
    nil -> {:ok, _bound} = Resources.bind_default(admin, environment, resource)
    %{resource_id: id} when id == resource.id -> :ok
    other -> raise "#{name}'s default #{other.kind} is #{other.resource.name}, not shared"
  end

  for %{application: %{name: "ledger"}, resource: %{name: other}} <- bindings,
      other != "shared",
      do: raise("ledger has a binding of its own in #{name}, to #{other}")

  environment
end

classified_trial = fn admin ->
  alias Ehos.Resources

  case Resources.get_resource_by_name("trial") do
    %{serves: nil} = unclassified ->
      {:ok, classified} = Resources.classify(admin, unclassified, :non_production)
      classified

    %{serves: :non_production} = classified ->
      classified

    nil ->
      raise "the chart registered no resource trial (D-108)"

    other ->
      raise "the resource trial serves #{other.serves}, not non-production, and a class is set once"
  end
end

kept = fn environment ->
  {:ok, extended} = Ehos.Environments.extend(Ehos.Accounts.Scope.release(), environment, nil)
  extended
end

served_by_trial = fn admin, name ->
  alias Ehos.Accounts.Scope
  alias Ehos.Environments
  alias Ehos.Resources

  trial = classified_trial.(admin)

  environment =
    case Environments.get_environment_by_name(name) do
      nil ->
        # D-98: one that belongs to no application, as only the release command makes.
        {:ok, created} =
          Ehos.EnvironmentLifecycle.create(Scope.release(), %{name: name, type: "ephemeral"})

        created

      %{type: :ephemeral, application_id: nil} = existing ->
        kept.(existing)

      other ->
        raise "the environment #{name} is #{other.type} of #{inspect(other.application_id)}; " <>
                "remove it: these tests now deploy only to an ephemeral one of no application"
    end

  bindings = for b <- Resources.bindings(environment), b.kind == trial.kind, do: b

  case Enum.find(bindings, &is_nil(&1.application_id)) do
    nil -> {:ok, _bound} = Resources.bind_default(admin, environment, trial)
    %{resource_id: id} when id == trial.id -> :ok
    other -> raise "#{name}'s default #{other.kind} is #{other.resource.name}, not trial"
  end

  environment
end

created_ephemeral = fn admin, attributes ->
  refused = fn reason -> raise "#{attributes["name"]} was refused: #{inspect(reason)}" end

  Enum.reduce_while(1..60, nil, fn _try, _ ->
    case Ehos.EnvironmentLifecycle.create_ephemeral(admin, attributes) do
      {:ok, created} ->
        {:halt, created}

      {:error, :being_removed} ->
        Process.sleep(2_000)
        {:cont, nil}

      {:error, reason} ->
        refused.(reason)
    end
  end) || raise "#{attributes["name"]} was still being removed after two minutes"
end

candidate_environment_in = fn admin, manifest, suffix ->
  alias Ehos.Applications
  alias Ehos.Environments
  alias Ehos.Environments.Templates
  alias Ehos.Repo
  alias Ehos.Resources

  trial = classified_trial.(admin)

  template =
    Templates.get_template_by_name("candidates") ||
      case Templates.create(admin, %{"name" => "candidates"}) do
        {:ok, template} -> template
        {:error, reason} -> raise "the template candidates was refused: #{inspect(reason)}"
      end

  {:ok, _binding} = Ehos.Resources.bind_template(admin, template, trial)

  {:ok, version, _created_or_known} = Applications.submit_manifest(admin, manifest)
  application = Repo.get!(Applications.Application, version.application_id)
  name = "#{application.name}-#{suffix}"

  environment =
    case Environments.get_environment_by_name(name) do
      %{type: :ephemeral} = existing ->
        existing

      nil ->
        attributes = %{
          "name" => name,
          "application" => application.name,
          "template" => template.name
        }

        created_ephemeral.(admin, attributes)
    end

  {environment, version}
end

candidate_environment = fn admin, manifest ->
  candidate_environment_in.(admin, manifest, "candidate")
end

active = fn deployment ->
  alias Ehos.Deployments.Deployment

  # The governance plane's poller moves it from the operator's status (D-65).
  Enum.reduce_while(1..150, nil, fn _try, _ ->
    case Ehos.Repo.reload!(deployment) do
      %Deployment{state: :active} = active ->
        {:halt, active}

      %Deployment{state: state} = moved when state in [:failed, :superseded, :withdrawn] ->
        raise "the candidate is #{state}: #{inspect(moved.failure)}"

      _moving ->
        Process.sleep(2_000)
        {:cont, nil}
    end
  end) || raise "the candidate #{deployment.id} was not active after five minutes"
end

candidate_carrying = fn admin, manifest, image, suffix, opts ->
  import Ecto.Query, only: [from: 2]

  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment

  {environment, version} = candidate_environment_in.(admin, manifest, suffix)
  [_repository, digest] = String.split(image, "@", parts: 2)

  running =
    Ehos.Repo.one(
      from d in Deployment,
        where:
          d.environment_id == ^environment.id and d.state == :active and
            d.image_digest == ^digest and d.manifest_digest == ^version.digest,
        limit: 1
    )

  # A running candidate may lack what `opts` give it, such as its assistant document.
  running = if opts == [], do: running

  running ||
    case Deployments.deploy(admin, environment, image, manifest, opts) do
      {:ok, deployment} -> active.(deployment)
      {:error, reason} -> raise "the candidate was refused: #{inspect(reason)}"
    end
end

candidate_in = fn admin, manifest, image, suffix ->
  candidate_carrying.(admin, manifest, image, suffix, [])
end

candidate = fn admin, manifest, image -> candidate_in.(admin, manifest, image, "candidate") end

approved = fn admin, candidate, production ->
  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Promotions
  alias Ehos.RoleBindings

  # The process owner approves, with ehos.application.register too, which an approval of a version
  # that changes the authority in force needs (D-52, P-6) and no role grants alone; four eyes holds,
  # since `admin` deployed the candidate and asked. A `.test` address, which no mail reaches, so
  # nobody signs in as them; `mix ehos.server.check` leaves them on its server, as it leaves the
  # clerk and the auditor.
  email = "process-owner@ehos.test"
  owner = Accounts.get_person_by_email(email) || invite.(email)

  for role <- ["ehos.process_owner", "ehos.application_administrator"] do
    case RoleBindings.bind(admin, owner.id, role, {:application, candidate.application_id}) do
      {:ok, _binding} -> :ok
      {:error, :already_bound} -> :ok
    end
  end

  application = Ehos.Repo.get!(Ehos.Applications.Application, candidate.application_id)

  with {:ok, promotion} <-
         Promotions.request(admin, application.name, candidate.id, production.name),
       {:ok, approved} <- Promotions.approve(Scope.for_person(owner), promotion.id) do
    {:ok, approved.deployment}
  end
end

promoted_through = fn admin, production, image, manifest, suffix ->
  approved.(admin, candidate_in.(admin, manifest, image, suffix), production)
end

promoted = fn admin, production, image, manifest ->
  promoted_through.(admin, production, image, manifest, "candidate")
end
