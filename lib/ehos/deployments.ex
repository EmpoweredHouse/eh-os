defmodule Ehos.Deployments do
  @moduledoc """
  Deploys an application's image, with its manifest, to an environment (D-52, D-53).

  `preview/3` is the check before a person confirms a deployment: what the manifest's authority
  adds or takes away in that environment, which of its needs binds to what, and why the
  deployment would be refused. It decides nothing, so it changes nothing, and a preview allowed is
  not recorded; one refused for want of `ehos.application.deploy`, or in production, where only a
  promotion deploys (`:promotion_required`), is.

  `deploy/5` is the decision: in one transaction it keeps the manifest as a version, puts it in
  force, binds each need and records the deployment `pending` with both digests; or it refuses and
  records why, and nothing reaches the cluster (FM-28). Once it has committed, the `EhosApplication`
  and `EhosDeployment` objects the operator realises are written, and the deployment is
  `activating`, or `failed` with the cluster's answer.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Assistants,
      Ehos.EiExport,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Builds,
      Ehos.Clock,
      Ehos.Credentials,
      Ehos.DataAccess,
      Ehos.DomainFeed,
      Ehos.Environments,
      Ehos.Images,
      Ehos.Installation,
      Ehos.Landscape,
      Ehos.Mailer,
      Ehos.People,
      Ehos.Principals,
      Ehos.RateLimit,
      Ehos.Repo,
      Ehos.Resources,
      Ehos.Secrets,
      Ehos.Services,
      Ehos.TemplateEntries,
      Ehos.Text,
      Ehos.Workloads
    ],
    exports: [Deployment, Parked, Poller, Promotion]

  require Logger

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{Application, EhosYaml, Manifest, ManifestVersion}
  alias Ehos.Assistants
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Builds
  alias Ehos.Builds.{Build, Source}
  alias Ehos.DataAccess

  alias Ehos.Deployments.{
    Addresses,
    ApplicationOverview,
    Checks,
    Cluster,
    Copies,
    Deployment,
    Fit,
    LandscapeDrawing,
    Locks,
    Parked,
    Preview,
    Promotion,
    PromotionWithdrawal,
    Reads,
    Realisation,
    Refusal,
    Rotation,
    Serving,
    Teardown
  }

  alias Ehos.EiExport
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Images
  alias Ehos.Installation
  alias Ehos.Landscape
  alias Ehos.Repo
  alias Ehos.Resources
  alias Ehos.Secrets
  alias Ehos.Secrets.Secret
  alias Ehos.TemplateEntries
  alias Ehos.Workloads

  @deploy "ehos.application.deploy"
  @register "ehos.application.register"

  @typedoc """
  A need of the manifest, what it asks for, and what the environment binds it to, or why it
  cannot.
  """
  @type need :: %{
          need: String.t(),
          asks: EhosYaml.Database.t(),
          binding: {:bound, String.t()} | {:refused, String.t()}
        }

  @typedoc """
  What a deployment asks of the people (D-81, D-259), against the deployments in force there:

  - `list` and `capabilities`, the two parts, as `Ehos.People.Parts.to_map/1` gives them;
  - `added`, which of them are wider than each deployment in force there asks;
  - `adds`, whether the deployment asks for more than they do.
  """
  @type people_asked :: %{
          required(:list) => :company | :application,
          required(:capabilities) => :check | nil,
          required(:added) => [:list | :capabilities],
          required(:adds) => boolean()
        }

  @typedoc "The assistant document a preview reads, as bytes or as a build kept it (D-214)."
  @type preview_opts :: [assistant: binary() | nil, assistant_document_id: Ecto.UUID.t() | nil]

  @typedoc """
  What deploying a manifest to an environment would do, as far as the deployments themselves can
  tell; `Ehos.Review.preview/4` adds what mail and sign-in say of it (`t:Ehos.Review.preview/0`):

  - `application`, the name the manifest gives, and `known`, whether EHOS has it already; a
    deployment of an unknown one creates it;
  - `digest` and `authority_digest`, the manifest's two digests (D-52);
  - `in_force`, the digest of the version in force in the environment, or nil: the version
    itself, its document and who submitted it, are for holders of `ehos.application.register`,
    which a deployer need not be. `authority` is `"unchanged"` when the version in force has the
    manifest's authority digest, `"changed"` otherwise, and when none is in force;
  - `assistant_in_force`, the id of the assistant document in force there, or nil (D-214), and
    `in_force_deployment`, the id of the deployment that carried it, or nil, which a confirmation
    gives `deploy/5` back as `in_force` is;
  - `diff`, what the authority adds and takes away there, as `Ehos.Applications.diff/2` says it,
    with `capabilities_opened`, what the assistant document opens that the deployment in force
    hides;
  - `assistant_read`, beside `diff`, whether the preview was given an assistant document, read or
    refused, which an empty `capabilities_opened` does not say;
  - `described`, what a person reads of that diff, as `Ehos.Applications.described_diff/2` says it;
  - `register`, whether the deployment also needs `ehos.application.register` there, because it
    changes the authority in force or opens to an assistant what the deployment in force hides,
    and whether the person holds it (D-52, D-214);
  - `needs`, each need with its binding (D-54);
  - `egress`, the hosts outside the installation the manifest names, each with its port (D-135):
    part of the authority, so `diff` says which it adds and removes; and `mail_relay`, whether the
    host is the installation's mail relay, by name or by an address it resolves to, which lets the
    application send as anyone in the company's domain where the relay admits the server by its
    address (D-141);
  - `sign_in_names`, the other applications the manifest's `sign_in` names, sorted, or nil when
    it declares none (D-70): `Ehos.Review.preview/4` says what each is to the deployments in force
    and to their agreements;
  - `people`, what the deployment asks of the people against the deployments in force there
    (`t:people_asked/0`), `%{removes: true}` alone when it asks nothing and one of them does, and
    nil when neither does. The authority digest does not show it, so it is said here; what is
    asked waits for a people manager (D-81);
  - `mail`, the mail the manifest asks to send, nil when it asks none: its level and the domains
    where it receives the answers, sorted (D-140); `Ehos.Review.preview/4` adds what the
    deployments in force there ask;
  - `compute`, the CPU and memory the manifest asks for, the keys it names, nil when it names
    none and its containers take the environment's defaults (D-143);
  - `services`, the utility services it asks for, by name, and `services_hosts`, the hosts
    outside that it reaches through each that it starts to ask for there, as the service's version
    in force there names them (D-175): a service agreement for such a service holds only once the
    application's side agrees to them;
  - `room`, whether the environment has room for it, with one more pod for a rollout, and whose
    quota it is counted against, as a refusal names it (D-143); why not is in `refusals`;
  - `refusals`, why the deployment would be refused, empty when it would not.
  """
  @type preview :: %{
          application: String.t(),
          known: boolean(),
          kind: :application | :service,
          environment: Environment.t(),
          digest: String.t(),
          authority_digest: String.t(),
          in_force: String.t() | nil,
          assistant_in_force: Ecto.UUID.t() | nil,
          in_force_deployment: Ecto.UUID.t() | nil,
          authority: String.t(),
          diff: map(),
          assistant_read: boolean(),
          described: Applications.described_diff(),
          register: %{needed: boolean(), held: boolean()},
          needs: [need()],
          egress: [%{host: String.t(), port: 1..65_535, mail_relay: boolean()}],
          sign_in_names: [String.t()] | nil,
          people: people_asked() | %{removes: true} | nil,
          mail: %{level: :internal | :external, reply_domains: [String.t()]} | nil,
          compute: %{cpu: String.t() | nil, memory: String.t() | nil} | nil,
          services: [String.t()],
          services_hosts: [%{service: String.t(), hosts: [String.t()]}],
          room: %{fits: boolean(), whose: String.t()},
          refusals: [String.t()]
        }

  @doc """
  Records an activation in the domain feed (D-EI) for each deployment active in a production
  environment that has none: one active before the feed was, or one a node of an older release
  activated. Each is taken and checked still active first. Returns how many were recorded.
  """
  @spec backfill_activations() :: non_neg_integer()
  defdelegate backfill_activations, to: Ehos.Deployments.Activations, as: :backfill

  @doc """
  What deploying `document`, an application manifest, to `environment` would do, for someone who
  holds `ehos.application.deploy` there: for the application in that environment, or at the whole
  platform for an application EHOS does not know yet.

  Someone who holds it nowhere that could reach the environment is refused before the document is
  read, as a submission is (D-50). A document EHOS refuses gives its reasons, as a submission
  would. Only an `ehos.manifest/v2` or later can be deployed: a v1 says nothing about the workload.
  With `assistant:`, the bytes of the application's assistant document, read as a deployment reads
  it, or `assistant_document_id:`, the one a build carries as it was kept (D-214): what it opens that the one in
  force hides needs `ehos.application.register`, as `diff.capabilities_opened` and `register` say,
  and a document refused gives its reasons in `refusals`. The console and EHOS's API ask
  `Ehos.Review.preview/4`, which adds what mail and sign-in say.
  """
  @spec preview(Scope.t() | nil, Environment.t(), binary(), preview_opts()) ::
          {:ok, preview()}
          | {:error, :forbidden | :promotion_required}
          | {:error, [String.t()]}
  defdelegate preview(scope, environment, document, opts \\ []), to: Preview

  @doc """
  Whether `scope` holds `ehos.application.deploy` anywhere that could reach `environment`: at the
  whole platform, for an application, or for an application in that environment (D-50). Refused, it
  is recorded as `action`, `deployment.deploy` or `deployment.preview`. `deploy/5` and `preview/3`
  ask it first; `EhosWeb.DeploymentController` asks it before a deployment's parts are read
  (#786), so someone who may deploy nowhere there does not make EHOS read them.
  """
  @spec deploys_there(Scope.t() | nil, Environment.t(), String.t()) ::
          :ok | {:error, :forbidden}
  defdelegate deploys_there(scope, environment, action), to: Checks

  @doc """
  The names of the applications deployed in `environment` whose next rollout would not fit its
  quota as it is now (D-143, "Narrowing"): a deployment of what their latest deployment in force
  asks for, counted as a deployment's room is. What a quota lowered below what is deployed names.
  Reads the deployments in force and the quota, and counts each one's pod, once.
  """
  @spec no_longer_fit(Environment.t()) :: [String.t()]
  defdelegate no_longer_fit(environment), to: Fit

  @doc """
  Takes the lock every deployment, promotion and change of a quota in `environment` takes until
  the transaction ends (D-143, "One at a time"): decided one after the other, never two against
  the same old total.
  """
  @spec lock_environment(Environment.t()) :: :ok
  def lock_environment(%Environment{id: id}) do
    _locked = Locks.locked(id)
    :ok
  end

  @doc """
  Why deploying `parsed`, an application's manifest, to `environment` would be refused today, for
  anything but the authority the deployment needs: what a promotion's request checks of production
  before anyone approves it (D-105). Decides nothing and records nothing.
  """
  @spec refusals(Environment.t(), Application.t(), Manifest.parsed()) :: [String.t()]
  defdelegate refusals(environment, application, parsed), to: Preview

  @doc """
  `parsed`, a manifest as `Ehos.Applications.Manifest.parse/1` answers it, when a deployment takes
  it: an `ehos.manifest/v1` says nothing of the workload, and is refused with the reason a
  deployment gives.
  """
  @spec deployable({:ok, Manifest.parsed()} | {:error, [String.t()]}) ::
          {:ok, Manifest.parsed()} | {:error, [String.t()]}
  defdelegate deployable(parsed), to: Checks

  @typedoc "Why a deployment was refused; each is recorded, with what it was about."
  @type refusal ::
          :forbidden
          | :not_found
          | :invalid_image
          | :image_not_allowed
          | {:image_not_allowed, String.t()}
          | :promotion_required
          | [String.t()]
          | :unbound
          | :name_taken
          | :name_too_long
          | :host_too_long
          | :object_taken
          | :database_kept
          | :schema_taken
          | :binding_moved
          | :changed
          | :not_its_environment
          | :secret_unresolved
          | :secrets_unavailable
          | :no_room
          | :build_not_found
          | :repository_required
          | Ecto.Changeset.t()

  @doc """
  What a refusal of `deploy/5` says without its details, for the API and the console; the
  preview and the audit record say it with them.
  """
  @spec summary(refusal()) :: String.t()
  defdelegate summary(reason), to: Refusal

  @doc """
  What a person states of where a deployment came from, its `commit` and `ref`, each optional, in
  the form `Ehos.Builds.Source.stated/2` checks (D-129), for `deploy/5`'s `stated:`.
  """
  @spec stated_source(term(), term()) ::
          {:ok, Source.stated()} | {:error, String.t(), String.t()}
  defdelegate stated_source(commit, ref), to: Source, as: :stated

  @doc """
  Deploys `image`, pinned by digest, with `document`, an `ehos.manifest/v2` or later, to
  `environment`, as a decision of `scope` (D-52, D-53).

  Refused, and recorded, without reading the document when the person holds
  `ehos.application.deploy` nowhere that reaches the environment (D-50), and without a decision
  when the image is not pinned by digest or the document is not a valid v2. Otherwise the decision,
  in one transaction, which deployments to the environment take one after another, and which holds
  the environment against its removal (D-58):

    1. `ehos.application.deploy` for the application there, or at the whole platform for one EHOS
       does not know yet; and `ehos.application.register` too when the manifest's authority digest
       is not the one in force (D-52);
    2. each need bound as `preview/3` says, or the deployment refused with why (FM-28), and no
       database left behind once the application has used one there (D-54);
    3. its entries' names, the name of its object and its hosts each its own and within their
       bounds (D-55): `ledger`'s `api` and `ledger-api`'s `web` are both `ledger-api`, and `a-b` in
       `c` and `a` in `b-c` share the object `a-b-c`;
    4. the manifest kept as a version, and put in force;
    5. the application's own binding made, or the one it has marked used, so its data does not
       move (D-54);
    6. the deployment recorded `pending`, with the image's digest and both of the manifest's.

  A refusal is recorded, and nothing reaches the cluster. Once the decision has committed, the
  `EhosApplication` and the `EhosDeployment` are written, a write that timed out confirmed by
  reading it back, and the deployment is `activating`: `{:ok, deployment}`. When the cluster does
  not take them, it is `failed`, with the cluster's answer: `{:error, {:cluster_refused,
  deployment}}`. When a later deployment of the application there was decided first, it is
  `superseded`, and its objects are not written: `{:error, {:superseded, deployment}}`. The writes
  hold the object's lock, and no row: deployments of other objects go on meanwhile. The version
  stays in force all the same.

  With `in_force:`, the digest of the version in force there that a preview showed, or nil for
  none, the decision is refused as `:changed`, and recorded, when another is in force by then: what
  is deployed is what the person confirmed. With `assistant_in_force:`, the id of the assistant
  document in force there that the preview compared with, or nil for none, it is refused the same
  way when another is in force by then (D-214, #2259): what the preview said the deployment opens
  to an assistant is what it opens. With `in_force_deployment:` too, the id of the deployment in
  force that the preview read, or nil for none, it is also refused when a deployment decided since
  that may be in force carries another document (#2466). Either of the two without the other is
  refused as an argument error.

  With `credential_jti:`, the credential a pipeline called with, whose exchange names the run the
  deployment came from; with `stated:`, what a person states of it (`stated_source/2`). The
  deployment keeps either as its `source` (D-129), and nothing is decided on it. A
  pipeline's image on `ghcr.io`, its build's too, is refused, and recorded, as
  `{:image_not_allowed, path}` when it is outside `path`, the repository's that GitHub's token
  named (`Ehos.Images.within_repository?/2`, D-237); a pipeline's credential whose exchange is not
  found is refused as `:forbidden`. A person's image is not narrowed.

  With `documents:`, the bytes of each graph document of the application's domains (D-123), read
  as `Ehos.Landscape.read/2` reads them once the manifest names the application, before the
  decision: one refused refuses the deployment with its reasons, recorded as a refused manifest
  is, and the deployment keeps those it read and names the versions it skipped.

  With `assistant:`, the bytes of the application's assistant document (D-214), read as
  `Ehos.Assistants.read/2` reads it against the manifest, before the decision, and refused as a
  graph document is; a utility service's deployment carries none. The deployment keeps it, and
  needs `ehos.application.register` as well when it opens a capability the deployment in force
  there hides (`Ehos.Applications.opened/2`). Without it, the deployment opens nothing to an
  assistant.

  With `ei_export:`, the bytes of the application's export document (D-EI), read as
  `Ehos.EiExport.read/2` reads it against the manifest, before the decision. If EHOS refuses the
  document, the deployment is not refused: it keeps the reasons, and its export is paused. A
  utility service's deployment that brings one is refused. Without it, the deployment
  exports nothing.

  With `build:`, the build `image` and `document` are of (`deploy_build/5`), the deployment keeps
  it, its graph documents, its assistant document, its export document or the reasons EHOS
  refused that for, and its name (D-146), and takes it first in its decision, so an expiry either
  removed it before, and the deployment is refused as `:build_not_found`, or keeps it.
  `documents:`, `assistant:`, `ei_export:` and `stated:` are the build's then, and none is taken
  beside it.

  Any other option raises an `ArgumentError` naming it (#780): `approver:` and `carried_from:` are
  a promotion's alone.
  """
  @spec deploy(Scope.t() | nil, Environment.t(), String.t(), binary(), keyword()) ::
          {:ok, Deployment.t()}
          | {:error, refusal()}
          | {:error, {:cluster_refused | :superseded, Deployment.t()}}
  def deploy(scope, %Environment{} = environment, image, document, opts \\ [])
      when is_binary(image) and is_binary(document) and is_list(opts) do
    about = %{"environment" => environment.name}
    # #780: only the options documented here, and any other raises. `approver:` and
    # `carried_from:` are a promotion's (`decide_promoted/7`), never a caller's: an approver would
    # be asked for ehos.application.register in the deployer's place. A misspelt `in_force:` would
    # skip the check that what is deployed is what the person confirmed.
    opts = deploy_options!(opts)
    build = Keyword.get(opts, :build)
    :ok = its_own_files!(build, image, document)
    # D-129: where it came from, read before the decision, outside its locks; D-146: a build's
    # deployment is named as its build is.
    opts =
      Keyword.put(
        opts,
        :source,
        if(build, do: Builds.source(build), else: Source.of(scope, opts))
      )

    with :ok <- Checks.deploys_there(scope, environment, "deployment.deploy"),
         :ok <- Checks.not_production(scope, environment, about, "deployment.deploy"),
         :ok <- pinned(scope, image, about),
         :ok <- within_repository(scope, image, about, Keyword.get(opts, :credential_jti)),
         {:ok, parsed} <- deploying(scope, document, about),
         # D-135: what is recorded from here on names the hosts, refused or allowed.
         about = about |> Map.merge(egress_details(parsed)) |> Map.merge(events_details(parsed)),
         {:ok, graph} <- graph(scope, parsed, build, Keyword.get(opts, :documents, []), about),
         {:ok, assistant} <- assistant(scope, parsed, Keyword.get(opts, :assistant), about),
         {:ok, ei_export} <- ei_export(scope, parsed, Keyword.get(opts, :ei_export), about),
         :ok <- secrets_available(scope, parsed, about) do
      details =
        about
        |> Map.merge(%{
          "application" => parsed.manifest.application,
          "digest" => parsed.digest,
          "image" => image
        })
        |> Map.merge(if(build, do: %{"build_id" => build.id}, else: %{}))
        |> Map.merge(ei_export_refused(ei_export, build))

      decided =
        Audit.decide(scope, "deployment.deploy", [capability: @deploy, details: details], fn ->
          scope
          |> decided(
            environment,
            image,
            parsed,
            opts
            |> Keyword.put(:graph, graph)
            |> Keyword.put(:assistant, assistant)
            |> Keyword.put(:ei_export, ei_export)
          )
          |> with_copies_withdrawn()
        end)

      given_and_realised_once_decided(scope, decided)
    end
  end

  # D-188: the copies a preview's deployment withdrew, whose objects are deleted once it commits:
  # carried out of the decision under the key its record names them by, which only these two use.
  @copies_withdrawn "copies_withdrawn"

  defp with_copies_withdrawn({:ok, deployment, opts}) do
    withdrawn = get_in(opts, [:details, @copies_withdrawn]) || []
    {:ok, {deployment, withdrawn}, opts}
  end

  defp with_copies_withdrawn(refused), do: refused

  defp given_and_realised_once_decided(scope, {:ok, {deployment, withdrawn}}) do
    :ok = Teardown.delete_withdrawn_objects(withdrawn)
    given_and_realised(scope, deployment)
  end

  defp given_and_realised_once_decided(_scope, refused), do: refused

  # D-161, rules 3 and 6: once the version is in force, each in a transaction of its own that takes
  # D-47's lock first, and before the cluster is written.
  defp given_and_realised(scope, deployment) do
    _bound =
      given(:role_bindings, deployment.environment_id, fn ->
        TemplateEntries.give_role_bindings(scope, deployment.environment_id)
      end)

    _agreement =
      given(:people_agreement, deployment.environment_id, fn ->
        TemplateEntries.give_people_agreement(scope, deployment)
      end)

    :ok = copies_realised(deployment)
    Realisation.realised(deployment)
  end

  # D-188: the copies decided with it, before it, so its object names their addresses. One a later
  # decision moved is left to it, and the poller writes any this misses (D-65).
  defp copies_realised(deployment) do
    _realised =
      for copy <- Copies.pending(deployment.environment_id), do: Realisation.realised(copy)

    :ok
  end

  # The deployment is decided, so a give the database failed (a timeout while it waits for D-47's
  # lock, or for the environment's row) does not turn it into an error: the caller would deploy
  # again. It is logged with the environment and the database's code, no value, and the cluster is
  # written as for any deployment. The poller gives the role bindings later
  # (`give_missed_role_bindings/1`); the people agreement waits for the next deployment by a person,
  # and until then no read is allowed. Any other error is a defect, and raises. deploy/5 is called
  # outside any transaction, so the give's own rolled back alone.
  defp given(what, environment_id, give) do
    {:ok, _given} = result = give.()
    result
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      not_given(what, environment_id, error, __STACKTRACE__)
  end

  @transient [:lock_not_available, :query_canceled, :deadlock_detected, :serialization_failure]

  defp not_given(what, environment_id, %Postgrex.Error{postgres: %{code: code}}, _stacktrace)
       when code in @transient do
    Logger.error("the #{what} from a template were not given to #{environment_id}: #{code}")
    :not_given
  end

  defp not_given(what, environment_id, %DBConnection.ConnectionError{}, _stacktrace) do
    Logger.error("the #{what} from a template were not given to #{environment_id}: no connection")
    :not_given
  end

  defp not_given(_what, _environment_id, error, stacktrace), do: reraise(error, stacktrace)

  @doc """
  Deploys the build of the application `name` that `selector` names (`Ehos.Builds.deployable/2`)
  to `environment`, as `deploy/5` deploys the same image, manifest and graph documents, keeping
  the build (D-146).

  Refused, and recorded as `deployment.deploy`, before a build is looked up when `scope` holds
  `ehos.application.deploy` nowhere that reaches the environment, when the environment is a
  production one, or when it does not hold it for the application there (at the whole platform for
  one EHOS does not know); then as `:build_not_found` for an application or a build there is not, and `:repository_required` for a
  commit or a ref of builds of more than one repository. `opts` are `deploy/5`'s `in_force:`,
  `assistant_in_force:`, `in_force_deployment:` and `credential_jti:`.
  """
  @spec deploy_build(Scope.t() | nil, Environment.t(), String.t(), Builds.selector(), keyword()) ::
          {:ok, Deployment.t()}
          | {:error, refusal()}
          | {:error, {:cluster_refused | :superseded, Deployment.t()}}
  def deploy_build(scope, %Environment{} = environment, name, selector, opts \\ [])
      when is_binary(name) do
    about = %{
      "environment" => environment.name,
      "application" => Audit.given(name),
      "build" => named(selector)
    }

    with :ok <- Checks.deploys_there(scope, environment, "deployment.deploy"),
         :ok <- Checks.not_production(scope, environment, about, "deployment.deploy"),
         {:ok, build} <- built(scope, environment, name, selector, about) do
      deploy(scope, environment, build.image, build.manifest, Keyword.put(opts, :build, build))
    end
  end

  # As a deployment's own decision asks it, before a build is looked up: an application's builds
  # are its deployers' to name, and one who may not deploy it there learns nothing of them.
  defp built(scope, environment, name, selector, about) do
    application = Applications.get_application_by_name(name)

    with :ok <- deploys_it_there(scope, application, environment, about),
         {:ok, build} <- Builds.deployable(application, selector) do
      {:ok, build}
    else
      {:error, reason} when reason in [:build_not_found, :repository_required] ->
        _ =
          Audit.refused(scope, "deployment.deploy", reason,
            capability: @deploy,
            scope: Checks.authority_scope(application, environment),
            details: about
          )

        {:error, reason}

      {:error, _refused} = refused ->
        refused
    end
  end

  # For an application EHOS does not know, at the whole platform, as a deployment's decision asks:
  # who holds it there is told there is no such build, and anyone else that they may not deploy.
  defp deploys_it_there(scope, application, environment, about) do
    at = Checks.authority_scope(application, environment)

    cond do
      not Authority.allowed?(principal(scope), @deploy, at) ->
        _ =
          Audit.refused(scope, "deployment.deploy", :forbidden,
            capability: @deploy,
            scope: at,
            details: about
          )

        {:error, :forbidden}

      application == nil ->
        {:error, :build_not_found}

      true ->
        :ok
    end
  end

  defp named({:id, id}), do: %{"id" => Audit.given(id)}

  defp named({:commit, commit, repository}),
    do: Map.reject(%{"commit" => commit, "repository" => repository}, &is_nil(elem(&1, 1)))

  defp named({:latest, ref, repository}),
    do: Map.reject(%{"latest" => ref, "repository" => repository}, &is_nil(elem(&1, 1)))

  # Named by its keys alone: the values hold a credential's id and documents' bytes, which an
  # error's message would carry into the log, as Keyword.validate!/2's does.
  defp deploy_options!(opts) do
    case Keyword.split(opts, [
           :in_force,
           :assistant_in_force,
           :in_force_deployment,
           :credential_jti,
           :stated,
           :documents,
           :assistant,
           :ei_export,
           :build
         ]) do
      {taken, []} -> taken |> bound_together!() |> built_options!()
      {_taken, rest} -> raise ArgumentError, "deploy/5 takes no #{inspect(Keyword.keys(rest))}"
    end
  end

  # #2466: the assistant document shown is bound with the deployment that carried it, or the
  # binding misses a deployment decided since that carries another.
  defp bound_together!(opts) do
    if Keyword.has_key?(opts, :assistant_in_force) == Keyword.has_key?(opts, :in_force_deployment),
      do: opts,
      else: raise(ArgumentError, "deploy/5 takes assistant_in_force: with in_force_deployment:")
  end

  # D-146: a deployment that keeps a build is made from that build's files, and no other.
  defp its_own_files!(nil, _image, _document), do: :ok
  defp its_own_files!(%Build{image: image, manifest: document}, image, document), do: :ok

  defp its_own_files!(_build, _image, _document),
    do: raise(ArgumentError, "deploy/5 takes a build with its own image and manifest")

  # D-146: a build brings its own documents and name.
  defp built_options!(opts) do
    case {opts[:build], opts[:documents] || [], opts[:stated] || %{},
          {opts[:assistant], opts[:ei_export]}} do
      {nil, _documents, _stated, _parts} ->
        opts

      {%Build{}, [], stated, {nil, nil}} when map_size(stated) == 0 ->
        opts

      {_build, _documents, _stated, _parts} ->
        raise ArgumentError, "deploy/5 takes a build, with its own documents and name"
    end
  end

  defp pinned(scope, image, about) do
    if Ehos.Cluster.pinned?(image) do
      :ok
    else
      details = Map.put(about, "image", Audit.given(image))

      _ =
        Audit.refused(scope, "deployment.deploy", :invalid_image,
          capability: @deploy,
          details: details
        )

      {:error, :invalid_image}
    end
  end

  # D-237: a pipeline's image on ghcr.io is its own repository's, as GitHub's token names it, a
  # build's too; a person's is not narrowed. A pipeline's credential whose exchange is not found
  # names no repository, and deploys nothing.
  defp within_repository(%Scope{deployment_identity: %{}} = scope, image, about, jti) do
    case Source.token(scope, jti) do
      %{"repository" => repository} when is_binary(repository) ->
        within_path(scope, image, about, Images.repository_path(repository))

      _none ->
        _ =
          Audit.refused(scope, "deployment.deploy", :forbidden,
            capability: @deploy,
            details: about
          )

        {:error, :forbidden}
    end
  end

  defp within_repository(_scope, _image, _about, _jti), do: :ok

  defp within_path(scope, image, about, path) do
    if Images.within_repository?(image, path) do
      :ok
    else
      details = Map.merge(about, %{"image" => image, "allowed_repository" => path})

      _ =
        Audit.refused(scope, "deployment.deploy", :image_not_allowed,
          capability: @deploy,
          details: details
        )

      {:error, {:image_not_allowed, path}}
    end
  end

  # FM-29: a workload that declares a secret is deployed only while OpenBao answers, so the operator
  # can read what the deployment resolves. Asked before the decision's transaction opens, as the
  # manifest is parsed, so no connection waits on OpenBao.
  defp secrets_available(scope, %{manifest: %{runtime: %EhosYaml{secrets: [_ | _]}}}, about) do
    if Secrets.available?() do
      :ok
    else
      _ =
        Audit.refused(scope, "deployment.deploy", :secrets_unavailable,
          capability: @deploy,
          details: about
        )

      {:error, :secrets_unavailable}
    end
  end

  defp secrets_available(_scope, _parsed, _about), do: :ok

  # Parsed before the decision's transaction opens, as a submission is: a large document takes a
  # while to validate, and must not hold a connection meanwhile.
  defp deploying(scope, document, about) do
    case Checks.deployable(Manifest.parse(document)) do
      {:ok, parsed} ->
        {:ok, parsed}

      {:error, reasons} ->
        _ =
          Audit.refused(scope, "deployment.deploy", reasons, capability: @deploy, details: about)

        {:error, reasons}
    end
  end

  # D-146: a build's documents were read when it was registered, for its application, and are kept.
  defp graph(_scope, _parsed, %Build{} = build, [], _about),
    do: {:ok, %{documents: [], skipped: build.graph_skipped_versions}}

  # D-123: read before the decision's transaction opens, as the manifest is, and refused as it is.
  defp graph(scope, parsed, nil, documents, about) do
    case Landscape.read(parsed.manifest.application, documents) do
      {:ok, graph} ->
        {:ok, graph}

      {:error, reasons} ->
        details = Map.put(about, "application", parsed.manifest.application)

        _ =
          Audit.refused(scope, "deployment.deploy", reasons,
            capability: @deploy,
            details: details
          )

        {:error, reasons}
    end
  end

  # D-214: read before the decision's transaction opens, as the graph documents are, and refused as
  # they are. A build's was read when it was registered.
  defp assistant(_scope, _parsed, nil, _about), do: {:ok, nil}

  defp assistant(scope, parsed, bytes, about) do
    case Checks.read_assistant(parsed, bytes) do
      {:ok, kept} ->
        {:ok, kept}

      {:error, reasons} ->
        details = Map.put(about, "application", parsed.manifest.application)

        _ =
          Audit.refused(scope, "deployment.deploy", reasons,
            capability: @deploy,
            details: details
          )

        {:error, reasons}
    end
  end

  defp ei_export(_scope, _parsed, nil, _about), do: {:ok, nil}

  defp ei_export(scope, parsed, bytes, about) do
    case Checks.read_ei_export(parsed, bytes) do
      {:ok, read} ->
        {:ok, read}

      {:error, reasons} ->
        details = Map.put(about, "application", parsed.manifest.application)

        _ =
          Audit.refused(scope, "deployment.deploy", reasons,
            capability: @deploy,
            details: details
          )

        {:error, reasons}
    end
  end

  # D-EI: the reasons an export document was refused, which the deployment's record carries: the
  # one read with its files, or its build's.
  defp ei_export_refused({:error, reasons}, _build), do: %{"ei_export_refusal" => reasons}

  defp ei_export_refused(nil, %Build{ei_export_refusal: [_ | _] = reasons}),
    do: %{"ei_export_refusal" => reasons}

  defp ei_export_refused(_kept_or_none, _build), do: %{}

  @doc """
  The assistant document in force for the application `application_id` in the environment
  `environment_id` (D-214): the one the deployment in force there carried, as decoded; nil when
  it carried none, or none is in force, and the application opens nothing to an assistant there.
  The document is as kept, not as an assistant is served it: `assistants_in_force/2` gives that.
  """
  @spec assistant_document_in_force(Ecto.UUID.t(), Ecto.UUID.t()) :: map() | nil
  def assistant_document_in_force(application_id, environment_id) do
    application_id
    |> Reads.assistant_document_id_in_force(environment_id)
    |> Assistants.document()
  end

  @doc """
  For each application of `application_ids` with a version in force in the environment, its
  assistant document in force there, or nil, and the authority form of that version, by the
  application's id: as `assistant_document_in_force/2` and
  `Ehos.Applications.in_force_authority/2` read them, in two queries whatever the number. The
  first reads both from one snapshot, as the decisions that change them left them, each of which
  writes both in one transaction; an application with no version in force grants nothing, and is
  left out. Each document is as an assistant is served it (`Ehos.Assistants.Document.served/1`):
  a text that holds a character a person does not see is left out (#2241).
  """
  @spec assistants_in_force([Ecto.UUID.t()], Ecto.UUID.t()) ::
          %{Ecto.UUID.t() => {map() | nil, map()}}
  def assistants_in_force(application_ids, environment_id) do
    in_force = Reads.assistants_in_force(application_ids, environment_id)

    documents =
      in_force |> Enum.map(&elem(&1, 2)) |> Enum.reject(&is_nil/1) |> Assistants.documents()

    Map.new(in_force, fn {application_id, version, document_id} ->
      {application_id,
       {Assistants.Document.served(documents[document_id]), ManifestVersion.authority(version)}}
    end)
  end

  @doc """
  Takes, until the transaction ends, the locks a decision to deploy the application named
  `application_name` to `environment` takes, in its order: the environment's, then the lock on the
  application's object there, which a stalled rollout's failure also takes, then the environment's
  row, shared. Production's version and assistant document in force (D-214) do not change while it
  is held. `{:error, :not_found}` when the environment is gone.
  """
  @spec lock_as_deciding(Environment.t(), String.t()) ::
          {:ok, Environment.t()} | {:error, :not_found}
  def lock_as_deciding(environment, application_name),
    do: Locks.held(environment, Cluster.name(application_name, environment.name))

  @doc """
  The id of the assistant document in force for the application `application_id` in the
  environment `environment_id` (D-214): the one the deployment in force there carried, or nil.
  """
  @spec assistant_document_id_in_force(Ecto.UUID.t(), Ecto.UUID.t()) :: Ecto.UUID.t() | nil
  defdelegate assistant_document_id_in_force(application_id, environment_id), to: Reads

  @doc """
  Whether the assistant documents that may be in force for the application `application_id` in
  the environment `environment_id` are still as a review or a preview showed them (D-214, #2466):
  `shown`, the id of the document of `deployment_id`, the deployment in force then (nil for none),
  is the one in force, and each deployment decided since that may be in force carries it. A
  promotion's approval and a deployment confirmed from its preview are refused otherwise.
  """
  @spec assistant_as_shown?(
          Ecto.UUID.t(),
          Ecto.UUID.t(),
          Ecto.UUID.t() | nil,
          Ecto.UUID.t() | nil
        ) :: boolean()
  def assistant_as_shown?(application_id, environment_id, shown, deployment_id) do
    Reads.assistant_document_id_in_force(application_id, environment_id) == shown and
      application_id
      |> Reads.assistant_documents_since(environment_id, deployment_id)
      |> Enum.all?(&(&1 == shown))
  end

  @doc """
  Whether the export documents that may be in force for the application `application_id` in the
  environment `environment_id` are still as a promotion's review showed them (D-EI), as
  `assistant_as_shown?/4` says it of the assistant documents: `shown`, the id of the document of
  `deployment_id`, is the one in force, and each deployment decided since that may be in force
  carries it.
  """
  @spec ei_export_as_shown?(
          Ecto.UUID.t(),
          Ecto.UUID.t(),
          Ecto.UUID.t() | nil,
          Ecto.UUID.t() | nil
        ) :: boolean()
  def ei_export_as_shown?(application_id, environment_id, shown, deployment_id) do
    Reads.ei_export_document_id_in_force(application_id, environment_id) == shown and
      application_id
      |> Reads.ei_export_documents_since(environment_id, deployment_id)
      |> Enum.all?(&(&1 == shown))
  end

  @doc """
  For each application and environment of `pairs`, `{application_id, environment_id}`, the ids of
  the export documents whose pseudonyms recipients hold (D-EI): that of the last deployment that
  was active there and brought one, and those of the deployments decided after it. One of them that
  failed counts too, because recipients could read by it while it rolled out. A pair with none is
  left out.

  An activation only takes documents off this list, and a deployment decided later may add one. So
  a promotion's approval reads it again, and never asks less than what recipients hold by then.
  """
  @spec ei_exports_let_out([{Ecto.UUID.t(), Ecto.UUID.t()}]) ::
          %{{Ecto.UUID.t(), Ecto.UUID.t()} => [Ecto.UUID.t()]}
  defdelegate ei_exports_let_out(pairs), to: Reads

  @doc """
  For each application and environment of `pairs`, `{application_id, environment_id}`, the ids of
  the assistant documents of its deployments there that may be in force, nil for one that carried
  none, as `assistant_opened/3` takes them (D-214). One query for them all.
  """
  @spec assistant_documents_may_be_in_force([{Ecto.UUID.t(), Ecto.UUID.t()}]) ::
          %{{Ecto.UUID.t(), Ecto.UUID.t()} => [Ecto.UUID.t() | nil]}
  defdelegate assistant_documents_may_be_in_force(pairs),
    to: Reads,
    as: :assistant_document_ids_may_be_in_force

  @doc """
  The capabilities `deployment`'s assistant document opens that the document of a deployment that
  may be in force for its application in the environment `environment_id` hides, sorted
  (`Ehos.Applications.opened/2`): what promoting it there would open to an assistant (D-214). The
  newest of those deployments is in force, and each before it is in force again when the ones after
  it fail, so what any of them hides counts. A document with the id of one of them opens nothing
  against it, and is not read for it.

  `in_force` is what `assistant_documents_may_be_in_force/1` gives for a list; without it, it is
  read for the deployment alone.
  """
  @spec assistant_opened(
          Deployment.t(),
          Ecto.UUID.t(),
          %{{Ecto.UUID.t(), Ecto.UUID.t()} => [Ecto.UUID.t() | nil]} | nil
        ) :: [String.t()]
  def assistant_opened(deployment, environment_id, in_force \\ nil)

  def assistant_opened(%Deployment{assistant_document_id: nil}, _environment_id, _in_force),
    do: []

  def assistant_opened(
        %Deployment{application_id: application_id} = deployment,
        environment_id,
        nil
      ),
      do:
        assistant_opened(
          deployment,
          environment_id,
          Reads.assistant_document_ids_may_be_in_force([{application_id, environment_id}])
        )

  def assistant_opened(%Deployment{} = deployment, environment_id, in_force),
    do:
      opened_against(
        Map.get(in_force, {deployment.application_id, environment_id}, []),
        {deployment.assistant_document_id, nil}
      )

  @doc """
  What promoting `deployment` to the environment `environment_id` changes for an AI assistant
  (D-214), each document read once, for a review read again on each event: `changes` against the
  document in force, as `Ehos.Applications.assistant_changes/2` gives them; `opened`, as `assistant_opened/3` gives
  it; and `in_force`, the id of the document in force, or nil. A document whose id is the one in
  force is not read.
  """
  @spec assistant_review(Deployment.t(), Ecto.UUID.t()) :: %{
          changes: [Applications.assistant_change()],
          opened: [String.t()],
          in_force: Ecto.UUID.t() | nil
        }
  def assistant_review(%Deployment{assistant_document_id: id} = deployment, environment_id) do
    pair = {deployment.application_id, environment_id}
    newest = Reads.assistant_document_id_in_force(deployment.application_id, environment_id)

    # The ones before it that are in force again if the newer fail, read only when there are any.
    earlier =
      [pair]
      |> Reads.assistant_document_ids_may_be_in_force()
      |> Map.get(pair, [])
      |> Enum.uniq()
      |> Kernel.--([newest, id])

    document = candidate_document(id, newest, earlier)
    changes = changes_against(newest, id, document)

    opened =
      (Applications.opened_in(changes) ++ opened_before(earlier, document))
      |> Enum.uniq()
      |> Enum.sort()

    %{changes: changes, opened: opened, in_force: newest}
  end

  # The candidate's document, read once, and only when something is compared with it.
  defp candidate_document(nil = _id, _newest, _earlier), do: nil
  defp candidate_document(id, id, []), do: nil
  defp candidate_document(id, _newest, _earlier), do: Assistants.document(id)

  defp changes_against(same, same, _document), do: []

  defp changes_against(in_force, _id, document),
    do: Applications.assistant_changes(Assistants.document(in_force), document)

  defp opened_before([], _document), do: []
  defp opened_before(earlier, document), do: opened_against(earlier, {nil, document})

  # D-214: what a document, `{id, nil}` once kept or `{nil, read}` before, opens that the document
  # of any of `in_force_ids` hides. With none in force, nothing hides it; the documents with its
  # own id are not read.
  defp opened_against(_in_force_ids, {nil, nil}), do: []
  defp opened_against([], carried), do: opened_against([nil], carried)

  defp opened_against(in_force_ids, {id, read}) do
    case Enum.uniq(in_force_ids) -- List.wrap(id) do
      [] ->
        []

      others ->
        document = assistant_document(read) || Assistants.document(id)

        others
        |> Enum.flat_map(&Applications.opened(Assistants.document(&1), document))
        |> Enum.uniq()
        |> Enum.sort()
    end
  end

  # D-214: the document a deployment carries: its candidate's for a promotion, its build's, or the
  # one read with its files, as `{id, nil}`, read only when it is compared, or `{nil, kept}` until
  # it is kept.
  defp carried_assistant(opts) do
    case {Keyword.get(opts, :carried_from), Keyword.get(opts, :build),
          Keyword.get(opts, :assistant)} do
      {%Deployment{assistant_document_id: id}, _build, _read} -> {id, nil}
      {nil, %Build{assistant_document_id: id}, _read} -> {id, nil}
      {nil, nil, nil} -> {nil, nil}
      {nil, nil, kept} -> {nil, kept}
    end
  end

  # D-EI: the export a deployment carries: its candidate's for a promotion, its build's, or the one
  # read with its files, kept or refused.
  defp carried_ei_export(opts) do
    case {Keyword.get(opts, :carried_from), Keyword.get(opts, :build),
          Keyword.get(opts, :ei_export)} do
      {%Deployment{} = from, _build, _read} -> {:carried, from}
      {nil, %Build{} = build, _read} -> {:carried, build}
      {nil, nil, read} -> read
    end
  end

  # Kept with the deployment that read it, after its assistant document, inside its decision.
  defp ei_export_kept(_application, {:carried, from}),
    do: [
      ei_export_document_id: from.ei_export_document_id,
      ei_export_refusal: from.ei_export_refusal
    ]

  defp ei_export_kept(application, {:ok, kept}),
    do: [ei_export_document_id: EiExport.keep(application.id, kept), ei_export_refusal: nil]

  defp ei_export_kept(_application, {:error, reasons}),
    do: [ei_export_document_id: nil, ei_export_refusal: reasons]

  defp ei_export_kept(_application, nil), do: [ei_export_document_id: nil, ei_export_refusal: nil]

  defp assistant_document(nil), do: nil
  defp assistant_document(%{document: document}), do: document
  defp assistant_document(document), do: document

  # The image with the prefixes refused, for the record, as `Ehos.Builds` keeps it.
  defp image_allowed(image) do
    case Installation.image_allowed(image) do
      :ok ->
        :ok

      {:error, reason, details: details} ->
        {:error, reason, details: Map.put(details, "image", image)}
    end
  end

  defp decided(scope, environment, image, parsed, opts) do
    name = parsed.manifest.application
    runtime = parsed.manifest.runtime

    # D-146: the build first, before any lock an expiry might wait for, so it either removed the
    # build before or waits for this decision and then finds the build named.
    # D-47: before the deployment's own locks and any role binding is read, so a binding being
    # removed is waited for and then seen (#553). An approval took it already.
    with :ok <- taken(Keyword.get(opts, :build)),
         :ok <- Authority.lock_bindings(:shared),
         {:ok, environment} <- Locks.held(environment, Cluster.name(name, environment.name)),
         # D-188: the services a preview copies, their rows before the application's.
         entries = Copies.locked(environment, runtime),
         known = Applications.lock_application({:name, name}),
         at = Checks.authority_scope(known, environment),
         :ok <- allowed(scope, @deploy, at),
         # D-237: an image the installation's environments would not run, whether deployed or
         # promoted, whose approval comes here without deploy/5's checks. After the capability
         # (on an approval, the requester's, and the approver holds ehos.release.approve there),
         # so the refusal goes only to someone who governs the application there.
         :ok <- image_allowed(image),
         :ok <- Checks.its_own(environment, known),
         # D-175: a registered workload never changes its kind. After the capability, so the
         # refusal tells only a person who may deploy the application there what it was
         # registered as.
         :ok <- Applications.same_kind(known, parsed),
         # D-175: a utility service it calls in production runs there.
         :ok <- Checks.services_deployed(environment, runtime),
         # #1614: nor does a utility service stop serving the applications that call it.
         :ok <- Checks.serves_its_callers(environment, known, runtime),
         :ok <- as_previewed(known, environment, opts),
         :ok <- assistant_as_shown(known, environment, opts),
         :ok <- ei_export_as_shown(known, environment, opts),
         assistant = carried_assistant(opts),
         {:ok, opened} <-
           authority_allowed(
             Keyword.get(opts, :approver, scope),
             known,
             environment,
             {parsed, assistant},
             at
           ),
         {:ok, personal} <-
           ei_export_allowed(Keyword.get(opts, :approver, scope), known, environment, opts, at),
         {:ok, bound} <- bound(environment, name, runtime),
         :ok <- first_refusal(Checks.naming(environment, name, runtime)),
         :ok <- first_refusal(Checks.kept(environment, known, runtime)),
         {copies, skipped} = Copies.wanted(entries, environment),
         # D-188, D-190: a copy the template no longer gives, before the quota is counted.
         withdrawn = Copies.withdrawn(environment, copies),
         # D-143: before OpenBao is asked, so a deployment that cannot fit is refused at once;
         # D-188: with the copies it brings.
         :ok <- Fit.roomy(environment, [{known, runtime} | Copies.workloads(copies)]),
         {:ok, secrets} <- Checks.resolved_secrets(known, environment, runtime),
         {:ok, copies} <- copies_checked(environment, {name, runtime}, copies),
         # D-132: a promotion's check of the readers there, under the environment's lock, so it
         # sees every deployment decided there before it.
         {:ok, checked} <- checked(Keyword.get(opts, :check), environment),
         {:ok, version} <- Applications.record_version(scope, parsed),
         application = version.application,
         :ok <- created_as_previewed(known, application, environment, opts),
         {:ok, activation} <- Applications.put_version_in_force(scope, version, environment),
         {:ok, data} <- claimed(environment, application, bound) do
      objects = %{
        application: name,
        environment: environment.name,
        image: image,
        runtime: runtime,
        data: data,
        seed: seeded(environment),
        secrets: secrets,
        publishes: published(parsed.manifest),
        subscribes: parsed.manifest.subscribes
      }

      deployment =
        recorded(
          scope,
          {application, environment, version},
          Checks.entry_names(name, runtime),
          objects,
          opts
          |> Keyword.put(:assistant_document_id, assistant_kept(application, assistant))
          |> Keyword.merge(ei_export_kept(application, carried_ei_export(opts)))
        )

      made = copied(environment, application, copies)
      copies_record = Map.merge(copies_named(made), withdrawn_named(skipped, withdrawn))

      {:ok, deployment,
       scope: {:application, application.id, environment.id},
       details:
         Map.merge(checked, %{
           "deployment_id" => deployment.id,
           "activation" => opened_in(activation, opened),
           "data" => data && %{"resource" => data.resource, "schema" => data.schema}
         })
         |> Map.merge(copies_record)
         |> Map.merge(exports_personal(personal))}
    end
  end

  # D-188, rule 3: what would refuse a deployment of the copy there refuses the application's, with
  # the service named; a build already in force there is not checked again. Each new copy's object
  # is locked before its names are checked, as the application's is, and no two of the workloads
  # decided here may share a name, since neither is in force yet for the other's check to see.
  defp copies_checked(environment, {name, runtime}, copies) do
    own = Checks.entry_names(name, runtime)

    copies
    |> Enum.reduce_while({:ok, [], %{name => own}}, fn copy, {:ok, checked, held} ->
      case copy_checked(environment, copy, held) do
        {:ok, copy, held} ->
          {:cont, {:ok, [copy | checked], held}}

        {:error, reason, details: details} ->
          {:halt, {:error, reason, details: Map.put(details, "service", copy.service.name)}}
      end
    end)
    |> then(fn
      {:ok, checked, _held} -> {:ok, Enum.reverse(checked)}
      refused -> refused
    end)
  end

  defp copy_checked(_environment, %Copies{there?: true} = copy, held), do: {:ok, copy, held}

  defp copy_checked(environment, copy, held) do
    service = copy.service
    runtime = copy.parsed.manifest.runtime
    names = Checks.entry_names(service.name, runtime)
    # Out of `Locks`' order, after rows: safe, since every other holder of a copy's object lock
    # takes the environment's lock first, which this decision holds, or no row at all.
    _locked = Locks.locked(Cluster.name(service.name, environment.name))

    with :ok <- not_held(names, held),
         :ok <- first_refusal(Checks.naming(environment, service.name, runtime)),
         :ok <- first_refusal(Checks.kept(environment, service, runtime)),
         {:ok, secrets} <- Checks.resolved_secrets(service, environment, runtime) do
      {:ok, %{copy | secrets: secrets}, Map.put(held, service.name, names)}
    end
  end

  defp not_held(names, held) do
    case for(
           {other, theirs} <- held,
           taken = names -- (names -- theirs),
           taken != [],
           do: {other, taken}
         ) do
      [] ->
        :ok

      [{other, taken} | _more] ->
        {:error, :name_taken, details: %{"names" => taken, "held_by" => other}}
    end
  end

  # D-188, rule 3: in a preview, each copy not there yet is put in force as its source's build,
  # decided as the entry's setter, with the template as its origin; then the service agreements, of
  # every copy, and those the template gave before for a service not copied now withdrawn. What
  # each was made of, for the record of the application's deployment.
  defp copied(%Environment{type: :ephemeral} = environment, caller, copies) do
    made =
      for copy <- copies do
        deployment = if copy.there?, do: nil, else: copy_made(environment, copy)

        %{
          "service" => copy.service.name,
          "deployment_id" => deployment && deployment.id,
          "from_deployment_id" => copy.from.id,
          "set_by" => copy.setter.id
        }
      end

    withdrawn = Copies.agreed(copies, caller, environment)
    {made, withdrawn}
  end

  defp copied(%Environment{}, _caller, []), do: {[], []}

  # D-41: a manifest before v10, and a utility service's, publishes no event.
  defp published(%{offers: %{publishes: publishes}}) when is_list(publishes), do: publishes
  defp published(_manifest), do: []

  defp copy_made(environment, copy) do
    setter = Scope.for_person(copy.setter)
    service = copy.service
    runtime = copy.parsed.manifest.runtime
    version = copy.from.manifest_version
    {:ok, _activation} = Applications.put_version_in_force(setter, version, environment)

    objects = %{
      application: service.name,
      environment: environment.name,
      image: copy.from.image,
      runtime: runtime,
      data: nil,
      seed: seeded(environment),
      secrets: copy.secrets,
      # D-175: a utility service publishes and subscribes to no event.
      publishes: [],
      subscribes: []
    }

    recorded(
      setter,
      {service, environment, version},
      Checks.entry_names(service.name, runtime),
      objects,
      carried_from: copy.from,
      from_template_id: environment.template_id
    )
  end

  # What the record of the application's deployment says of the copies, where there are any: those
  # made or kept, and the services whose agreements from the template it withdrew.
  defp copies_named({[], []}), do: %{}

  defp copies_named({made, withdrawn}),
    do: %{"copies" => made, "agreements_withdrawn" => withdrawn}

  # D-188, rule 3: the entries skipped and why, and the copies withdrawn, where there are any.
  defp withdrawn_named(skipped, withdrawn) do
    %{"copies_skipped" => skipped, @copies_withdrawn => withdrawn}
    |> Map.reject(fn {_key, value} -> value == [] end)
  end

  defp taken(nil), do: :ok
  defp taken(%Build{id: id}), do: Builds.take(id)

  defp checked(nil, _environment), do: {:ok, %{}}

  defp checked(check, environment) do
    case check.(environment) do
      :ok -> {:ok, %{}}
      {:ok, details} when is_map(details) -> {:ok, details}
      refused -> refused
    end
  end

  @doc """
  What a record of a deployment or a promotion's approval of `parsed`, once the manifest is read,
  says of the hosts outside the installation it names, allowed or refused (D-135): `"egress"`, each `host:port`, sorted, or nothing when it names none.
  """
  @spec egress_details(Manifest.parsed()) :: map()
  def egress_details(%{manifest: %{runtime: %EhosYaml{egress: []}}}), do: %{}

  def egress_details(%{manifest: %{runtime: %EhosYaml{egress: egress}}}),
    do: %{"egress" => for(host <- Checks.sorted_egress(egress), do: "#{host.host}:#{host.port}")}

  @doc """
  What a record of a deployment or a promotion's approval of `parsed`, once the manifest is read,
  says of the integration events it publishes and subscribes to (D-41): `"publishes"` and
  `"subscribes"`, each the events' names, sorted, and each left out when it names none.
  """
  @spec events_details(Manifest.parsed()) :: map()
  def events_details(%{manifest: manifest}) do
    %{}
    |> put_names("publishes", Enum.map(published(manifest), & &1.name))
    |> put_names("subscribes", Enum.map(manifest.subscribes, & &1.name))
  end

  defp put_names(details, _key, []), do: details
  defp put_names(details, key, names), do: Map.put(details, key, Enum.sort(names))

  @doc """
  The deployment in force of an application in each environment where one is, by the
  environment's id.
  """
  @spec in_force_by_environment(Ecto.UUID.t()) :: %{Ecto.UUID.t() => Deployment.t()}
  defdelegate in_force_by_environment(application_id), to: Reads

  @typedoc "A deployment in force in a production environment, as the `ei` role's reads take it."
  @type in_force_in_production :: %{
          application: String.t(),
          application_id: Ecto.UUID.t(),
          environment: String.t(),
          environment_id: Ecto.UUID.t(),
          deployment: Ecto.UUID.t(),
          image: String.t(),
          ei_export_document_id: Ecto.UUID.t() | nil,
          ei_export_refusal: [String.t()] | nil
        }

  @doc """
  The deployment in force of each application in each production environment not removed, with
  the application's and the environment's names and ids, the deployment's image, and the export
  document it carries or the reasons EHOS refused the one it brought, sorted by those names: what
  the `ei` role's catalog is made from (D-EI); it does not name one that brought neither. A utility
  service is left out: it exports nothing (D-175).
  """
  @spec in_force_in_production() :: [in_force_in_production()]
  defdelegate in_force_in_production(), to: Reads

  @doc """
  The deployment in force of the application named `application` in the production environment
  named `environment`, as `in_force_in_production/0` gives each, or nil when there is none.
  """
  @spec in_force_in_production(String.t(), String.t()) :: in_force_in_production() | nil
  defdelegate in_force_in_production(application, environment), to: Reads

  @doc """
  The public entries of each application's deployment in force in each production environment
  not removed, sorted by the application's and the environment's name; an application with no
  public entry there is left out. What a domain may be mapped to (D-155). With
  `application_id: id`, only that application's.
  """
  @spec public_entries_in_production([{:application_id, Ecto.UUID.t()}]) :: [
          %{application: Application.t(), environment: Environment.t(), entries: [String.t()]}
        ]
  def public_entries_in_production(opts \\ [])

  def public_entries_in_production(application_id: id),
    do: Reads.public_entries_in_production({:application, id})

  def public_entries_in_production([]), do: Reads.public_entries_in_production(:all)

  @doc """
  The public entries of the deployment in force of the application `application_id` in the
  production environment `environment_id`, as `public_entries_in_production/0` gives them, or
  `[]`.
  """
  @spec public_entries_in_production(Ecto.UUID.t(), Ecto.UUID.t()) :: [String.t()]
  def public_entries_in_production(application_id, environment_id) do
    case Reads.public_entries_in_production({application_id, environment_id}) do
      [%{entries: entries}] -> entries
      [] -> []
    end
  end

  @doc "The public entries of a deployment's `spec`, in the order its manifest serves them."
  @spec public_entries(map()) :: [String.t()]
  defdelegate public_entries(spec), to: Reads

  @doc """
  The public entry whose host is `PHX_HOST`, among a deployment's public `entries`, as the operator
  names it (`Ehos.Cluster.host_entry/1`): only its mapped domain changes where sign-in returns
  (D-155).
  """
  @spec host_entry([String.t()]) :: String.t() | nil
  defdelegate host_entry(entries), to: Ehos.Cluster

  @doc """
  Sets the mapped domains the deployments of `application_id` in `environment_id` are written
  with, in `spec.domains` (D-155), as `Ehos.Deployments.Serving.serve/3` does, under
  `lock_served_domains/2`. A caller that reads what it serves before the call takes that lock
  first, in the same transaction.
  """
  @spec serve_domains(Ecto.UUID.t(), Ecto.UUID.t(), [Serving.domain()]) :: :ok
  defdelegate serve_domains(application_id, environment_id, domains), to: Serving, as: :serve

  @doc """
  Holds, until the transaction it runs in ends, the mapped domains of `application_id` in
  `environment_id`, as `Ehos.Deployments.Serving.lock/2` does.
  """
  @spec lock_served_domains(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok
  defdelegate lock_served_domains(application_id, environment_id), to: Serving, as: :lock

  @doc """
  The mapped domains served there and what the operator last reported of them, as
  `Ehos.Deployments.Serving.served/2` gives them.
  """
  @spec served_domains(Ecto.UUID.t(), Ecto.UUID.t()) :: Serving.served()
  defdelegate served_domains(application_id, environment_id), to: Serving, as: :served

  @doc """
  In each of the environments `environment_ids`, the names of the applications whose deployment
  in force there names another application in its `signIn`, by `{environment_id, name named}`,
  sorted: those given its canonical address (D-68), whose calls there stop once its entry `web` is
  mapped (D-155). One query for them all.
  """
  @spec naming_in_sign_in([Ecto.UUID.t()]) :: %{{Ecto.UUID.t(), String.t()} => [String.t()]}
  defdelegate naming_in_sign_in(environment_ids), to: Reads

  @doc """
  The first deployment of each of an application's versions that a deployment carried, by the
  version's id. Only its `id`, `manifest_version_id`, `environment_id`, `deployed_by_id` and
  `inserted_at` are read; every other field is nil.
  """
  @spec first_by_version(Ecto.UUID.t()) :: %{Ecto.UUID.t() => Deployment.t()}
  defdelegate first_by_version(application_id), to: Reads

  @doc "Gets deployments by id, each with its promotion (D-105)."
  @spec get_deployments([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => Deployment.t()}
  defdelegate get_deployments(ids), to: Reads

  @doc """
  Decides a production deployment from an approved promotion (D-105), inside the approval's
  transaction: the decision `deploy/5` makes, under the same locks, of `image` with `parsed`, the
  candidate's manifest, for `requester`, who must still hold `ehos.application.deploy` there and is
  its deployer. `approver` is the one who must also hold `ehos.application.register` there when
  the manifest's authority is not the one in force (D-52), or when the candidate's export document
  starts to let out a personal value, or lets a value out as it is that production's lets out as
  a pseudonym (D-EI, D-119); the decision records their fields as `exports_personal`. `shown` is what production was when the
  promotion was requested: `in_force:`, the digest of the version in force then, or nil, and
  `assistant_in_force:`, the id of the assistant document in force then, or nil (D-214), and
  `in_force_deployment:`, the id of the deployment in force then, or nil. Another document in force
  by now, or one that a deployment decided since carries, refuses it as `:changed`; so does
  `ei_export_in_force:`, the id of the export document in force then, or nil (D-EI). `candidate` is the deployment promoted: the one decided keeps no graph document of
  its own, and names the candidate's and the versions it skipped (D-123). `check`, when given, is
  run once the environment's lock is held, after every other check: `:ok`, or `{:ok, details}`
  merged into the decision's, lets the deployment be decided, and anything else is returned as its
  refusal (D-132).

  Returns what `Ehos.Audit.decide/4`'s function returns; the caller records it, and once its
  transaction has committed, writes the deployment's objects with `realise_promoted/1`.
  """
  @spec decide_promoted(
          Scope.t(),
          Scope.t(),
          Environment.t(),
          String.t(),
          Manifest.parsed(),
          [
            in_force: String.t() | nil,
            assistant_in_force: Ecto.UUID.t() | nil,
            ei_export_in_force: Ecto.UUID.t() | nil,
            in_force_deployment: Ecto.UUID.t() | nil
          ],
          Deployment.t(),
          (Environment.t() -> :ok | {:ok, map()} | {:error, term()} | {:error, term(), keyword()})
          | nil
        ) :: {:ok, Deployment.t(), keyword()} | {:error, term()} | {:error, term(), keyword()}
  def decide_promoted(
        requester,
        approver,
        %Environment{} = environment,
        image,
        parsed,
        shown,
        %Deployment{} = candidate,
        check \\ nil
      ),
      do:
        decided(
          requester,
          environment,
          image,
          parsed,
          [
            in_force: Keyword.fetch!(shown, :in_force),
            assistant_in_force: Keyword.fetch!(shown, :assistant_in_force),
            ei_export_in_force: Keyword.fetch!(shown, :ei_export_in_force),
            in_force_deployment: Keyword.fetch!(shown, :in_force_deployment)
          ] ++
            [approver: approver, carried_from: candidate, check: check]
        )

  @doc """
  Writes the objects of a deployment `decide_promoted/7` decided, once its transaction has
  committed, as `deploy/5` does after its own decision.
  """
  @spec realise_promoted(Deployment.t()) ::
          {:ok, Deployment.t()} | {:error, {:cluster_refused | :superseded, Deployment.t()}}
  def realise_promoted(%Deployment{} = deployment), do: Realisation.realised(deployment)

  @doc """
  Moves each deployment of `application_id` in force in `environment_ids` whose unpinned secrets
  resolve otherwise now than when it was decided (D-99): a secret it is given unpinned set again,
  or the environment's own value set where it was given its template's default. A pinned version
  is kept as it is (FM-25). Each is a deployment of its own, recorded as `deployment.rotate` by
  `scope`: the latest in force there, with the same image and manifest and those secrets resolved
  again, decided under the locks a deployment takes. It keeps the deployer of the one it replaces,
  and the identity that one was deployed through (D-110): `scope` is who rotated it, in its
  record, never its deployer, so four eyes still knows who put the image there (D-105); the
  governance plane's own pass names nobody, and the setter is in the setting's record. Nothing is
  recorded for one that has nothing to move, nor for one whose latest deployment was already given
  the same and did not stay in force: a value its workload cannot start with is not rolled out
  again until it is set again.

  A setting moves the deployments where it was made, which its setter may manage: the
  environment's, or its template's ephemeral environments'. The decisions are made here; their
  objects are written by a task, and by the poller when that task did not (D-65). Returns the
  deployments made.
  """
  @spec rotate(Scope.t(), Ecto.UUID.t(), [Ecto.UUID.t()]) :: [Deployment.t()]
  defdelegate rotate(scope, application_id, environment_ids), to: Rotation

  @doc """
  `rotate/2` for every application, as the governance plane's own decision (`Scope.governance/0`):
  the poller's pass finishes what a setting's rotation did not (D-65, D-99).
  """
  @spec rotate_lagging() :: [Deployment.t()]
  defdelegate rotate_lagging, to: Rotation

  @doc """
  Gives the role bindings from their template to each ephemeral environment whose version has been
  in force for longer than `pending_after` milliseconds without them, as the governance
  plane's own decision (`Scope.governance/0`): the poller's pass finishes what a deployment could
  not (D-161, rule 3). The wait leaves a deployment being made the time to give them itself. An
  environment whose first deployment failed in the cluster gets them with its next deployment.
  Returns the role bindings made.
  """
  @spec give_missed_role_bindings(pending_after: non_neg_integer()) ::
          [Ehos.Authority.RoleBinding.t()]
  def give_missed_role_bindings(opts) do
    pending_after = Keyword.fetch!(opts, :pending_after)

    # Each in turn, so one whose give fails leaves the others theirs, and is given again next pass.
    for {environment_id, application_id} <- TemplateEntries.awaiting_role_bindings(),
        Reads.in_force_for?(application_id, environment_id, pending_after),
        {:ok, bound} <- [missed(environment_id)],
        binding <- bound,
        do: binding
  end

  # A defect in one environment's give is logged, by its kind, and the others are given all the
  # same: raised, it would stop every pass at that environment, and restart the poller each time.
  defp missed(environment_id) do
    given(:role_bindings, environment_id, fn ->
      TemplateEntries.give_role_bindings(Scope.governance(), environment_id)
    end)
  rescue
    error ->
      Logger.error(
        "the role_bindings from a template were not given to #{environment_id}: #{inspect(error.__struct__)}"
      )

      :not_given
  end

  @doc """
  Finishes the teardowns the cluster has not caught up with (D-100, D-101), from the
  `EhosDeployment` objects the poller listed: deletes each object, not being deleted, whose spec
  names a deployment of a removed environment, as one the writer wrote after the teardown, or one
  whose deletion was refused; and deletes the resource bindings of removed environments whose
  schema no object names any more, which kept those names reserved while the operator dropped
  them. Deletes too the object of a preview's copy of a utility service that is no longer in force
  while the preview lives (D-188), unless a newer copy holds its name. Returns what it deleted.

  An object is matched by the deployment its spec names, never by its name alone: an environment's
  name comes back once it is removed, and the same application deployed in a new environment of
  that name writes an object of the same name.

  `listed_at` is when the objects were listed. A binding is released only for an environment
  removed a minute or more before then: a write that passed its check before the teardown committed
  has landed by then, so an object it wrote is in the listing, and its schema stays reserved.
  """
  @spec settle_teardowns(%{String.t() => map()}, DateTime.t()) :: %{
          objects: [String.t()],
          bindings: non_neg_integer()
        }
  defdelegate settle_teardowns(objects, listed_at \\ DateTime.utc_now()), to: Teardown

  @doc """
  Deletes each `EhosDeployment` object a deployment in the environment `environment_id` wrote,
  once the decision that took the environment down has committed (D-100, D-101): whatever that
  deployment's state, a failed one included, which nothing else would delete, and its finalizer
  drops its data. An object is found by the deployment its spec names, never by its name. One the
  cluster refuses, or a listing that fails, is logged and left to `settle_teardowns/2`. An
  environment that is not removed keeps its objects: nothing is deleted.
  """
  @spec delete_environment_objects(Ecto.UUID.t()) :: :ok
  defdelegate delete_environment_objects(environment_id), to: Teardown

  @doc """
  Whether any `EhosDeployment` object names the environment `environment_name`, deleting or not:
  a name comes back for a new environment only once none does (D-58, D-100), so nothing of the
  environment that had it is left.
  """
  @spec any_object_in(String.t()) :: {:ok, boolean()} | {:error, Ehos.Cluster.error()}
  defdelegate any_object_in(environment_name), to: Teardown

  @doc """
  Withdraws every requested promotion of the candidates `candidate_ids`, which are no longer
  active: superseded, or taken down with their environment (D-100, D-105). Call it inside the
  transaction that moved them. Each withdrawal is recorded as `scope`'s, the governance plane's
  when nobody made it. Returns the promotions withdrawn. `Ehos.Promotions` decides every other
  move of a promotion.
  """
  @spec withdraw_with_candidates([Ecto.UUID.t()], Scope.t() | nil) :: [Promotion.t()]
  defdelegate withdraw_with_candidates(candidate_ids, scope \\ Scope.governance()),
    to: PromotionWithdrawal

  @typedoc """
  A secret set (`set_secret/5`, `set_secret_guarded/5`), and the deployments moved to its new
  version.
  """
  @type secret_set :: %{secret: Secret.t(), version: pos_integer(), rotated: [Deployment.t()]}

  @doc """
  Sets `name` for `application` `where` to `value` (`Ehos.Secrets.set/5`). Once the setting has
  committed, every deployment in force given the secret unpinned is moved to the new version
  (`rotate/3`), each recorded as `deployment.rotate`, and `rotated` lists them; a pinned
  deployment keeps the version it resolved (D-99, FM-25). What goes wrong moving them leaves the
  setting as it is, told, and the poller's pass moves them (`rotate_lagging/0`). A caller that
  answers a person calls `set_secret_guarded/5` instead.
  """
  @spec set_secret(Scope.t() | nil, String.t(), Secrets.where(), String.t(), term()) ::
          {:ok, secret_set()} | {:error, Secrets.refusal()}
  defdelegate set_secret(scope, application, where, name, value), to: Rotation

  @doc """
  `set_secret/5` for a caller that answers a person, the console's page and EHOS's API: the
  setting is `Ehos.Secrets.set_guarded/5`, which answers a crash inside it, whose report could
  carry the value, as `{:error, :secrets_unavailable}` (#506).
  """
  @spec set_secret_guarded(Scope.t() | nil, String.t(), Secrets.where(), String.t(), term()) ::
          {:ok, secret_set()} | {:error, Secrets.refusal()}
  defdelegate set_secret_guarded(scope, application, where, name, value), to: Rotation

  @doc """
  Deletes `name` for `application` `where` (`Ehos.Secrets.delete/5`), refused while a deployment
  that may be in force resolves to it, pinned or not (D-103): its spec names each secret's path.
  """
  @spec delete_secret(Scope.t() | nil, String.t(), Secrets.where(), String.t()) ::
          {:ok, Secret.t()} | {:error, Secrets.refusal()}
  defdelegate delete_secret(scope, application, where, name), to: Rotation

  # D-98: an application is seeded in an ephemeral environment only, with the profile the
  # environment got from its template; never in production, whatever its manifest says.
  defp seeded(%Environment{type: :ephemeral, seed_profile: profile}), do: %{profile: profile}
  defp seeded(%Environment{}), do: nil

  defp allowed(scope, capability, at) do
    if Authority.allowed?(principal(scope), capability, at),
      do: :ok,
      else: {:error, :forbidden, scope: at, details: %{"needs" => capability}}
  end

  # D-52: a deployment that puts another authority in force needs what registering it needs; and
  # D-214, so does one that opens to an assistant a capability the deployment in force hides.
  # #2052: what it opens is counted against each deployment there that may be in force, not only
  # the newest, which may fail.
  defp authority_allowed(scope, application, environment, {parsed, assistant}, at) do
    in_force = application && Applications.version_in_force(application, environment)

    opened = opened_there(application, environment, assistant)
    change = Applications.authority_change(in_force, parsed.authority_digest)

    if Checks.registers?(change, opened), do: registers(scope, opened, at), else: {:ok, []}
  end

  defp opened_there(_application, _environment, {nil, nil}), do: []
  defp opened_there(nil, _environment, assistant), do: opened_against([], assistant)

  defp opened_there(application, environment, assistant) do
    pair = {application.id, environment.id}

    [pair]
    |> Reads.assistant_document_ids_may_be_in_force()
    |> Map.get(pair, [])
    |> opened_against(assistant)
  end

  # What it opens is recorded with the refusal, as it is with the deployment.
  defp registers(scope, opened, at) do
    case allowed(scope, @register, at) do
      :ok ->
        {:ok, opened}

      {:error, :forbidden, refusal} when opened == [] ->
        {:error, :forbidden, refusal}

      {:error, :forbidden, refusal} ->
        {:error, :forbidden,
         Keyword.update!(refusal, :details, &Map.put(&1, "opens_to_assistants", opened))}
    end
  end

  # D-214: the capabilities a deployment opens to an assistant, in the difference its activation
  # records, and left out when it opens none, as `Applications.json_diff/1` leaves them out.
  defp opened_in(activation, []), do: activation

  defp opened_in(activation, opened),
    do: update_in(activation, ["diff"], &Map.put(&1, :capabilities_opened, opened))

  # D-214: kept with the deployment that read it, inside its decision; one carried is named again.
  defp assistant_kept(_application, {id, _document}) when is_binary(id), do: id
  defp assistant_kept(_application, {nil, nil}), do: nil
  defp assistant_kept(application, {nil, kept}), do: Assistants.keep(application.id, kept)

  # An application EHOS did not know had no row to lock: one submitted and deployed meanwhile is
  # waited for by its creation, and its row is locked once there is one.
  defp created_as_previewed(nil, application, environment, opts) do
    application.id |> Applications.lock_application() |> as_previewed(environment, opts)
  end

  defp created_as_previewed(_known, _application, _environment, _opts), do: :ok

  defp as_previewed(application, environment, opts) do
    with {:ok, shown} <- Keyword.fetch(opts, :in_force),
         in_force = application && Applications.version_in_force(application, environment),
         now when now != shown <- in_force && in_force.digest do
      {:error, :changed, details: %{"previewed" => shown, "in_force" => now}}
    else
      _same_or_unasked -> :ok
    end
  end

  # D-214 (#2053, #2259): a promotion's approval, and a deployment a person confirms, are bound to
  # the assistant document their review or preview compared with, as they are to the version in
  # force. With the deployment that carried it (#2466), also to the documents that may be in
  # force: each one decided since must carry the same document, or what the review or preview said
  # is opened may not be what is.
  defp assistant_as_shown(application, environment, opts) do
    with {:ok, shown} <- Keyword.fetch(opts, :assistant_in_force),
         true <- application != nil,
         false <- assistant_unchanged?(application, environment, shown, opts) do
      {:error, :changed, details: %{"assistant_document_changed" => true}}
    else
      _same_or_unasked -> :ok
    end
  end

  defp assistant_unchanged?(application, environment, shown, opts),
    do: assistant_as_shown?(application.id, environment.id, shown, opts[:in_force_deployment])

  # D-EI: a promotion's approval is bound to production's export document as its review compared
  # the candidate's with, as it is to the assistant document.
  defp ei_export_as_shown(application, environment, opts) do
    with {:ok, shown} <- Keyword.fetch(opts, :ei_export_in_force),
         true <- application != nil,
         false <-
           ei_export_as_shown?(application.id, environment.id, shown, opts[:in_force_deployment]) do
      {:error, :changed, details: %{"ei_export_document_changed" => true}}
    else
      _same_or_unasked -> :ok
    end
  end

  # D-EI: a promotion whose candidate starts to let out a personal value, or lets a value out as it
  # is that was a pseudonym for recipients, as its review showed it, widens authority (D-119): its
  # approver also holds ehos.application.register there. The fields go with the decision's record,
  # or with the refusal's.
  defp ei_export_allowed(approver, application, environment, opts, at) do
    case personal_started(application, environment, opts) do
      [] -> {:ok, []}
      personal -> personal_registered(approver, personal, at)
    end
  end

  defp personal_registered(approver, personal, at) do
    case allowed(approver, @register, at) do
      :ok ->
        {:ok, personal}

      {:error, :forbidden, refusal} ->
        {:error, :forbidden,
         Keyword.update!(refusal, :details, &Map.merge(&1, exports_personal(personal)))}
    end
  end

  # Only a promotion is bound to production's export document; its candidate's is the one it
  # carries.
  defp personal_started(application, environment, opts) do
    with {:ok, shown} <- Keyword.fetch(opts, :ei_export_in_force),
         %Deployment{ei_export_document_id: id} when is_binary(id) <-
           Keyword.get(opts, :carried_from) do
      EiExport.personal_started(
        EiExport.document(shown),
        EiExport.document(id),
        let_out(application, environment, shown)
      )
    else
      _none -> []
    end
  end

  # The rows of deployments and activations are read with no lock of their own: the environment's
  # and the object's, which the decision holds, order each decision there, and an activation
  # meanwhile only takes documents off the list (`ei_exports_let_out/1`). `shown` is compared as
  # production's own.
  defp let_out(%Application{id: id}, environment, shown) do
    pair = {id, environment.id}

    [pair]
    |> ei_exports_let_out()
    |> Map.get(pair, [])
    |> List.delete(shown)
    |> EiExport.documents()
    |> Map.values()
  end

  defp exports_personal([]), do: %{}
  defp exports_personal(personal), do: %{"exports_personal" => personal}

  # FM-28: a need the environment cannot bind refuses the deployment before anything is written.
  defp bound(environment, application, runtime) do
    needs = Checks.needs(environment, application, runtime)

    case for(%{need: need, binding: {:refused, why}} <- needs, do: "needs.#{need}: #{why}") do
      [] ->
        {:ok,
         for(
           %{asks: asks, resolved: {:ok, resource, schema}} <- needs,
           do: {asks.engine, resource, schema}
         )}

      reasons ->
        {:error, :unbound, details: %{"needs" => reasons}}
    end
  end

  defp first_refusal([]), do: :ok

  defp first_refusal([{reason, details} | _rest]),
    do: {:error, reason, details: details}

  defp claimed(_environment, _application, []), do: {:ok, nil}

  defp claimed(environment, application, [{kind, resource, schema}]) do
    case Resources.claim(environment, application, kind, resource, schema) do
      {:ok, binding} ->
        # D-100: an ephemeral environment's data is dropped when its deployment goes; one made
        # before D-98, which nothing takes down, keeps its own. D-170: and whether an earlier
        # deployment had it ready.
        {:ok,
         %{
           resource: resource.name,
           schema: schema,
           reclaim: environment.type == :ephemeral and not is_nil(environment.application_id),
           ready: not is_nil(binding.data_ready_at),
           # D-196: where the register says the data is, which the operator acts at alone, read
           # after the claim: the register refuses a list that moves a bound resource.
           location: Resources.location(resource.name)
         }}

      {:error, {:schema_taken, schema}} ->
        {:error, :schema_taken, details: %{"schema" => schema}}

      {:error, :moved} ->
        {:error, :binding_moved}

      # #1691: the chart stopped listing it since the need was resolved.
      {:error, {:not_listed, unlisted}} ->
        {:error, :unbound,
         details: %{
           "needs" => ["needs.database: " <> Checks.not_listed(unlisted, environment.name)]
         }}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:error, changeset}
    end
  end

  # D-65: the spec its object is written with is kept, its own id in it, so that the poller writes
  # again exactly what was decided.
  #
  # D-81, D-140: the first deployment there that asks to read the people or to send mail makes its
  # workload a principal, which the record of an agreement for it names.
  #
  # D-123: a deployment keeps the graph documents it brought, or a promotion's those of the
  # candidate it is made from, and names the versions either skipped.
  defp recorded(scope, {application, environment, version}, names, objects, opts) do
    id = Ecto.UUID.generate()
    image = objects.image
    [_repository, digest] = String.split(image, "@", parts: 2)
    spec = Cluster.spec(objects, id)

    _workload =
      if spec["people"] == "read" or is_map(spec["mail"]),
        do: Workloads.ensure!(application.id, environment.id)

    graph = Keyword.get(opts, :graph, Landscape.none())
    from = Keyword.get(opts, :carried_from)
    build = Keyword.get(opts, :build)

    deployment =
      Repo.insert!(%Deployment{
        id: id,
        application_id: application.id,
        environment_id: environment.id,
        manifest_version_id: version.id,
        image: image,
        image_digest: digest,
        manifest_digest: version.digest,
        authority_digest: version.authority_digest,
        names: names,
        object: Cluster.name(application.name, environment.name),
        state: :pending,
        spec: spec,
        graph_skipped_versions: if(from, do: from.graph_skipped_versions, else: graph.skipped),
        # D-129: a promotion's deployment keeps its candidate's source, as it keeps its image.
        source: if(from, do: from.source, else: Keyword.get(opts, :source)),
        # D-146: and its build, which a promotion carries to production.
        build_id: built_from(from, build),
        # D-214: and the assistant document it carries, its candidate's or its build's.
        assistant_document_id:
          Keyword.get(opts, :assistant_document_id, from && from.assistant_document_id),
        # D-EI: and the export document it carries or the reasons it was refused, its
        # candidate's for a promotion.
        ei_export_document_id:
          Keyword.get(opts, :ei_export_document_id, from && from.ei_export_document_id),
        ei_export_refusal: Keyword.get(opts, :ei_export_refusal, from && from.ei_export_refusal),
        deployed_by_id: Scope.acting_person(scope).id,
        deployed_through_id: scope.deployment_identity && scope.deployment_identity.id,
        # D-188: a utility service's copy in a preview keeps the template that named it.
        from_template_id: Keyword.get(opts, :from_template_id)
      })

    :ok = documents(deployment, from, build, graph)
    # D-149: the database sessions there end first, under the lock opening one takes.
    :ok = DataAccess.end_for_deployment(scope, application.id, environment.id, deployment.id)
    deployment
  end

  defp built_from(%Deployment{build_id: build_id}, _build), do: build_id
  defp built_from(nil, %Build{id: id}), do: id
  defp built_from(nil, nil), do: nil

  # What a promotion's deployment carries from its candidate, or a build's from its build, or what
  # one from files brought.
  defp documents(deployment, %Deployment{} = from, _build, _graph),
    do: Landscape.carry(from, deployment)

  defp documents(deployment, nil, %Build{id: id}, _graph),
    do: Landscape.keep_built(deployment, id)

  defp documents(deployment, nil, nil, graph), do: Landscape.keep(deployment, graph)

  @doc """
  The environments `scope` may deploy to, in the order of their names: those its
  `ehos.application.deploy` reaches, but production, which is reached only by promotion (D-105).
  Whether it may deploy a manifest's application there is for `preview/3` to say, once the
  manifest names it.
  """
  @spec environments(Scope.t() | nil) :: [Environment.t()]
  def environments(scope) do
    held = Authority.scopes(principal(scope), @deploy)

    for environment <- Environments.list_environments(),
        environment.type != :production,
        Enum.any?(held, &Checks.reaches?(&1, environment)),
        do: environment
  end

  @doc """
  The environments of `environments/1` that a deployment of `application` may go to: those of no
  application, and its own ephemeral ones (D-98). With `nil`, an application EHOS does not know,
  those of no application.
  """
  @spec environments(Scope.t() | nil, Application.t() | nil) :: [Environment.t()]
  def environments(scope, application),
    do: Enum.filter(environments(scope), &(Checks.its_own(&1, application) == :ok))

  @typedoc """
  A deployment as an application's page lists it, with who decided it, or a deployment refused,
  from the audit record (FM-21), with who asked for it and why it was refused.
  """
  @type past ::
          %{
            kind: :deployment,
            at: DateTime.t(),
            deployment: Deployment.t(),
            by: String.t() | nil,
            next: next() | nil
          }
          | %{
              kind: :refused,
              at: DateTime.t(),
              id: Ecto.UUID.t(),
              image: String.t() | nil,
              digest: String.t() | nil,
              by: String.t() | nil,
              why: String.t()
            }

  @typedoc """
  The deployment decided next in the same environment, and what it changed against the one before
  it (#802): its image, its manifest, or the versions of its secrets (D-99), a rotation's only
  change, by name to someone who may list them and with none to anyone else. Empty when it changed
  none of them, as a deployment of the same again. A deployment superseded names the one that took
  its place: the first after it that neither failed nor was withdrawn.
  """
  @type next :: %{
          id: Ecto.UUID.t(),
          at: DateTime.t(),
          state: atom(),
          changes: [:image | :manifest | {:secrets, [String.t()]}]
        }

  @typedoc """
  An application's deployments in an environment: the one in force, the addresses of its public
  entries, and the deployments and refusals before it, newest first. Each deployment listed before
  it names the next one decided there, when it was read too (`next/0`); its `deployment` holds its
  `promotion`, the one that brought it to production (D-105), or nil.
  """
  @type history :: %{in_force: past() | nil, addresses: [String.t()], before: [past()]}

  @doc """
  The environments where `scope` may see the application's deployments, in the order of their
  names: those where it holds `ehos.application.deploy` or `ehos.application.register` for the
  application, but for another application's ephemeral environments (D-98, #647).
  """
  @spec visible_environments(Scope.t() | nil, Application.t()) :: [Environment.t()]
  defdelegate visible_environments(scope, application), to: Reads

  @doc """
  Which of `application_ids` `scope` may see in `environment`, by the rule `visible_environments/2`
  applies to one application (D-98, #647), with the scopes it holds read once: for the landscape
  of an environment (D-123).
  """
  @spec visible_applications(Scope.t() | nil | {:held, [Authority.scope()]}, Environment.t(), [
          Ecto.UUID.t()
        ]) :: [Ecto.UUID.t()]
  defdelegate visible_applications(scope, environment, application_ids), to: Reads

  @doc """
  The environment named `name`, for reading its landscape (D-123, #791): `{:ok, environment, held}`
  when `scope` may see some application there by D-98's rule, whether or not one is deployed, with
  `held`, the scopes it read, for `landscape_of_environment/2`. Otherwise as reading an
  application's deployments there answers a name it cannot read: `:not_found` to someone who holds
  `ehos.application.deploy` or `ehos.application.register` at the whole platform; `:forbidden` to
  anyone else, recorded as `deployment.read` with the name given, so that a name is not learned by
  asking. The scopes are read once either way, so neither answer takes longer for a name that is
  an environment's.
  """
  @spec landscape_environment(Scope.t() | nil, String.t()) ::
          {:ok, Environment.t(), [Authority.scope()]} | {:error, :not_found | :forbidden}
  defdelegate landscape_environment(scope, name), to: Reads

  @doc """
  The integration events in force in the environment named `name` (D-41): for each application
  `scope` may see there by D-98's rule, the events its version in force publishes and those of
  other applications it subscribes to, as `Ehos.Applications.events_in_force/2` gives them. The
  environment is found, or refused, as `landscape_environment/2` finds it. Nothing is recorded
  when it is read.
  """
  @spec events_in_force(Scope.t() | nil, String.t()) ::
          {:ok, Environment.t(), [Applications.events_in_force()]}
          | {:error, :not_found | :forbidden}
  defdelegate events_in_force(scope, name), to: Reads

  @doc """
  The deployment `id` of the application named `name`, for drawing the graph documents it carried
  (D-134, #890), with its application and environment, and the application's latest `active`
  deployment there when that is another, later one; for whoever may see the application there by
  D-98's rule, as its box in the landscape is, in an environment not removed. `:not_found` for an
  id that is no such deployment and for one `scope` may not see, alike, so that asking tells
  nothing; the scopes are read first either way. A deployment that is there and that `scope` may
  not see is recorded as a refused `deployment.read`, with what was given, as a read of
  deployments is, so that answer takes the record's write longer: one who holds a deployment's
  random id could tell by timing which application it is of, and no more.
  """
  @spec graph_deployment(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, Deployment.t(), Deployment.t() | nil} | {:error, :not_found}
  defdelegate graph_deployment(scope, name, id), to: Reads

  @doc """
  Whether `scope` may read the landscape of `environment`, as `landscape_environment/2` would let
  it, without recording anything: for a page that offers the landscape only to whom it opens.
  """
  @spec reads_landscape?(Scope.t() | nil, Environment.t()) :: boolean()
  defdelegate reads_landscape?(scope, environment), to: Reads

  @doc """
  The environments whose landscape `scope` may read, as `reads_landscape?/2` tells of each, by
  name: for the landscape's page to offer them (#1079). Nothing is recorded.
  """
  @spec landscape_environments(Scope.t() | nil) :: [Environment.t()]
  defdelegate landscape_environments(scope), to: Reads

  @doc """
  The environments whose landscape `scope` may read, as `landscape_environments/1` gives them, for
  `GET /api/v1/landscape/environments` (ehos-tools#546): `{:error, :forbidden}` to one who holds
  `ehos.application.deploy` and `ehos.application.register` nowhere, recorded as a refused
  `deployment.read` as a read of a landscape is; a list, empty or not, recorded nowhere, otherwise.
  """
  @spec listed_landscapes(Scope.t() | nil) :: {:ok, [Environment.t()]} | {:error, :forbidden}
  defdelegate listed_landscapes(scope), to: Reads

  @doc """
  Why `deployment`, still activating, waits for its data on a database outside the installation,
  as the operator says it in its object's `DataReady` condition (D-170): `%{reason:, message:}`,
  or nil when its data is ready, it is not activating, or its object cannot be read now. A reason
  from before the operator looked at the data, such as its environment not being ready, is the
  `DataReady` condition's too.
  `binding` is the application's binding there that a deployment used (`Ehos.Resources.used_binding/3`):
  the cluster is read only when it is on a database outside the installation.
  """
  @spec waiting(
          Deployment.t(),
          Application.t(),
          Environment.t(),
          Ehos.Resources.Binding.t() | nil
        ) ::
          %{reason: String.t(), message: String.t()} | nil
  def waiting(
        %Deployment{state: :activating},
        %Application{} = application,
        %Environment{} = environment,
        %{resource: %{provider: "external"}}
      ) do
    case Cluster.current().deployment_data_ready(Cluster.name(application.name, environment.name)) do
      {:ok, %{"status" => "False", "reason" => reason, "message" => message}}
      when is_binary(reason) and is_binary(message) ->
        %{reason: reason, message: message}

      _ready_or_unread ->
        nil
    end
  end

  def waiting(_deployment, _application, _environment, _binding), do: nil

  @doc """
  The application's deployments in `environment`, for someone who holds `ehos.application.deploy`
  or `ehos.application.register` for it there: the latest that the cluster has or is being given,
  which is in force, and the addresses of its public entries (D-55), a mapped domain's as
  D-155 serves it; then the other deployments
  and the deployments refused, newest first, at most `limit` of each (`history_limit/0`, the
  default). A refusal is listed when the decision refused it, which is once the manifest named the
  application.
  """
  @spec history(Scope.t() | nil, Application.t(), Environment.t(), [{:limit, pos_integer()}]) ::
          {:ok, history()} | {:error, :forbidden}
  defdelegate history(scope, application, environment, opts \\ []), to: Reads

  @doc """
  Whether `scope` may read the application's deployments in `environment`, as `history/4` would
  let it, without reading them: for a view of the environment that shows something else.
  """
  @spec reads_history?(Scope.t() | nil, Application.t(), Environment.t()) :: boolean()
  defdelegate reads_history?(scope, application, environment), to: Reads

  @doc "How many deployments, and how many refusals, `history/4` lists at most."
  @spec history_limit() :: pos_integer()
  defdelegate history_limit, to: Reads

  @doc """
  `history/4`, with the application and the environment named by their names, for EHOS's API
  (#413). Someone who may not read it there is refused, recorded as a refused `deployment.read`,
  which an allowed read is not; the console never refuses it, since an application's page offers
  only the environments `visible_environments/2` gives.

  A name that is no environment's not removed is `:not_found` for someone who holds
  `ehos.application.deploy` or `ehos.application.register` for the whole application, and so could
  read it in any environment, as `Ehos.Applications.review_named/4` tells it; a name that is no
  application's, for someone who holds one of them at the whole platform. Anyone else is refused as
  for names that exist, and the record keeps what they gave.
  """
  @spec history_named(Scope.t() | nil, String.t(), String.t(), [{:limit, pos_integer()}]) ::
          {:ok, history()} | {:error, :forbidden | :not_found}
  defdelegate history_named(scope, name, environment_name, opts \\ []), to: Reads

  @doc """
  What is deployed in `environment`, as `scope` may see it: each application whose deployments
  there it may see (`history/3`), with the deployment in force, in the order of the applications'
  names. Applications it may not see are left out, so it does not learn they are there.
  """
  @spec deployed(Scope.t() | nil, Environment.t()) :: [
          %{application: Application.t(), deployment: Deployment.t()}
        ]
  defdelegate deployed(scope, environment), to: Reads

  @doc """
  The deployments of the applications `application_ids` that failed and still say what is there,
  for Home (#2365): in each environment not removed, the latest deployment that succeeded or
  failed, when it failed in the last 7 days. A later deployment active or withdrawn there hides it; one
  still pending or activating, or superseded before it was written, does not. Only those `scope`
  may read in the application's own environments (`visible_environments/2`), newest failure first,
  with the application and the environment.
  """
  @spec failed_lately(Scope.t() | nil, [Ecto.UUID.t()]) :: [Deployment.t()]
  defdelegate failed_lately(scope, application_ids), to: Reads

  @typedoc """
  What a list of applications shows of one (#2366): the image in force in each production
  environment, by the environment's name; how many ephemeral environments it has open; and when it
  was last deployed.
  """
  @type facts :: %{
          in_production: [%{environment: String.t(), image: String.t()}] | nil,
          previews: non_neg_integer() | nil,
          last_deployed_at: DateTime.t() | nil
        }

  @doc """
  The `facts/0` of each of `application_ids`, by its id, for the lists of applications (#2366):
  one query for each fact, whatever the number of applications. Each fact counts only the
  environments where `scope` may read the application's deployments; the last deployment counts
  such an environment after it was removed too. An application where `scope` may read no
  deployment has `nil`: the reader learns nothing of it, not that it has none. In the same way,
  what runs in production is `nil` when `scope` may read no production environment of the
  application, and the previews when it may read none of its ephemeral environments (#2501).
  """
  @spec facts(Scope.t() | nil, [Ecto.UUID.t()]) :: %{Ecto.UUID.t() => facts() | nil}
  defdelegate facts(scope, application_ids), to: Reads

  @doc """
  The events of `environment` (D-206, D-216), of the applications `scope` may see there
  (`deployed/2`), from one read of the operator's report: `taken`, how each takes the events it
  subscribes to, in the order the operator recorded them, and `parked`, what is parked for them;
  or `{:error, reason}` when the cluster could not be asked.
  """
  @spec events_in(Scope.t() | nil, Environment.t()) ::
          {:ok, %{taken: [Ehos.Environments.Cluster.delivery()], parked: Parked.shown()}}
          | {:error, term()}
  def events_in(scope, %Environment{} = environment) do
    visible = MapSet.new(deployed(scope, environment), & &1.application.name)

    with {:ok, status} <- Environments.status(environment.name) do
      {:ok,
       %{
         taken: Enum.filter(status.delivery, &MapSet.member?(visible, &1.application)),
         parked: Parked.shown(status, visible)
       }}
    end
  end

  @doc """
  What is parked in `environment` (D-216), from `status`, the operator's report, of the
  applications in `visible`, the names of those whose deployments a person may see there
  (`deployed/2`).
  """
  @spec parked(Ehos.Environments.Cluster.status(), MapSet.t(String.t())) :: Parked.shown()
  defdelegate parked(status, visible), to: Parked, as: :shown

  @doc """
  Whether `scope` may ask to deliver again or drop the parked messages of `application` in
  `environment` (D-216).
  """
  @spec requests_parked?(Scope.t() | nil, Application.t(), Environment.t()) :: boolean()
  defdelegate requests_parked?(scope, application, environment), to: Parked, as: :requests?

  @doc "The action the audit records for a request about parked messages with `attrs`."
  @spec parked_action(map()) :: String.t()
  defdelegate parked_action(attrs), to: Parked, as: :action

  @doc """
  Asks the operator to deliver again or drop a parked message, or every one of a durable
  consumer, in `environment` (D-216), as `Ehos.Deployments.Parked.request/3` decides.
  """
  @spec request_parked(Scope.t() | nil, Environment.t(), map()) ::
          {:ok, Ehos.Environments.Cluster.request()} | {:error, Parked.refusal()}
  defdelegate request_parked(scope, environment, attrs), to: Parked, as: :request

  @doc """
  Writes the requests about parked messages that committed and that the cluster has not taken, as
  `Ehos.Deployments.Parked.write_pending/0` does: the poller's pass calls it.
  """
  @spec write_parked_requests() :: non_neg_integer()
  defdelegate write_parked_requests(), to: Parked, as: :write_pending

  @doc """
  Drops the requests about parked messages in the environment `environment_id` that the cluster
  has not taken, in the decision that removes it. Returns how many.
  """
  @spec drop_parked_requests(Ecto.UUID.t()) :: non_neg_integer()
  defdelegate drop_parked_requests(environment_id), to: Parked, as: :dropped

  @doc """
  Whether `report`, one of `served_domains/2`'s `reported`, says its certificate is ready at `now`,
  its expiry included: what moves a mapping on and what the addresses shown read alike (D-155).
  """
  @spec certified?(map(), DateTime.t()) :: boolean()
  defdelegate certified?(report, now), to: Serving

  @doc """
  The addresses of `deployment`'s public entries in `environment`, its manifest version preloaded:
  where a person opens a candidate (D-105).
  """
  @spec addresses_of(Deployment.t(), Application.t(), Environment.t()) :: [String.t()]
  defdelegate addresses_of(deployment, application, environment), to: Addresses

  @doc """
  Of the application × environment pairs given, by ids, those whose active deployment signs people
  in (D-69) and is a client of sign-in, its key reported, as `Ehos.SignIn.ClientsImpl`
  has it; each with the address of its pages (D-68), for a person to open (D-82): the mapped
  domain once the operator has withdrawn the canonical address (D-155). Two queries.
  """
  @spec pages([{Ecto.UUID.t(), Ecto.UUID.t()}]) :: %{{Ecto.UUID.t(), Ecto.UUID.t()} => String.t()}
  defdelegate pages(pairs), to: Addresses

  ## The application's overview

  @typedoc """
  How the version in force in an environment came there, from the audit record: by an activation
  by hand before D-154, which stays until the next deployment there, or with a deployment, which a
  promotion may have decided (D-105). `by` is who did it, and `at`
  when. Without a record of either, `how` is nil, and `by` and `at` are what the version in force
  says of who put it there and when.
  """
  @type put_in_force :: %{
          how: :activation | :deployment | nil,
          by: String.t() | nil,
          at: DateTime.t(),
          deployment: Deployment.t() | nil
        }

  @typedoc """
  How a version arrived: submitted on its own (`ehosctl apps register`), or with a deployment, the
  first that carried it, in `environment`. `by` is who submitted it or decided the deployment.
  """
  @type arrived :: %{
          how: :submitted | :deployment,
          by: String.t() | nil,
          environment: String.t() | nil
        }

  @typedoc """
  What the application's page shows of its versions and environments (`application_overview/2`).
  """
  @type application_overview :: %{
          versions: [
            %{
              id: Ecto.UUID.t(),
              version: ManifestVersion.t(),
              roles: [Applications.described_role()],
              egress: [String.t()],
              latest: boolean(),
              in_force_in: [Environment.t()],
              deployed_in: [Environment.t()],
              arrived: arrived(),
              changes: map() | nil
            }
          ],
          environments: [
            %{
              id: Ecto.UUID.t(),
              environment: Environment.t(),
              in_force: ManifestVersion.t() | nil,
              put_in_force: put_in_force() | nil,
              deployed: Deployment.t() | nil
            }
          ]
        }

  @doc """
  Whether `scope` may read `application`'s overview, as `application_overview/2` asks: to know
  whether a page offers it, without reading it.
  """
  @spec application_overview?(Scope.t() | nil, Application.t()) :: boolean()
  defdelegate application_overview?(scope, application), to: ApplicationOverview, as: :overview?

  @doc """
  What the application's page shows, for someone who holds `ehos.application.register` for it or
  in any of its environments: the environments where they hold it that may hold the application
  (an ephemeral environment of another application never does, D-98), and its versions, newest
  first.

  Each environment has the version in force there, or nil; how it came to be in force
  (`t:put_in_force/0`), or nil; and the deployment in force there, with the version it carries,
  or nil. The two versions differ where a version activated by hand before D-154 is still in force,
  or after a deployment that failed and left the one before it running: then the roles in force and
  the running code may disagree.

  Each version has its roles and their capabilities, and the hosts outside the installation it
  lets the workload reach, `host:port` (D-135); whether it is the latest; the environments
  listed where it is in force and where it is deployed; how it arrived
  (`t:arrived/0`); and what `Ehos.Applications.diff/2` finds from the version before it, or nil
  for the first (#1129).
  """
  @spec application_overview(Scope.t() | nil, Application.t()) ::
          {:ok, application_overview()} | {:error, :forbidden}
  defdelegate application_overview(scope, application), to: ApplicationOverview, as: :overview

  @doc """
  The application named `name` with what its page shows of it (`application_overview/2`), for
  EHOS's API (Stage 7, step 9, #340). An unknown name is `:no_application` only for someone who
  holds `ehos.application.register` at the whole platform, and so could see every application, as
  the application page tells it. Anyone else not allowed is refused, recorded as a refused
  `manifest.read`, which an allowed read is not.
  """
  @spec application_versions(Scope.t() | nil, String.t()) ::
          {:ok, Application.t(), application_overview()} | {:error, :forbidden | :no_application}
  defdelegate application_versions(scope, name), to: ApplicationOverview, as: :versions

  @doc """
  The address of `application`'s entry `web` in `environment`, both by name (D-55): its own host,
  `https://<application>.<environment>.<installation domain>`, the domain being EHOS's issuer's
  host, as the chart sets the operator's. Sign-in's callback and post-logout addresses, and the
  one address that names the application as `resource`, are on it (D-68).
  """
  @spec web_address(String.t(), String.t()) :: String.t()
  defdelegate web_address(application, environment), to: Addresses

  @doc """
  The address of `application`'s entry `entry` in `environment`, all by name, as `web_address/2`
  gives the entry `web`'s.
  """
  @spec entry_address(String.t(), String.t(), String.t()) :: String.t()
  defdelegate entry_address(application, environment, entry), to: Addresses

  ## The landscape

  @typedoc """
  An environment's landscape, as the console draws it: the joined document, the applications with
  a box, the deployment each is drawn from (D-134), and what the picture leaves out (D-123), each
  list ordered by application, with how many applications running there the reader may not see
  (D-137). `/api/v1` answers it without `drawn`, which the document itself says.
  """
  @type landscape :: %{
          landscape: map(),
          drawn: [String.t()],
          deployments: %{String.t() => Ecto.UUID.t()},
          no_active_deployment: [String.t()],
          no_documents: [String.t()],
          unread_versions: [%{application: String.t(), versions: [pos_integer()]}],
          hidden_applications: non_neg_integer(),
          events: [landscape_events()]
        }

  @typedoc """
  The events of one publisher the reader may see there, in a landscape (D-41): each of its names,
  `:in_force` with its fields (`"name: type"`) and `idempotent_on`, or `:declared` by its
  documents alone, with neither; its readers the reader may see, `:granted` or `:declared`; and
  how many applications the reader may not see are granted it.
  """
  @type landscape_events :: %{
          application: String.t(),
          publications: [
            %{
              name: String.t(),
              state: :in_force | :declared,
              fields: [String.t()] | nil,
              idempotent_on: [String.t()] | nil,
              readers: [%{application: String.t(), state: :granted | :declared}],
              hidden_readers: non_neg_integer()
            }
          ]
        }

  @doc """
  The landscape of `environment` for `scope`, joined now and kept nowhere (D-123).

  Its applications are those with a deployment there that `scope` may see there, by D-98's rule
  (`visible_applications/3`); `scope` may be `{:held, scopes}`, the scopes
  `landscape_environment/2` read, so they are not read again. Each is drawn from its latest
  `active` deployment there, so not from one being rolled out or one that failed; one with none is
  named beside the picture. Every domain whose document was read has a box, whether or not it
  publishes or subscribes to anything (#900), and an application whose `active` deployment carried
  no document read here has one too, drawn as one nothing describes (#1078). Such an application
  is also named in `no_documents`, or, where it sent only documents of a version EHOS did not
  read, in `unread_versions` with that version, as is one drawn from documents of another version.
  The applications with an `active` deployment there that `scope` may not see are counted, and not
  named (D-137): those D-98 lets the environment hold, so in an ephemeral environment only its own
  application. The documents are `Ehos.Landscape`'s (D-134). `events` says, for each publisher
  `scope` may see there, which of its events are in force and which only declared, and who reads
  each (D-41, D-137 as D-41 amends it): the readers `scope` may see by name, also one with no box,
  and a count of the granted readers it may not see. Nothing is recorded.
  """
  @spec landscape_of_environment(
          Scope.t() | nil | {:held, [Authority.scope()]},
          Environment.t()
        ) :: landscape()
  defdelegate landscape_of_environment(scope, environment),
    to: LandscapeDrawing,
    as: :of_environment

  @doc """
  How the landscape of `environment_id` draws the application `application_id`, from its latest
  `active` deployment there, as `landscape_of_environment/2` does (#1079): `:described` when it
  carried a domain's document read here; `{:unread, versions}` when it carried only documents of versions
  this EHOS does not read; `:none` when it carried none; `nil` when it has no `active` deployment
  there, so no box. For an application's page, which says why its box is one nothing describes.
  """
  @spec landscape_description(Ecto.UUID.t(), Ecto.UUID.t()) ::
          :described | :none | {:unread, [pos_integer()]} | nil
  defdelegate landscape_description(application_id, environment_id),
    to: LandscapeDrawing,
    as: :description

  @typedoc """
  An application × environment where a role of the application is bound to the person, as the
  terminal reads it (D-89): `t:Ehos.Credentials.bound_roles/0`, with the address it is renewed
  for and called at, `web_address/2`.
  """
  @type bound_application :: %{
          application: String.t(),
          environment: String.t(),
          audience: String.t(),
          address: String.t(),
          roles: [String.t()],
          capabilities: [Applications.described()]
        }

  @doc """
  The applications × environments where a role is bound to the signed-in person
  (`Ehos.Credentials.bound_roles/1`), each with its address (D-89): what `ehosctl` lists and
  renews a credential for. Three queries, whatever the number of entries.
  """
  @spec bound_applications(Scope.t() | nil) :: [bound_application()]
  defdelegate bound_applications(scope), to: Addresses

  @doc """
  Subscribes the caller to the moves of the deployments of an application, `{:application, id}`,
  or in an environment, `{:environment, id}`. Each arrives as `{Ehos.Deployments, :moved,
  deployment}` once the move has committed: one message for the moves one comparison makes of an
  application's deployments in an environment, with one of them.
  """
  @spec subscribe({:application | :environment, Ecto.UUID.t()}) :: :ok | {:error, term()}
  defdelegate subscribe(topic), to: Realisation

  @doc """
  Compares the deployments that may be in force with `objects`, every `EhosDeployment` by name as
  the cluster has them now, and moves them as D-65 says, each by a conditional update, so of two
  nodes comparing at once one moves a deployment and the other finds it moved:

    * an `activating` one whose object's status is about it (`status.deployment` its id) becomes
      `failed` when `Progressing` is `False` and the operator recorded the object's generation
      stalled, which it puts the last available spec back for, with the condition's reason and
      message. This is
      checked first: a spec put back after a stall is `Available`, with the previous digest,
      under the stalled deployment's id;
    * it becomes `active` when `Available` is `True` and `status.image` is its image's digest,
      and every earlier deployment of the application there that may be in force becomes
      `superseded`, in the same transaction;
    * a `pending` one decided more than `pending_after` milliseconds before `now` has lost its
      writer: its kept spec is written as the decision would have, under the object's lock, or it
      is `superseded` when a later deployment of the application there was decided;
    * the one in force whose object carries another deployment's spec was overwritten by a
      write that landed late: its kept spec is written again, and it does not move. An object
      whose generation the operator recorded stalled is left as the operator handles it.

  It also keeps the client key the operator reports (`clientKey`, D-68), or none once it reports
  none, in the row of every deployment in force of the application there, for a status about one
  of its deployments: the key is the workload's, and sign-in derives its clients from these rows
  (`Ehos.SignIn.ClientsImpl`). That is no move, and is not broadcast.

  A move goes into the deployment's row, with when it was made, and not into the audit record: it
  is an observation, not a decision (D-55). A deployment in a removed environment, or decided
  before its spec was kept, is left alone. Returns the deployments moved, broadcast (`subscribe/1`).
  """
  @spec reconcile(%{String.t() => map()}, keyword()) :: [Deployment.t()]
  defdelegate reconcile(objects, opts \\ []), to: Realisation

  # D-110: a person, or a deployment identity carrying the person it acts for, which Ehos.Authority
  # allows only its application's ephemeral environments.
  defp principal(scope), do: Scope.principal(scope)
end
