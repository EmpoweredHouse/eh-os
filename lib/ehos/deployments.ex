defmodule Ehos.Deployments do
  @moduledoc """
  Deploying an application's image, with its manifest, to an environment (D-52, D-53, D-54, D-55).

  `preview/3` is the check before a person confirms a deployment: what the manifest's authority
  adds or takes away in that environment, which of its needs binds to what, and why the
  deployment would be refused. It decides nothing, so it changes nothing, and a preview allowed is
  not recorded; one refused for want of `ehos.application.deploy` is (D-46).

  `deploy/4` is the decision: in one transaction it keeps the manifest as a version, puts it in
  force, binds each need and records the deployment `pending` with both digests; or it refuses and
  records why, and nothing reaches the cluster (FM-28). Once it has committed, the `EhosApplication`
  and `EhosDeployment` objects the operator realises are written, and the deployment is
  `activating`, or `failed` with the cluster's answer.
  """

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{Application, EhosYaml, Manifest, ManifestVersion}
  alias Ehos.Audit
  alias Ehos.Audit.Event
  alias Ehos.Authority
  alias Ehos.Builds
  alias Ehos.Builds.Build
  alias Ehos.Cluster.Room
  alias Ehos.Credentials
  alias Ehos.Deployments.{Cluster, Deployment, Source}
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Quotas}
  alias Ehos.Landscape
  alias Ehos.Mail.Agreements, as: MailAgreements
  alias Ehos.Mail.Relay, as: MailRelay
  alias Ehos.Repo
  alias Ehos.Resources
  alias Ehos.Secrets
  alias Ehos.SignIn.Agreements
  alias Ehos.Workloads

  import Ecto.Query, only: [from: 2]

  require Logger

  @deploy "ehos.application.deploy"

  # Literal in the queries, so that the partial indexes on these states serve every plan of them.
  @in_force Deployment.in_force()
  @register "ehos.application.register"

  # A host name, which a public entry's address is, has at most 253 characters, and a label of it,
  # which an entry's name is, 63 (RFC 1035).
  @max_host_length 253
  @max_label_length 63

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
  What deploying a manifest to an environment would do:

  - `application`, the name the manifest gives, and `known`, whether EHOS has it already; a
    deployment of an unknown one creates it;
  - `digest` and `authority_digest`, the manifest's two digests (D-52);
  - `in_force`, the digest of the version in force in the environment, or nil: the version
    itself, its document and who submitted it, are for holders of `ehos.application.register`,
    which a deployer need not be. `authority` is `"unchanged"` when the version in force has the
    manifest's authority digest, `"changed"` otherwise, and when none is in force;
  - `diff`, what the authority adds and takes away there, as `Ehos.Applications.diff/2` says it;
  - `described`, what a person reads of that diff, as `Ehos.Applications.described_diff/2` says it;
  - `register`, whether the deployment also needs `ehos.application.register` there, because it
    changes the authority in force, and whether the person holds it (D-52);
  - `needs`, each need with its binding (D-54);
  - `egress`, the hosts outside the installation the manifest names, each with its port (D-135):
    part of the authority, so `diff` says which it adds and removes; and `mail_relay`, whether the
    host is the installation's mail relay, by name or by an address it resolves to, which lets the
    application send as anyone in the company's domain where the relay admits the server by its
    address (D-141);
  - `sign_in`, nil when the manifest declares no `sign_in`; otherwise whether the deployment adds
    it (`adds`: no deployment in force there signs people in), and each other application it
    names, whether no deployment in force there names it (`new`, `Ehos.SignIn.Agreements.named/2`)
    and whether its side has agreed (`agreed`, D-70). One not agreed is deployed all the same, and its pages get
    no credential for it until its side agrees;
  - `people`, what the deployment changes of reading the people against the deployments in force
    there: `%{adds: true}` when it asks and none of them does, `%{adds: false}` when it asks as
    they do, `%{removes: true}` when it does not ask and one of them does, and nil when neither.
    The authority digest does not show it, so it is said here; the reading itself waits for a
    people manager (D-81);
  - `mail`, the mail the manifest asks to send, nil when it asks none: its level and the domains
    where it receives the answers, sorted (D-140); and `mail_in_force`, what the deployments in
    force there ask, the widest of them, nil when none does or the application is new, so the
    review says what the deployment widens, narrows, adds or stops. Like `people`, the authority digest does not show it;
    the sending waits for someone who holds `ehos.mail.manage` to agree;
  - `compute`, the CPU and memory the manifest asks for, the keys it names, nil when it names
    none and its containers take the environment's defaults (D-143);
  - `room`, whether the environment has room for it, with one more pod for a rollout, and whose
    quota it is counted against, as a refusal names it (D-143); why not is in `refusals`;
  - `refusals`, why the deployment would be refused, empty when it would not.
  """
  @type preview :: %{
          application: String.t(),
          known: boolean(),
          environment: Environment.t(),
          digest: String.t(),
          authority_digest: String.t(),
          in_force: String.t() | nil,
          authority: String.t(),
          diff: map(),
          described: Applications.described_diff(),
          register: %{needed: boolean(), held: boolean()},
          needs: [need()],
          egress: [%{host: String.t(), port: 1..65_535, mail_relay: boolean()}],
          sign_in:
            %{
              adds: boolean(),
              applications: [%{name: String.t(), new: boolean(), agreed: boolean()}]
            }
            | nil,
          people: %{adds: boolean()} | %{removes: true} | nil,
          mail: %{level: :internal | :external, reply_domains: [String.t()]} | nil,
          mail_in_force: %{level: :internal | :external, reply_domains: [String.t()]} | nil,
          compute: %{cpu: String.t() | nil, memory: String.t() | nil} | nil,
          room: %{fits: boolean(), whose: String.t()},
          refusals: [String.t()]
        }

  @doc """
  What deploying `document`, an application manifest, to `environment` would do, for someone who
  holds `ehos.application.deploy` there: for the application in that environment, or at the whole
  platform for an application EHOS does not know yet.

  Someone who holds it nowhere that could reach the environment is refused before the document is
  read, as a submission is (D-50). A document EHOS refuses gives its reasons, as a submission
  would. Only an `ehos.manifest/v2` or later can be deployed: a v1 says nothing about the workload.
  """
  @spec preview(Scope.t() | nil, Environment.t(), binary()) ::
          {:ok, preview()}
          | {:error, :forbidden | :promotion_required}
          | {:error, [String.t()]}
  def preview(scope, %Environment{} = environment, document) when is_binary(document) do
    about = %{"environment" => environment.name}

    with :ok <- deploys_there(scope, environment, "deployment.preview"),
         :ok <- not_production(scope, environment, about, "deployment.preview"),
         {:ok, parsed} <- deployable(Manifest.parse(document)) do
      application = Applications.get_application_by_name(parsed.manifest.application)
      at = authority_scope(application, environment)

      if Authority.allowed?(principal(scope), @deploy, at) do
        {:ok, build(scope, environment, application, parsed, at)}
      else
        refuse(scope, environment, parsed, at)
      end
    end
  end

  @doc """
  Whether `scope` holds `ehos.application.deploy` anywhere that could reach `environment`: at the
  whole platform, for an application, or for an application in that environment (D-50). Refused, it
  is recorded as `action`, `deployment.deploy` or `deployment.preview`. `deploy/5` and `preview/3`
  ask it first; `EhosWeb.DeploymentController` asks it before a deployment's parts are read
  (#786), so someone who may deploy nowhere there does not make EHOS read them.
  """
  @spec deploys_there(Scope.t() | nil, Environment.t(), String.t()) :: :ok | {:error, :forbidden}
  def deploys_there(scope, environment, action)
      when action in ["deployment.deploy", "deployment.preview"] do
    held = Authority.scopes(principal(scope), @deploy)

    if Enum.any?(held, &reaches?(&1, environment)) do
      :ok
    else
      _ =
        Audit.refused(scope, action, :forbidden,
          capability: @deploy,
          details: %{"environment" => environment.name}
        )

      {:error, :forbidden}
    end
  end

  # A binding at the whole platform, to an application, or to an application in this environment.
  defp reaches?(:platform, _environment), do: true
  defp reaches?({:application, _application_id}, _environment), do: true
  defp reaches?({:application, _application_id, id}, %Environment{id: id}), do: true
  defp reaches?(_scope, _environment), do: false

  defp deployable({:ok, %{manifest: %Manifest{}}}) do
    {:error,
     [
       "a deployment needs an ehos.manifest/v2 or later: an ehos.manifest/v1 says nothing about the " <>
         "workload, what it needs, serves or is probed on"
     ]}
  end

  defp deployable(parsed), do: parsed

  defp authority_scope(nil, _environment), do: :platform

  defp authority_scope(%Application{id: id}, %Environment{id: environment_id}),
    do: {:application, id, environment_id}

  defp refuse(scope, environment, parsed, at) do
    details = %{
      "application" => parsed.manifest.application,
      "environment" => environment.name,
      "digest" => parsed.digest
    }

    _ =
      Audit.refused(scope, "deployment.preview", :forbidden,
        capability: @deploy,
        scope: at,
        details: details
      )

    {:error, :forbidden}
  end

  defp build(scope, environment, application, parsed, at) do
    in_force = application && Applications.version_in_force(application, environment)
    authority = Applications.authority_change(in_force, parsed.authority_digest)
    from = in_force && ManifestVersion.authority(in_force)
    diff = Applications.diff(from, parsed.authority)
    register_needed = authority == "changed"
    register_held = Authority.allowed?(principal(scope), @register, at)
    runtime = parsed.manifest.runtime
    needs = needs(environment, parsed.manifest.application, runtime)
    {room, whose} = room(environment, application, runtime)

    %{
      application: parsed.manifest.application,
      known: application != nil,
      environment: environment,
      digest: parsed.digest,
      authority_digest: parsed.authority_digest,
      in_force: in_force && in_force.digest,
      authority: authority,
      diff: diff,
      described: Applications.described_diff(from, parsed.authority),
      register: %{needed: register_needed, held: register_held},
      needs: Enum.map(needs, &Map.delete(&1, :resolved)),
      egress:
        runtime.egress |> sorted_egress() |> Enum.map(&Map.from_struct/1) |> MailRelay.mark(),
      sign_in: sign_in(environment, application, runtime),
      people: people(environment, application, runtime),
      mail_in_force: application && MailAgreements.asked(application, environment),
      mail:
        runtime.mail &&
          %{Map.from_struct(runtime.mail) | reply_domains: Enum.sort(runtime.mail.reply_domains)},
      compute: runtime.compute && Map.from_struct(runtime.compute),
      room: %{fits: room == [], whose: whose},
      refusals:
        refusals(environment, application, parsed, needs, room) ++
          if(register_needed and not register_held,
            do: [
              "it puts another authority in force in #{environment.name}, which also needs " <>
                "#{@register} there"
            ],
            else: []
          )
    }
  end

  # Why the deployment would be refused, but for the authority it needs: its needs, its names, what
  # the environment keeps of the application, and its secrets.
  defp refusals(environment, application, parsed, needs, room) do
    name = parsed.manifest.application
    runtime = parsed.manifest.runtime

    # What the decision would refuse the names or the data for, said as its record says it.
    about = %{"application" => name, "environment" => environment.name}

    # D-98: an ephemeral environment of another application refuses it, as the deployment would.
    owned =
      if its_own(environment, application) == :ok, do: [], else: [{:not_its_environment, %{}}]

    naming =
      for {reason, details} <-
            owned ++ naming(environment, name, runtime) ++ kept(environment, application, runtime),
          do: sentence(reason, details, about)

    for(%{need: need, binding: {:refused, reason}} <- needs, do: "needs.#{need}: #{reason}") ++
      naming ++
      unresolved_secrets(application, environment, runtime) ++ room
  end

  # D-143: whether the environment has room for the deployment: its container within the limits,
  # and the steady state, one pod of each application in force there with this one in place of
  # what it replaces, with room for one more pod, the largest of those, of its own deployments in
  # force and of the grants Job, within every key the quota bounds (`Ehos.Cluster.Room`). Read from the specs of
  # the deployments in force, which carry what each asked for: a sentence for each reason, and whose
  # quota it is.
  defp room(environment, application, %EhosYaml{compute: compute}) do
    held = Quotas.of(environment)

    room_in(
      held,
      environment,
      application && application.id,
      compute_map(compute),
      in_force_pods(in_force_compute(environment), held.limits)
    )
  end

  # Of `pods`, the deployments in force there as `in_force_pods/2` counts them, a deployment of
  # application `own` asking for `compute` against `held`, the environment's quota and limits.
  defp room_in(held, environment, own, compute, pods) do
    %{quota: quota, limits: limits, whose: whose} = held
    given = compute |> Room.compute_resources() |> Room.given(limits)

    steady = [Room.footprint(given) | for({id, pod} <- pods.largest, id != own, do: pod)]
    extra = [pods.grants_job | Map.get(pods.each, own, [])]

    reasons =
      for(
        reason <- Room.refusals(given, limits),
        do: "needs.compute in #{environment.name}: #{reason}"
      ) ++
        for %{key: key, needed: needed, quota: bound} <- Room.shortfalls(quota, steady, extra) do
          "#{key}: the applications in #{environment.name} with this one, and room for one " <>
            "rollout, need #{needed}; #{whose}, holds #{bound}"
        end

    {reasons, whose}
  end

  # What each deployment in force, and the grants Job, takes under `limits`, counted once (#1021):
  # each application's pods, of which a deployment of it replaces whichever runs, and the largest of
  # them, key by key, since any may be the one running, which is what the application counts at
  # beside another's.
  defp in_force_pods(rows, limits) do
    each =
      Enum.group_by(
        rows,
        &elem(&1, 0),
        fn {_id, asked} ->
          asked |> Room.compute_resources() |> Room.given(limits) |> Room.footprint()
        end
      )

    %{
      each: each,
      largest: Map.new(each, fn {id, pods} -> {id, Room.largest(pods)} end),
      grants_job: Room.footprint(Room.given(Room.grants_job(), limits))
    }
  end

  defp compute_map(nil), do: nil
  defp compute_map(%EhosYaml.Compute{} = compute), do: EhosYaml.Compute.to_map(compute)

  # What the deployments in force in `environment` ask for, as their specs carry it, each with its
  # application's id, the latest of each application first. Only `compute` is read.
  defp in_force_compute(environment) do
    Repo.all(
      from d in Deployment,
        where: d.environment_id == ^environment.id and d.state in @in_force,
        order_by: [asc: d.application_id, desc: d.inserted_at, desc: d.id],
        select: {d.application_id, fragment("?->'compute'", d.spec)}
    )
  end

  @doc """
  The names of the applications deployed in `environment` whose next rollout would not fit its
  quota as it is now (D-143, "Narrowing"): a deployment of what their latest deployment in force
  asks for, counted as a deployment's room is. What a quota lowered below what is deployed names.
  Reads the deployments in force and the quota, and counts each one's pod, once.
  """
  @spec no_longer_fit(Environment.t()) :: [String.t()]
  def no_longer_fit(%Environment{} = environment) do
    rows = in_force_compute(environment)
    held = Quotas.of(environment)
    pods = in_force_pods(rows, held.limits)

    unfit =
      for {id, compute} <- Enum.uniq_by(rows, &elem(&1, 0)),
          not match?({[], _whose}, room_in(held, environment, id, compute, pods)),
          do: id

    if unfit == [],
      do: [],
      else:
        Repo.all(from a in Application, where: a.id in ^unfit, order_by: a.name, select: a.name)
  end

  @doc """
  Takes the lock every deployment, promotion and change of a quota in `environment` takes until
  the transaction ends (D-143, "One at a time"): decided one after the other, never two against
  the same old total.
  """
  @spec lock_environment(Environment.t()) :: :ok
  def lock_environment(%Environment{id: id}) do
    _locked = locked(id)
    :ok
  end

  # The same, under the environment's lock, as the decision refuses it: its reasons recorded.
  defp roomy(environment, application, runtime) do
    case room(environment, application, runtime) do
      {[], _whose} -> :ok
      {reasons, _whose} -> {:error, :no_room, details: %{"room" => reasons}}
    end
  end

  @doc """
  Why deploying `parsed`, an application's manifest, to `environment` would be refused today, for
  anything but the authority the deployment needs: what a promotion's request checks of production
  before anyone approves it (D-105). Decides nothing and records nothing.
  """
  @spec refusals(Environment.t(), Application.t(), Manifest.parsed()) :: [String.t()]
  def refusals(%Environment{} = environment, %Application{} = application, parsed) do
    needs = needs(environment, parsed.manifest.application, parsed.manifest.runtime)

    {room, _whose} = room(environment, application, parsed.manifest.runtime)
    refusals(environment, application, parsed, needs, room)
  end

  defp unresolved_secrets(application, environment, runtime) do
    case Secrets.resolve(application, environment, runtime.secrets) do
      {:ok, _secrets} -> []
      {:error, names} -> ["needs.secrets: #{unresolved(names, environment)}"]
    end
  end

  # D-99: a pinned version not kept counts as no value: the deployment could not be given it.
  defp unresolved(names, %Environment{name: name} = environment) do
    where =
      if environment.type == :ephemeral and environment.template_id,
        do: "in #{name} or as its template's default",
        else: "in #{name}"

    "#{Enum.join(names, ", ")} #{if length(names) == 1, do: "has", else: "have"} no value #{where}, " <>
      "or not the version pinned"
  end

  # D-70: what the deployment adds to sign-in, against the deployment in force there, which the
  # authority digest does not show: sign_in is not part of a manifest's authority.
  defp sign_in(_environment, _application, %EhosYaml{sign_in: nil}), do: nil

  defp sign_in(environment, application, %EhosYaml{sign_in: %EhosYaml.SignIn{applications: names}}) do
    before = application && Agreements.named(application, environment)
    agreed = if application, do: Agreements.agreed(application.id, environment.id), else: []

    %{
      adds: before == nil,
      applications:
        for name <- Enum.sort(names) do
          %{name: name, new: before == nil or name not in before, agreed: name in agreed}
        end
    }
  end

  # D-81: what the deployment asks of the people, against the deployment in force there, which the
  # authority digest does not show: needs.people is not part of a manifest's authority.
  defp people(environment, application, %EhosYaml{people: people}) do
    # An application EHOS does not know yet has no deployment there, so nothing reads.
    case {people, application != nil and reads_people?(environment, application)} do
      {:read, reads?} -> %{adds: not reads?}
      {nil, true} -> %{removes: true}
      {nil, _none} -> nil
    end
  end

  defp reads_people?(environment, application) do
    Repo.exists?(
      from d in Deployment,
        where:
          d.application_id == ^application.id and d.environment_id == ^environment.id and
            d.state in @in_force and fragment("?->>'people' = 'read'", d.spec)
    )
  end

  defp needs(environment, application, %EhosYaml{database: database}) do
    for {need, asks} <- [{"database", database}], asks != nil do
      resolved = Resources.resolve(environment, application, asks.engine, asks.version)
      %{need: need, asks: asks, resolved: resolved, binding: bind(environment, asks, resolved)}
    end
  end

  # D-54: a need is bound to a resource of its kind in the register, the one the application is
  # bound to in the environment or else the environment's default, and a deployment whose need
  # cannot be bound is refused before anything is written to the cluster (FM-28).
  defp bind(%Environment{name: name} = environment, %EhosYaml.Database{} = asks, resolved) do
    case resolved do
      {:ok, resource, schema} ->
        {:bound, "#{resource.name}, PostgreSQL #{resource.version}, schema #{schema}"}

      {:error, :unbound} ->
        {:refused, "#{name} has no resource bound for a #{asks.engine} database"}

      {:error, {:version, resource}} ->
        {:refused,
         "#{resource.name}, bound in #{name}, runs PostgreSQL #{resource.version}, and the " <>
           "manifest asks for #{asks.version}"}

      {:error, {:across_the_line, resource}} ->
        {:refused,
         "#{resource.name}, bound in #{name}, does not serve " <>
           "#{String.replace(to_string(Resources.serves(environment)), "_", "-")} environments"}

      {:error, {:schema_taken, schema}} ->
        {:refused, "the schema #{schema} is another binding's"}

      {:error, {:schema_reserved, schema}} ->
        {:refused, "the schema #{schema} is a name PostgreSQL reserves"}

      {:error, {:schema_too_long, schema}} ->
        {:refused,
         "the schema #{schema} is longer than #{Resources.max_schema_length()} characters"}

      # D-63: its first binding anywhere, checked against every environment.
      {:error, {:schema_too_long_elsewhere, environments}} ->
        {:refused,
         "its schema would be longer than #{Resources.max_schema_length()} characters in " <>
           Resources.listed(environments)}
    end
  end

  @typedoc "Why a deployment was refused; each is recorded, with what it was about."
  @type refusal ::
          :forbidden
          | :not_found
          | :invalid_image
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

  @summaries %{
    unbound: "the environment cannot bind what the manifest needs; its preview says why",
    database_kept: "the application used a database in the environment, which stays bound",
    name_taken: "an entry is named as another application's entry in the environment",
    name_too_long: "an entry's name, <application>-<entry>, would be longer than 63 characters",
    host_too_long: "a public entry's address would be longer than 253 characters",
    object_taken: "the deployment's object, <application>-<environment>, is another's",
    schema_taken: "the schema the application would get is another binding's",
    binding_moved: "the application's binding moved while the deployment was decided",
    changed: "the version in force changed after the preview",
    forbidden: "the deployment needs a capability the deployer does not hold there",
    not_found: "the environment was removed",
    invalid_image: "the image is not named by digest",
    promotion_required:
      "production is reached only by promoting a candidate tried in an ephemeral environment",
    not_its_environment:
      "the environment is an ephemeral one that belongs to another application",
    secret_unresolved:
      "a secret the manifest declares has no value in the environment; its preview says which",
    secrets_unavailable: "the secret store did not answer, and the manifest declares secrets",
    no_room:
      "the environment's quota has no room for what the deployment asks for; its preview says why",
    build_not_found: "the application has no such build, or it was removed",
    repository_required:
      "builds of more than one repository match, so the request must name the repository"
  }

  @doc """
  What a refusal of `deploy/5` says without its details, for the API and the console; the
  preview and the audit record say it with them.
  """
  @spec summary(refusal()) :: String.t()
  def summary(reason) when is_map_key(@summaries, reason), do: @summaries[reason]
  def summary(reasons) when is_list(reasons), do: "the manifest is refused"
  def summary(%Ecto.Changeset{}), do: "the deployment could not be recorded"
  def summary(reason), do: "the deployment was refused (#{inspect(reason)})"

  @doc """
  What a person states of where a deployment came from, its `commit` and `ref`, each optional, in
  the form `Ehos.Deployments.Source.stated/2` checks (D-129), for `deploy/5`'s `stated:`.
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
  stays in force, as an activation's does.

  With `in_force:`, the digest of the version in force there that a preview showed, or nil for
  none, the decision is refused as `:changed`, and recorded, when another is in force by then: what
  is deployed is what the person confirmed, as an activation's `replacing:` makes it.

  With `credential_jti:`, the credential a pipeline called with, whose exchange names the run the
  deployment came from; with `stated:`, what a person states of it (`stated_source/2`). The
  deployment keeps either as its `source` (D-129), and nothing is decided on it.

  With `documents:`, the bytes of each graph document of the application's domains (D-123), read
  as `Ehos.Landscape.read/2` reads them once the manifest names the application, before the
  decision: one refused refuses the deployment with its reasons, recorded as a refused manifest
  is, and the deployment keeps those it read and names the versions it skipped.

  With `build:`, the build `image` and `document` are of (`deploy_build/5`), the deployment keeps
  it, its graph documents and its name (D-146), and takes it first in its decision, so an expiry
  either removed it before, and the deployment is refused as `:build_not_found`, or keeps it.
  `documents:` and `stated:` are the build's then, and neither is taken beside it.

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

    with :ok <- deploys_there(scope, environment, "deployment.deploy"),
         :ok <- not_production(scope, environment, about, "deployment.deploy"),
         :ok <- pinned(scope, image, about),
         {:ok, parsed} <- deploying(scope, document, about),
         # D-135: what is recorded from here on names the hosts, refused or allowed.
         about = Map.merge(about, egress_details(parsed)),
         {:ok, graph} <- graph(scope, parsed, build, Keyword.get(opts, :documents, []), about),
         :ok <- secrets_available(scope, parsed, about) do
      details =
        about
        |> Map.merge(%{
          "application" => parsed.manifest.application,
          "digest" => parsed.digest,
          "image" => image
        })
        |> Map.merge(if(build, do: %{"build_id" => build.id}, else: %{}))

      decided =
        Audit.decide(scope, "deployment.deploy", [capability: @deploy, details: details], fn ->
          decided(scope, environment, image, parsed, Keyword.put(opts, :graph, graph))
        end)

      with {:ok, deployment} <- decided, do: realised(deployment)
    end
  end

  @doc """
  Deploys the build of the application `name` that `selector` names (`Ehos.Builds.deployable/2`)
  to `environment`, as `deploy/5` deploys the same image, manifest and graph documents, keeping
  the build (D-146).

  Refused, and recorded as `deployment.deploy`, before a build is looked up when `scope` holds
  `ehos.application.deploy` nowhere that reaches the environment, when the environment is a
  production one, or when it does not hold it for the application there (at the whole platform for
  one EHOS does not know); then as `:build_not_found` for an application or a build there is not, and `:repository_required` for a
  commit or a ref of builds of more than one repository. `opts` are `deploy/5`'s `in_force:` and
  `credential_jti:`.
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

    with :ok <- deploys_there(scope, environment, "deployment.deploy"),
         :ok <- not_production(scope, environment, about, "deployment.deploy"),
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
            scope: authority_scope(application, environment),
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
    at = authority_scope(application, environment)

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
    case Keyword.split(opts, [:in_force, :credential_jti, :stated, :documents, :build]) do
      {taken, []} -> built_options!(taken)
      {_taken, rest} -> raise ArgumentError, "deploy/5 takes no #{inspect(Keyword.keys(rest))}"
    end
  end

  # D-146: a deployment that keeps a build is made from that build's files, and no other.
  defp its_own_files!(nil, _image, _document), do: :ok
  defp its_own_files!(%Build{image: image, manifest: document}, image, document), do: :ok

  defp its_own_files!(_build, _image, _document),
    do: raise(ArgumentError, "deploy/5 takes a build with its own image and manifest")

  # D-146: a build brings its own documents and name.
  defp built_options!(opts) do
    case {opts[:build], opts[:documents] || [], opts[:stated] || %{}} do
      {nil, _documents, _stated} ->
        opts

      {%Build{}, [], stated} when map_size(stated) == 0 ->
        opts

      {_build, _documents, _stated} ->
        raise ArgumentError, "deploy/5 takes a build, with its own documents and name"
    end
  end

  # D-105: production is reached only by promoting a candidate, the first time included. The
  # decision `decide_promoted/7` makes from an approved promotion is the only one made there.
  defp not_production(scope, %Environment{type: :production}, about, action) do
    _ =
      Audit.refused(scope, action, :promotion_required,
        capability: @deploy,
        details: about
      )

    {:error, :promotion_required}
  end

  defp not_production(_scope, _environment, _about, _action), do: :ok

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
    case deployable(Manifest.parse(document)) do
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

  defp decided(scope, environment, image, parsed, opts) do
    name = parsed.manifest.application
    runtime = parsed.manifest.runtime

    # D-146: the build first, before any lock an expiry might wait for, so it either removed the
    # build before or waits for this decision and then finds the build named.
    # D-47: before the deployment's own locks and any role binding is read, so a binding being
    # removed is waited for and then seen (#553). An approval took it already.
    with :ok <- taken(Keyword.get(opts, :build)),
         :ok <- Authority.lock_bindings(:shared),
         {:ok, environment} <- held(environment, Cluster.name(name, environment.name)),
         known = Applications.lock_application({:name, name}),
         at = authority_scope(known, environment),
         :ok <- allowed(scope, @deploy, at),
         :ok <- its_own(environment, known),
         :ok <- as_previewed(known, environment, opts),
         :ok <-
           authority_allowed(Keyword.get(opts, :approver, scope), known, environment, parsed, at),
         {:ok, bound} <- bound(environment, name, runtime),
         :ok <- first_refusal(naming(environment, name, runtime)),
         :ok <- first_refusal(kept(environment, known, runtime)),
         # D-143: before OpenBao is asked, so a deployment that cannot fit is refused at once.
         :ok <- roomy(environment, known, runtime),
         {:ok, secrets} <- resolved_secrets(known, environment, runtime),
         # D-132: a promotion's check of the readers there, under the environment's lock, so it
         # sees every deployment decided there before it.
         {:ok, checked} <- checked(Keyword.get(opts, :check), environment) do
      version = Applications.record_version(scope, parsed)
      application = version.application

      with :ok <- created_as_previewed(known, application, environment, opts),
           {:ok, activation} <- Applications.put_version_in_force(scope, version, environment),
           {:ok, data} <- claimed(environment, application, bound) do
        objects = %{
          application: name,
          environment: environment.name,
          image: image,
          runtime: runtime,
          data: data,
          seed: seeded(environment),
          secrets: secrets
        }

        deployment =
          recorded(
            scope,
            {application, environment, version},
            entry_names(name, runtime),
            objects,
            opts
          )

        {:ok, deployment,
         scope: {:application, application.id, environment.id},
         details:
           Map.merge(checked, %{
             "deployment_id" => deployment.id,
             "activation" => activation,
             "data" => data && %{"resource" => data.resource, "schema" => data.schema}
           })}
      end
    end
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
    do: %{"egress" => for(host <- sorted_egress(egress), do: "#{host.host}:#{host.port}")}

  # D-135: the hosts are a set, shown in one order wherever they are, as the spec writes them.
  defp sorted_egress(egress), do: Enum.sort_by(egress, &{&1.host, &1.port})

  @doc """
  The hosts outside the installation the deployment in force of an application in an environment
  reaches, each `host:port`, in the order a deployment's record gives them; nil when none is in
  force there (D-135). Only a deployment changes them (#902): an activation that would is
  refused.
  """
  @spec hosts_in_force(Ecto.UUID.t(), Ecto.UUID.t()) :: [String.t()] | nil
  def hosts_in_force(application_id, environment_id) do
    case latest_in_force(application_id, environment_id) do
      nil -> nil
      deployment -> spec_hosts(deployment.spec)
    end
  end

  @doc """
  The deployment in force of an application in each environment where one is, by the
  environment's id.
  """
  @spec in_force_by_environment(Ecto.UUID.t()) :: %{Ecto.UUID.t() => Deployment.t()}
  def in_force_by_environment(application_id) do
    Repo.all(from d in in_force_query(application_id), distinct: d.environment_id)
    |> Map.new(&{&1.environment_id, &1})
  end

  @doc """
  The first deployment of each of an application's versions that a deployment carried, by the
  version's id. Only its `id`, `manifest_version_id`, `environment_id`, `deployed_by_id` and
  `inserted_at` are read; every other field is nil.
  """
  @spec first_by_version(Ecto.UUID.t()) :: %{Ecto.UUID.t() => Deployment.t()}
  def first_by_version(application_id) do
    Repo.all(
      from d in Deployment,
        where: d.application_id == ^application_id,
        distinct: d.manifest_version_id,
        order_by: [asc: d.inserted_at, asc: d.id],
        select:
          struct(d, [:id, :manifest_version_id, :environment_id, :deployed_by_id, :inserted_at])
    )
    |> Map.new(&{&1.manifest_version_id, &1})
  end

  @doc "Gets deployments by id, each with its promotion (D-105)."
  @spec get_deployments([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => Deployment.t()}
  def get_deployments(ids) do
    Repo.all(from d in Deployment, where: d.id in ^ids, preload: :promotion)
    |> Map.new(&{&1.id, &1})
  end

  defp spec_hosts(spec) do
    for host <- Enum.sort_by(spec["egress"] || [], &{&1["host"], &1["port"]}),
        do: "#{host["host"]}:#{host["port"]}"
  end

  @doc """
  Decides a production deployment from an approved promotion (D-105), inside the approval's
  transaction: the decision `deploy/5` makes, under the same locks, of `image` with `parsed`, the
  candidate's manifest, for `requester`, who must still hold `ehos.application.deploy` there and is
  its deployer. `approver` is the one who must also hold `ehos.application.register` there when
  the manifest's authority is not the one in force (D-52). `in_force` is the digest of the version
  in force when the promotion was requested, or nil: another in force by now refuses it as
  `:changed`. `candidate` is the deployment promoted: the one decided keeps no graph document of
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
          String.t() | nil,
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
        in_force,
        %Deployment{} = candidate,
        check \\ nil
      ),
      do:
        decided(requester, environment, image, parsed,
          in_force: in_force,
          approver: approver,
          carried_from: candidate,
          check: check
        )

  @doc """
  Writes the objects of a deployment `decide_promoted/7` decided, once its transaction has
  committed, as `deploy/5` does after its own decision.
  """
  @spec realise_promoted(Deployment.t()) ::
          {:ok, Deployment.t()} | {:error, {:cluster_refused | :superseded, Deployment.t()}}
  def realise_promoted(%Deployment{} = deployment), do: realised(deployment)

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
  def rotate(%Scope{} = scope, application_id, environment_ids)
      when is_binary(application_id) and is_list(environment_ids),
      do: scope |> rotated_all(lagging(application_id, environment_ids)) |> realised_later()

  @doc """
  `rotate/2` for every application, as the governance plane's own decision (`Scope.governance/0`):
  the poller's pass finishes what a setting's rotation did not (D-65, D-99).
  """
  @spec rotate_lagging() :: [Deployment.t()]
  def rotate_lagging, do: Scope.governance() |> rotated_all(lagging(nil, nil)) |> realised_later()

  defp rotated_all(scope, pairs) do
    for {application_id, environment_id} <- pairs,
        {:ok, %Deployment{} = deployment} <- [rotated(scope, application_id, environment_id)],
        do: deployment
  end

  # Written after the decisions, off the caller's process, so a setting does not wait for the
  # cluster; a deployment whose task died is written by the poller once it is pending_after old.
  defp realised_later([]), do: []

  defp realised_later(deployments) do
    case Task.Supervisor.start_child(Ehos.Deployments.Rotations, fn ->
           Enum.each(deployments, &realised/1)
         end) do
      {:ok, _task} -> :ok
      # At its bound: the poller writes them once they are pending_after old.
      {:error, :max_children} -> :ok
    end

    deployments
  end

  # Each application and environment with a deployment in force given a secret unpinned at an older
  # version than the secret's, or a template's default where the environment now has its own.
  defp lagging(application_id, environment_ids) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT DISTINCT d.application_id, d.environment_id
        FROM deployments d
        CROSS JOIN LATERAL jsonb_array_elements(COALESCE(d.spec->'secrets', '[]'::jsonb)) r
        WHERE d.state = ANY($1) AND ($2::uuid IS NULL OR d.application_id = $2)
          AND ($3::uuid[] IS NULL OR d.environment_id = ANY($3))
          AND r->>'pinned' = 'false'
          AND (
            EXISTS (SELECT 1 FROM secrets s
                    WHERE s.path = r->>'path' AND s.current_version > (r->>'version')::int)
            OR (r->>'path' LIKE 'templates/%' AND EXISTS (
                SELECT 1 FROM secrets s
                WHERE s.application_id = d.application_id
                  AND s.environment_id = d.environment_id AND s.name = r->>'name'))
          )
        """,
        [
          Enum.map(@in_force, &Atom.to_string/1),
          application_id && Ecto.UUID.dump!(application_id),
          environment_ids && Enum.map(environment_ids, &Ecto.UUID.dump!/1)
        ]
      )

    for [application_id, environment_id] <- rows,
        do: {Ecto.UUID.load!(application_id), Ecto.UUID.load!(environment_id)}
  end

  # Asked first without a lock, so a pair with nothing to move takes none; then decided under a
  # deployment's locks, asked again.
  defp rotated(scope, application_id, environment_id) do
    with %Deployment{} = latest <- latest_in_force(application_id, environment_id),
         %Environment{} = environment <- Repo.get(Environment, environment_id),
         {:ok, _spec} <- rotated_spec(latest, environment, lock: false) do
      Repo.transact(fn -> rotated_locked(scope, latest, environment) end)
    else
      _nothing -> {:ok, nil}
    end
  end

  defp rotated_locked(scope, latest, environment) do
    with {:ok, environment} <- held(environment, latest.object),
         %Deployment{} = latest <- latest_in_force(latest.application_id, environment.id),
         {:ok, spec} <- rotated_spec(latest, environment, lock: true) do
      rotation_decided(scope, latest, spec)
    else
      _nothing -> {:ok, nil}
    end
  end

  # The spec of `latest` with its unpinned secrets resolved again, its pinned ones as they are, when
  # that moves anything and its pair's latest deployment, in force or not, was not given it already.
  defp rotated_spec(latest, environment, opts) do
    application = %Application{id: latest.application_id}
    {pinned, unpinned} = Enum.split_with(latest.spec["secrets"] || [], & &1["pinned"])
    declared = for secret <- unpinned, do: %EhosYaml.Secret{name: secret["name"]}

    with {:ok, resolved} <- Secrets.resolve(application, environment, declared, opts),
         spec = Cluster.put_secrets(latest.spec, Enum.map(pinned, &kept_secret/1) ++ resolved),
         true <- spec != latest.spec,
         false <- tried?(latest, spec) do
      {:ok, spec}
    else
      _nothing -> :unchanged
    end
  end

  defp kept_secret(secret),
    do: %{
      name: secret["name"],
      path: secret["path"],
      version: secret["version"],
      version_id: secret["versionId"],
      pinned: true
    }

  # A rotation already decided with this spec that failed, or one superseded meanwhile, is not
  # decided again: only a later setting, or a deployment, moves the pair on.
  defp tried?(latest, spec) do
    newest =
      Repo.one(
        from d in Deployment,
          where:
            d.application_id == ^latest.application_id and
              d.environment_id == ^latest.environment_id,
          order_by: [desc: d.inserted_at, desc: d.id],
          limit: 1
      )

    newest.id != latest.id and
      Map.delete(newest.spec || %{}, "deployment") == Map.delete(spec, "deployment")
  end

  defp rotation_decided(scope, latest, spec) do
    # D-135 (#902): the hosts it puts in force again, as a deployment's record names them.
    hosts = spec_hosts(spec)

    entry = [
      capability: "ehos.secret.manage",
      scope: {:application, latest.application_id, latest.environment_id},
      details:
        if(hosts == [],
          do: %{"replaces" => latest.id},
          else: %{"replaces" => latest.id, "egress" => hosts}
        )
    ]

    Audit.decide(scope, "deployment.rotate", entry, fn ->
      deployment = rotation(latest, spec)
      {:ok, deployment, details: %{"deployment_id" => deployment.id}}
    end)
  end

  defp latest_in_force(application_id, environment_id) do
    Repo.one(
      from d in in_force_query(application_id),
        where: d.environment_id == ^environment_id,
        limit: 1
    )
  end

  # An application's deployments that may be in force, newest first: the first of them in an
  # environment is the one in force there (D-65).
  defp in_force_query(application_id) do
    from d in Deployment,
      where: d.application_id == ^application_id and d.state in @in_force,
      order_by: [desc: d.inserted_at, desc: d.id]
  end

  defp rotation(latest, spec) do
    id = Ecto.UUID.generate()

    deployment =
      Repo.insert!(%Deployment{
        id: id,
        application_id: latest.application_id,
        environment_id: latest.environment_id,
        manifest_version_id: latest.manifest_version_id,
        image: latest.image,
        image_digest: latest.image_digest,
        manifest_digest: latest.manifest_digest,
        authority_digest: latest.authority_digest,
        names: latest.names,
        object: latest.object,
        state: :pending,
        spec: Map.put(spec, "deployment", id),
        # D-123: the graph documents of the deployment it replaces, and the versions that one skipped.
        graph_skipped_versions: latest.graph_skipped_versions,
        # D-129: and where its image came from, which a rotation does not change.
        source: latest.source,
        build_id: latest.build_id,
        # D-105, #559: the image is still the one its deployer put there, so a rotation keeps the
        # deployer it replaces, whom four eyes compares an approver with, and the identity a
        # pipeline deployed it through (D-110). Whoever set the secret is in `secret.set`'s record.
        deployed_by_id: latest.deployed_by_id,
        deployed_through_id: latest.deployed_through_id
      })

    :ok = Landscape.carry(latest, deployment)
    deployment
  end

  # D-99: each secret the workload declares, resolved where it is deployed, or the deployment is
  # refused, naming those that are not (as FM-28 refuses a need that cannot be bound).
  defp resolved_secrets(application, environment, %EhosYaml{secrets: declared}) do
    case Secrets.resolve(application, environment, declared, lock: true) do
      {:ok, secrets} -> {:ok, secrets}
      {:error, names} -> {:error, :secret_unresolved, details: %{"secrets" => names}}
    end
  end

  # D-98: an application is seeded in an ephemeral environment only, with the profile the
  # environment got from its template; never in production, whatever its manifest says.
  defp seeded(%Environment{type: :ephemeral, seed_profile: profile}), do: %{profile: profile}
  defp seeded(%Environment{}), do: nil

  # D-98: an ephemeral environment belongs to one application, and only that one is deployed there.
  # An application EHOS does not know yet is not it.
  defp its_own(%Environment{application_id: nil}, _application), do: :ok
  defp its_own(%Environment{application_id: id}, %Application{id: id}), do: :ok

  defp its_own(%Environment{}, _other),
    do: {:error, :not_its_environment}

  # An arbitrary key for PostgreSQL's advisory locks, "EHDP" in ASCII, with the environment's.
  @deploy_lock 0x45484450

  # Deployments to an environment follow one another, and so do those making one object, whose
  # name another pair's may be: what makes a name or a binding free cannot change between the check
  # and the write. The environment's lock is always taken first. They share the environment's row,
  # as an activation and a binding do, so a removal waits for them or is seen by them (D-58). The
  # application's row is taken after it, and an activation takes the two the other way round: they
  # do not deadlock only because both share the environment's row, which shares do not wait for.
  # Neither may take it FOR UPDATE.
  defp held(environment, object) do
    _locked = locked(environment.id)
    _locked = locked(object)

    case Environments.lock_current(environment.id, :share) do
      nil -> {:error, :not_found}
      environment -> {:ok, environment}
    end
  end

  defp locked(key),
    do: Repo.query!("SELECT pg_advisory_xact_lock($1, hashtext($2))", [@deploy_lock, key])

  defp allowed(scope, capability, at) do
    if Authority.allowed?(principal(scope), capability, at),
      do: :ok,
      else: {:error, :forbidden, scope: at, details: %{"needs" => capability}}
  end

  # D-52: a deployment that puts another authority in force needs what an activation needs.
  defp authority_allowed(scope, application, environment, parsed, at) do
    in_force = application && Applications.version_in_force(application, environment)

    case Applications.authority_change(in_force, parsed.authority_digest) do
      "unchanged" -> :ok
      "changed" -> allowed(scope, @register, at)
    end
  end

  # An application EHOS did not know had no row to lock: one submitted and activated meanwhile is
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

  # FM-28: a need the environment cannot bind refuses the deployment before anything is written.
  defp bound(environment, application, runtime) do
    needs = needs(environment, application, runtime)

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

  defp entry_names(application, runtime),
    do: Enum.map(runtime.serves, &Ehos.Cluster.entry_name(application, &1.name))

  # D-55: what the deployment's objects are called is its own, and within the bounds of the names
  # it becomes: an entry's name is a DNS label, and a public one's host a host name. Each is a
  # refusal and its details, which sentence/3 says.
  defp naming(environment, application, runtime) do
    names = entry_names(application, runtime)
    domain = URI.parse(Credentials.issuer()).host

    too_long =
      for name <- names, String.length(name) > @max_label_length do
        {:name_too_long, %{"name" => name}}
      end

    hosts =
      for serve <- runtime.serves,
          serve.public,
          host = host(application, serve.name, environment, domain),
          String.length(host) > @max_host_length do
        {:host_too_long, %{"host" => host}}
      end

    too_long ++
      hosts ++ taken(environment, application, names) ++ object(environment, application)
  end

  # Another application's deployment in force there holds its names: one that failed left the
  # objects of the one before it, which still has them, and one superseded has none of its own.
  defp taken(_environment, _application, []), do: []

  defp taken(environment, application, names) do
    latest =
      from d in Deployment,
        join: a in assoc(d, :application),
        where:
          d.environment_id == ^environment.id and a.name != ^application and
            d.state in @in_force,
        distinct: d.application_id,
        order_by: [asc: d.application_id, desc: d.inserted_at],
        select: %{application: a.name, names: d.names}

    for %{names: theirs, application: other} <- Repo.all(latest),
        shared = Enum.filter(names, &(&1 in theirs)),
        shared != [] do
      {:name_taken, %{"names" => shared, "held_by" => other}}
    end
  end

  # The object is `<application>-<environment>`, which another pair may make too: one whose
  # deployment is in force, in an environment not removed.
  defp object(environment, application) do
    name = Cluster.name(application, environment.name)

    held_by =
      Repo.all(
        from d in Deployment,
          join: a in assoc(d, :application),
          join: e in assoc(d, :environment),
          where:
            d.object == ^name and d.state in @in_force and is_nil(e.removed_at) and
              (a.name != ^application or e.name != ^environment.name),
          distinct: true,
          select: {a.name, e.name}
      )

    for {other, elsewhere} <- held_by do
      {:object_taken, %{"object" => name, "held_by" => other, "held_in" => elsewhere}}
    end
  end

  # D-54: a database, once used there, stays bound: the deployment's object keeps its data, which
  # a manifest that needs none would have it drop.
  defp kept(_environment, nil, _runtime), do: []
  defp kept(_environment, _application, %EhosYaml{database: %EhosYaml.Database{}}), do: []

  defp kept(environment, application, _runtime) do
    if Resources.used?(environment, application, "postgres"),
      do: [{:database_kept, %{"need" => "database"}}],
      else: []
  end

  defp claimed(_environment, _application, []), do: {:ok, nil}

  defp claimed(environment, application, [{kind, resource, schema}]) do
    case Resources.claim(environment, application, kind, resource, schema) do
      {:ok, _binding} ->
        # D-100: an ephemeral environment's data is dropped when its deployment goes; one made
        # before D-98, which nothing takes down, keeps its own.
        {:ok,
         %{
           resource: resource.name,
           schema: schema,
           reclaim: environment.type == :ephemeral and not is_nil(environment.application_id)
         }}

      {:error, {:schema_taken, schema}} ->
        {:error, :schema_taken, details: %{"schema" => schema}}

      {:error, :moved} ->
        {:error, :binding_moved}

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
        deployed_by_id: Scope.acting_person(scope).id,
        deployed_through_id: scope.deployment_identity && scope.deployment_identity.id
      })

    :ok = documents(deployment, from, build, graph)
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

  # After the decision: the objects, then the state they leave the deployment in, under the
  # object's lock, so a deployment's objects are never written after a later one's. One a later
  # deployment was decided before is superseded, and its objects not written. The cluster's answer
  # is kept as the failure, as the operator's status will be (D-55). A deployment whose writer dies
  # before this stays pending, and the poller does it (D-65): whichever of the two takes the lock
  # second finds the deployment moved, and leaves it.
  defp realised(deployment) do
    case realised_once(deployment) do
      {:moved, result} ->
        :ok = broadcast([moved_by(result)])
        result

      {:already, moved} ->
        as_moved(moved)
    end
  end

  # Under the object's lock: `{:moved, result}` when this call moved the deployment, or
  # `{:already, deployment}` as another left it.
  defp realised_once(deployment) do
    {:ok, realised} =
      Repo.transact(fn ->
        _locked = locked(deployment.object)

        with %Deployment{state: :pending} = pending <- Repo.reload!(deployment),
             {:error, {:superseded, nil}} <- realise(pending) do
          {:ok, {:already, Repo.reload!(deployment)}}
        else
          %Deployment{} = moved -> {:ok, {:already, moved}}
          {:withdrawn, withdrawn} -> {:ok, {:already, withdrawn}}
          result -> {:ok, {:moved, result}}
        end
      end)

    realised
  end

  # A later deployment there that becomes active supersedes this one without its lock
  # (superseded_before/1), so that move may find it superseded already: nil. The other moves
  # cannot: no later deployment there can be decided while the lock is held, and none was.
  defp realise(deployment) do
    if later?(deployment) do
      {:error, {:superseded, moved(deployment, :pending, :superseded, nil)}}
    else
      written_and_moved(deployment)
    end
  end

  defp as_moved(%Deployment{state: :failed} = failed), do: {:error, {:cluster_refused, failed}}
  defp as_moved(%Deployment{state: :superseded} = gone), do: {:error, {:superseded, gone}}
  defp as_moved(deployment), do: {:ok, deployment}

  defp moved_by({:ok, deployment}), do: deployment
  defp moved_by({:error, {_reason, deployment}}), do: deployment

  defp later?(%Deployment{} = deployment) do
    Repo.exists?(
      from d in Deployment,
        where:
          d.application_id == ^deployment.application_id and
            d.environment_id == ^deployment.environment_id and
            d.inserted_at > ^deployment.inserted_at
    )
  end

  defp written_and_moved(deployment) do
    case written(deployment.spec) do
      :ok ->
        moved_unless_withdrawn(deployment, :activating, nil, &{:ok, &1})

      {:error, reason} ->
        failure = Ehos.Cluster.describe(reason)
        moved_unless_withdrawn(deployment, :failed, failure, &{:error, {:cluster_refused, &1}})
    end
  end

  # D-100: an environment's teardown withdraws a pending deployment without its object's lock, which
  # it could not take after the environment's row without deadlocking a deployment there. So the
  # move after the write may find it withdrawn: `{:withdrawn, deployment}`, which
  # `realised_once/1` answers as one another call moved, neither broadcast nor reported as this
  # call's move. Its object is deleted by `Ehos.Environments` after the teardown, or by the
  # poller's next pass.
  defp moved_unless_withdrawn(deployment, to, failure, answer) do
    case moved(deployment, :pending, to, failure) do
      nil ->
        case Repo.reload!(deployment) do
          %Deployment{state: :withdrawn} = withdrawn -> {:withdrawn, withdrawn}
          _other -> raise("#{deployment.id} was moved under its lock")
        end

      moved ->
        answer.(moved)
    end
  end

  # The column holds 1024 code points, as PostgreSQL counts them, and no NUL.
  @max_failure_length 1024

  # D-65: a move is made only from the state it was seen in, so of two nodes that see the same
  # status, or a writer and the poller, one moves the deployment, and the other gets nil.
  defp moved(deployment, from, to, failure) do
    query =
      from d in Deployment,
        where: d.id == ^deployment.id and d.state == ^from,
        select: d

    case Repo.update_all(query,
           set: [state: to, failure: failure && storable(failure), updated_at: DateTime.utc_now()]
         ) do
      {1, [moved]} -> moved
      {0, []} -> nil
    end
  end

  defp storable(text) do
    text = if String.valid?(text), do: text, else: inspect(text)

    text
    |> String.replace(<<0>>, "\uFFFD")
    |> String.codepoints()
    |> Enum.take(@max_failure_length)
    |> Enum.join()
  end

  # A write that timed out may have been made all the same: the object says whether it was.
  defp written(%{"application" => application, "environment" => environment} = spec) do
    with :ok <- Cluster.impl().apply_application(application) do
      spec
      |> Cluster.impl().apply_deployment()
      |> confirmed(Cluster.name(application, environment), spec)
    end
  end

  defp confirmed({:error, :timeout} = timeout, name, spec) do
    if Cluster.impl().deployment_spec(name) == {:ok, spec},
      do: :ok,
      else: timeout
  end

  defp confirmed(result, _name, _spec), do: result

  # What a refusal says, from its reason, its details and what it was about: the application's
  # name and the environment's. The preview says it so, and an application's page from the record,
  # whose details are what this module put there; anything else is said by its reason alone.
  defp sentence(:forbidden, %{"needs" => capability}, %{"environment" => environment})
       when is_binary(capability),
       do: "it needs #{capability} in #{environment}"

  defp sentence(:unbound, %{"needs" => [_ | _] = reasons}, _about), do: Enum.join(reasons, "; ")

  defp sentence(:name_too_long, %{"name" => name}, _about),
    do: "the entry's name #{name} is longer than #{@max_label_length} characters"

  defp sentence(:host_too_long, %{"host" => host}, _about),
    do: "the address #{host} is longer than #{@max_host_length} characters"

  defp sentence(:name_taken, %{"names" => [_ | _] = names, "held_by" => other}, about),
    do: "#{Enum.join(names, ", ")} is #{other}'s in #{about["environment"]}"

  defp sentence(:object_taken, %{"object" => name, "held_by" => other, "held_in" => there}, _),
    do: "the object #{name} is #{other}'s in #{there}"

  defp sentence(:database_kept, _details, about),
    do: "#{about["application"]} used a database in #{about["environment"]}, which stays bound"

  defp sentence(:schema_taken, %{"schema" => schema}, _about),
    do: "the schema #{schema} is another binding's"

  defp sentence(:binding_moved, _details, _about),
    do: "the application's binding moved while the deployment was decided"

  defp sentence(:changed, _details, about),
    do: "the version in force in #{about["environment"]} changed after the preview"

  defp sentence(:not_found, _details, about), do: "#{about["environment"]} was removed meanwhile"

  defp sentence(:no_room, %{"room" => [_ | _] = reasons}, _about), do: Enum.join(reasons, "; ")

  defp sentence(:not_its_environment, _details, about),
    do: "#{about["environment"]} is an ephemeral environment of another application"

  defp sentence(reason, _details, _about), do: "refused: #{reason}"

  ## Status back (D-65)

  @doc """
  Subscribes the caller to the moves of the deployments of an application, `{:application, id}`,
  or in an environment, `{:environment, id}`. Each arrives as `{Ehos.Deployments, :moved,
  deployment}` once the move has committed: one message for the moves one comparison makes of an
  application's deployments in an environment, with one of them.
  """
  @spec subscribe({:application | :environment, Ecto.UUID.t()}) :: :ok | {:error, term()}
  def subscribe({kind, id}) when kind in [:application, :environment] and is_binary(id),
    do: Phoenix.PubSub.subscribe(Ehos.PubSub, topic(kind, id))

  defp topic(kind, id), do: "deployments:#{kind}:#{id}"

  defp broadcast(moved) do
    _sent =
      for %Deployment{} = deployment <- moved,
          topic <- [
            topic(:application, deployment.application_id),
            topic(:environment, deployment.environment_id)
          ] do
        Phoenix.PubSub.broadcast(Ehos.PubSub, topic, {__MODULE__, :moved, deployment})
      end

    :ok
  end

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
  (`Ehos.SignIn.Clients.Deployments`). That is no move, and is not broadcast.

  A move goes into the deployment's row, with when it was made, and not into the audit record: it
  is an observation, not a decision (D-55). A deployment in a removed environment, or decided
  before its spec was kept, is left alone. Returns the deployments moved, broadcast (`subscribe/1`).
  """
  @spec reconcile(%{String.t() => map()}, keyword()) :: [Deployment.t()]
  def reconcile(objects, opts \\ []) when is_map(objects) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
    pending_after = Keyword.fetch!(opts, :pending_after)

    Repo.all(
      from d in Deployment,
        join: e in assoc(d, :environment),
        where: d.state in @in_force and is_nil(e.removed_at) and not is_nil(d.spec),
        order_by: [asc: d.environment_id, asc: d.application_id, desc: d.inserted_at, desc: d.id]
    )
    |> Enum.chunk_by(&{&1.environment_id, &1.application_id})
    |> Enum.flat_map(&compared_pair(&1, objects, now, pending_after))
  end

  # One application's deployments in one environment, the latest first. What one comparison
  # raises is logged, and the others are made all the same: what moved before it is broadcast.
  defp compared_pair([latest | _earlier] = deployments, objects, now, pending_after) do
    object = objects[latest.object]

    moved =
      for deployment <- deployments,
          moved <- guarded(latest, fn -> compared(deployment, object, now, pending_after) end),
          do: moved

    # Once one has moved, the one in force may be another: it is put right on the next pass.
    _put_right = if moved == [], do: guarded(latest, fn -> put_right(latest, object) end)
    _kept = guarded(latest, fn -> kept_client_key(deployments, object) end)

    # One message for the pair, as soon as it has moved: a page reads it again whatever moved.
    :ok = broadcast(Enum.take(moved, 1))
    moved
  end

  defp guarded(deployment, compare) do
    compare.()
  rescue
    error ->
      Logger.error(
        "the deployments of #{deployment.object} could not be compared with it: " <>
          Exception.message(error)
      )

      []
  end

  # D-64, D-68: the client key belongs to the workload, one Secret per application and environment,
  # so what the operator reports, a key or none, is kept in the row of every deployment in force
  # there: the one a stalled rollout's restore keeps serving included, whose status names the
  # stalled one (D-65). Only a status about a deployment of this application and environment, in
  # any state, is taken: an object another's name collides with is never trusted for this client
  # (decisions refuse such a name, `object_taken`). Not a move: nothing is broadcast, and nothing
  # is written while every row holds the key already. A missing object changes nothing. Two nodes
  # passing at once may write an older key for one interval; the next pass puts it right.
  defp kept_client_key([latest | _] = deployments, object) do
    status = (object && object["status"]) || %{}
    about = status["deployment"]
    key = client_key(status["clientKey"])

    if is_binary(about) and Enum.any?(deployments, &(&1.client_key != key)) and
         ours?(deployments, latest, about) do
      ids = Enum.map(deployments, & &1.id)

      _ =
        Repo.update_all(
          from(d in Deployment,
            where: d.id in ^ids and fragment("? IS DISTINCT FROM ?", d.client_key, ^key)
          ),
          set: [client_key: key]
        )
    end

    :ok
  end

  defp ours?(deployments, latest, about) do
    Enum.any?(deployments, &(&1.id == about)) or
      (match?({:ok, _uuid}, Ecto.UUID.cast(about)) and
         Repo.exists?(
           from d in Deployment,
             where:
               d.id == ^about and d.application_id == ^latest.application_id and
                 d.environment_id == ^latest.environment_id
         ))
  end

  # D-68's public key, and nothing else of what the status holds: the CRD admits no other, and a
  # status written before it did is held to it here.
  @client_key_members ~w(alg crv kid kty use x)
  defp client_key(%{"kty" => "OKP", "crv" => "Ed25519", "alg" => "Ed25519", "use" => "sig"} = key) do
    key = Map.take(key, @client_key_members)

    if Enum.all?(~w(x kid), &(is_binary(key[&1]) and key[&1] =~ ~r/\A[A-Za-z0-9_-]{43}\z/)),
      do: key
  end

  defp client_key(_key), do: nil

  defp compared(%Deployment{state: :pending} = deployment, _object, now, pending_after) do
    if DateTime.diff(now, deployment.inserted_at, :millisecond) > pending_after,
      do: lost_writer(deployment),
      else: []
  end

  defp compared(%Deployment{state: :activating, id: id} = deployment, object, _now, _after) do
    status = (object && object["status"]) || %{}

    if status["deployment"] == id do
      progressing = condition(status, "Progressing")
      available = condition(status, "Available")

      cond do
        # Only a stall the operator acts on, which it records (D-65, D-67). Progressing is False for
        # other reasons too: a ReplicaSet refused for a while by a quota, which Kubernetes retries,
        # or a restart of a spec that was available already, which nothing puts back.
        progressing["status"] == "False" and stalled?(object) ->
          failure = "#{progressing["reason"]}: #{progressing["message"]}"
          List.wrap(failed(deployment, failure))

        available["status"] == "True" and status["image"] == deployment.image_digest ->
          activated(deployment)

        true ->
          []
      end
    else
      []
    end
  end

  defp compared(_active, _object, _now, _pending_after), do: []

  defp condition(status, type) do
    Enum.find(List.wrap(status["conditions"]), %{}, &(is_map(&1) and &1["type"] == type))
  end

  defp failed(deployment, failure), do: moved(deployment, :activating, :failed, failure)

  defp activated(deployment) do
    {:ok, moved} =
      Repo.transact(fn ->
        case moved(deployment, :activating, :active, nil) do
          nil ->
            {:ok, []}

          active ->
            superseded = superseded_before(active)
            # D-105: a candidate superseded no longer is one, and its promotion is withdrawn.
            _withdrawn = Ehos.Promotions.withdraw_with_candidates(Enum.map(superseded, & &1.id))
            {:ok, [active | superseded]}
        end
      end)

    moved
  end

  defp superseded_before(%Deployment{} = active) do
    {_count, superseded} =
      Repo.update_all(
        from(d in Deployment,
          where:
            d.application_id == ^active.application_id and
              d.environment_id == ^active.environment_id and d.state in @in_force and
              d.inserted_at < ^active.inserted_at,
          select: d
        ),
        set: [state: :superseded, updated_at: DateTime.utc_now()]
      )

    superseded
  end

  # The decision's own writer takes the same lock, and whichever is second finds it moved.
  defp lost_writer(deployment) do
    case realised_once(deployment) do
      {:moved, result} -> [moved_by(result)]
      {:already, _moved} -> []
    end
  end

  # A write that timed out may land after a later one's, and put the older spec back; or a write
  # that timed out, its deployment failed for it, may land after all. The one in force is written
  # again, under the object's lock, once it is still the one in force there. An object whose
  # current generation the operator recorded stalled is left alone: the operator put the last
  # available spec back, or scaled the workload to zero when that spec cannot be put back, as one
  # with other data cannot (D-65), and writing over it from here would undo that.
  defp put_right(%Deployment{state: state} = deployment, %{} = object)
       when state in [:activating, :active] do
    with true <- get_in(object, ["spec", "deployment"]) != deployment.id,
         false <- stalled?(object),
         {:ok, {:error, reason}} <- Repo.transact(fn -> written_again(deployment) end) do
      Logger.warning(
        "#{deployment.object} carries another deployment's spec, and #{deployment.id}'s " <>
          "could not be written again: #{Ehos.Cluster.describe(reason)}"
      )
    else
      _put_right_or_left -> :ok
    end
  end

  defp put_right(_deployment, _object), do: :ok

  # D-67: the operator records the generation whose rollout stalled, and acts on that one (D-65).
  defp stalled?(object) do
    generation = get_in(object, ["metadata", "generation"])
    generation != nil and get_in(object, ["status", "stalled"]) == generation
  end

  defp written_again(deployment) do
    _locked = locked(deployment.object)
    {:ok, if(in_force?(deployment), do: written(deployment.spec), else: :ok)}
  end

  defp in_force?(%Deployment{} = deployment) do
    latest =
      Repo.one(
        from d in Deployment,
          where:
            d.application_id == ^deployment.application_id and
              d.environment_id == ^deployment.environment_id and
              d.state in @in_force,
          order_by: [desc: d.inserted_at, desc: d.id],
          limit: 1,
          select: d.id
      )

    latest == deployment.id
  end

  ## Reading

  # The reasons the decision records, as sentence/3 knows them; the record keeps them as text.
  @recorded ~w(forbidden unbound name_too_long host_too_long name_taken object_taken
               database_kept schema_taken binding_moved changed not_found no_room)a
            |> Map.new(&{Atom.to_string(&1), &1})

  # How many deployments, and how many refusals, an application's page shows in an environment.
  @history_limit 50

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
        Enum.any?(held, &reaches?(&1, environment)),
        do: environment
  end

  @doc """
  The environments where `scope` may see the application's deployments, in the order of their
  names: those where it holds `ehos.application.deploy` or `ehos.application.register` for the
  application, but for another application's ephemeral environments (D-98, #647).
  """
  @spec visible_environments(Scope.t() | nil, Application.t()) :: [Environment.t()]
  def visible_environments(scope, %Application{id: id}) do
    held = held(scope)

    for environment <- Environments.list_environments(),
        visible?(held, environment, id),
        do: environment
  end

  @doc """
  Which of `application_ids` `scope` may see in `environment`, by the rule `visible_environments/2`
  applies to one application (D-98, #647), with the scopes it holds read once: for the landscape
  of an environment (D-123).
  """
  @spec visible_applications(Scope.t() | nil | {:held, [Authority.scope()]}, Environment.t(), [
          Ecto.UUID.t()
        ]) :: [Ecto.UUID.t()]
  def visible_applications({:held, held}, %Environment{} = environment, application_ids),
    do: Enum.filter(application_ids, &visible?(held, environment, &1))

  def visible_applications(scope, environment, application_ids),
    do: visible_applications({:held, held(scope)}, environment, application_ids)

  @doc """
  The environment named `name`, for reading its landscape (D-123, #791): `{:ok, environment, held}`
  when `scope` may see some application there by D-98's rule, whether or not one is deployed, with
  `held`, the scopes it read, for `Ehos.Landscape.of_environment/3`. Otherwise as reading an
  application's deployments there answers a name it cannot read: `:not_found` to someone who holds
  `ehos.application.deploy` or `ehos.application.register` at the whole platform; `:forbidden` to
  anyone else, recorded as `deployment.read` with the name given, so that a name is not learned by
  asking. The scopes are read once either way, so neither answer takes longer for a name that is
  an environment's.
  """
  @spec landscape_environment(Scope.t() | nil, String.t()) ::
          {:ok, Environment.t(), [Authority.scope()]} | {:error, :not_found | :forbidden}
  def landscape_environment(scope, name) when is_binary(name) do
    given = %{"environment" => Audit.given(name)}
    held = held(scope)

    with %Environment{} = environment <- Environments.visible_named(scope, name),
         true <- Enum.any?(held, &reads_in?(&1, environment)) do
      {:ok, environment, held}
    else
      _none -> unknown(scope, held, nil, given)
    end
  end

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
  def graph_deployment(scope, name, id) when is_binary(name) and is_binary(id) do
    held = held(scope)

    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Deployment{} = deployment <-
           Repo.one(
             from d in Deployment,
               join: a in assoc(d, :application),
               join: e in subquery(Environments.current()),
               on: e.id == d.environment_id,
               where: d.id == ^uuid and a.name == ^name,
               preload: [:application, :environment]
           ) do
      if visible?(held, deployment.environment, deployment.application_id) do
        {:ok, deployment, later_active(deployment)}
      else
        given = %{"application" => Audit.given(name), "deployment" => Audit.given(id)}
        _ = refuse_read(scope, given, scope: {:application, deployment.application_id})
        {:error, :not_found}
      end
    else
      _none -> {:error, :not_found}
    end
  end

  # The application's latest `active` deployment in the environment, as the landscape draws it,
  # when it is another than `deployment` and decided after it.
  defp later_active(%Deployment{} = deployment) do
    Repo.one(
      from d in Deployment,
        where:
          d.application_id == ^deployment.application_id and
            d.environment_id == ^deployment.environment_id and d.state == :active and
            d.id != ^deployment.id and d.inserted_at > ^deployment.inserted_at,
        order_by: [desc: d.inserted_at, desc: d.id],
        limit: 1
    )
  end

  @doc """
  Whether `scope` may read the landscape of `environment`, as `landscape_environment/2` would let
  it, without recording anything: for a page that offers the landscape only to whom it opens.
  """
  @spec reads_landscape?(Scope.t() | nil, Environment.t()) :: boolean()
  def reads_landscape?(scope, %Environment{} = environment),
    do: Enum.any?(held(scope), &reads_in?(&1, environment))

  @doc """
  The environments whose landscape `scope` may read, as `reads_landscape?/2` tells of each, by
  name: for the landscape's page to offer them (#1079). Nothing is recorded.
  """
  @spec landscape_environments(Scope.t() | nil) :: [Environment.t()]
  def landscape_environments(scope), do: readable_landscapes(held(scope))

  @doc """
  The environments whose landscape `scope` may read, as `landscape_environments/1` gives them, for
  `GET /api/v1/landscape/environments` (ehos-tools#546): `{:error, :forbidden}` to one who holds
  `ehos.application.deploy` and `ehos.application.register` nowhere, recorded as a refused
  `deployment.read` as a read of a landscape is; a list, empty or not, recorded nowhere, otherwise.
  """
  @spec listed_landscapes(Scope.t() | nil) :: {:ok, [Environment.t()]} | {:error, :forbidden}
  def listed_landscapes(scope) do
    case held(scope) do
      [] ->
        _ = refuse_read(scope, %{}, [])
        {:error, :forbidden}

      held ->
        {:ok, readable_landscapes(held)}
    end
  end

  defp readable_landscapes(held) do
    for environment <- Environments.list_environments(),
        Enum.any?(held, &reads_in?(&1, environment)),
        do: environment
  end

  # Whether a scope holds some application there: the whole platform, an application whose
  # environment it may be, or one there.
  defp reads_in?(:platform, _environment), do: true

  defp reads_in?({:application, id}, environment),
    do: Environments.of_application?(environment, id)

  defp reads_in?(
         {:application, id, environment_id},
         %Environment{id: environment_id} = environment
       ),
       do: Environments.of_application?(environment, id)

  defp reads_in?(_scope, _environment), do: false

  defp visible?(held, environment, id),
    do:
      Environments.of_application?(environment, id) and
        Enum.any?(held, &Authority.contains?(&1, {:application, id, environment.id}))

  defp held(scope),
    do: Enum.flat_map([@deploy, @register], &Authority.scopes(principal(scope), &1))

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
  The application's deployments in `environment`, for someone who holds `ehos.application.deploy`
  or `ehos.application.register` for it there: the latest that the cluster has or is being given,
  which is in force, and the addresses of its public entries (D-55); then the other deployments
  and the deployments refused, newest first, at most `limit` of each (`history_limit/0`, the
  default). A refusal is listed when the decision refused it, which is once the manifest named the
  application.
  """
  @spec history(Scope.t() | nil, Application.t(), Environment.t(), [{:limit, pos_integer()}]) ::
          {:ok, history()} | {:error, :forbidden}
  def history(scope, %Application{} = application, %Environment{} = environment, opts \\ []) do
    at = {:application, application.id, environment.id}
    limit = Keyword.get(opts, :limit, @history_limit)

    if reads_history?(scope, at) do
      # #802: the names of the secrets a deployment changed, to someone who may list them.
      names? = Secrets.listable?(scope, application, environment)
      {:ok, read_history(application, environment, limit, names?)}
    else
      {:error, :forbidden}
    end
  end

  # D-110: a deployment identity reads only where it may deploy, its application's ephemeral
  # environments, as Ehos.Authority decides, not wherever the person it acts for may.
  defp reads_history?(%Scope{deployment_identity: %{}} = scope, at),
    do: Authority.allowed?(principal(scope), @deploy, at)

  defp reads_history?(scope, at), do: Enum.any?(held(scope), &Authority.contains?(&1, at))

  @doc "How many deployments, and how many refusals, `history/4` lists at most."
  @spec history_limit() :: pos_integer()
  def history_limit, do: @history_limit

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
  def history_named(scope, name, environment_name, opts \\ [])
      when is_binary(name) and is_binary(environment_name) do
    given = %{"application" => Audit.given(name), "environment" => Audit.given(environment_name)}

    application = Applications.get_application_by_name(name)

    # D-98, #654: another application's ephemeral environment is none of this one's.
    with %Application{} <- application,
         %Environment{} = environment <- Environments.visible_named(scope, environment_name),
         true <- Environments.of_application?(environment, application.id) do
      with {:error, :forbidden} = refused <- history(scope, application, environment, opts) do
        _ = refuse_read(scope, given, scope: {:application, application.id, environment.id})
        refused
      end
    else
      _none -> unknown(scope, application, given)
    end
  end

  # A name that is none: told to someone who could read whatever it named, and otherwise refused,
  # for the application when it is one, or with the names alone.
  # D-110: to a pipeline, any environment not its own is none.
  defp unknown(scope, application, given), do: unknown(scope, held(scope), application, given)

  defp unknown(%Scope{deployment_identity: %{}}, _held, _application, _given),
    do: {:error, :not_found}

  defp unknown(scope, held, application, given) do
    {at, entry} =
      if application,
        do: {{:application, application.id}, [scope: {:application, application.id}]},
        else: {:platform, []}

    if Enum.any?(held, &Authority.contains?(&1, at)) do
      {:error, :not_found}
    else
      _ = refuse_read(scope, given, entry)
      {:error, :forbidden}
    end
  end

  # As `manifest.read` is: only a refused read is recorded, with what the caller gave.
  defp refuse_read(scope, given, entry),
    do:
      Audit.refused(
        scope,
        "deployment.read",
        :missing_capability,
        Keyword.merge([capability: @deploy, details: given], entry)
      )

  defp read_history(application, environment, limit, names?) do
    ours = from d in Deployment, where: d.application_id == ^application.id

    ours =
      from d in ours,
        where: d.environment_id == ^environment.id,
        order_by: [desc: d.inserted_at, desc: d.id]

    in_force =
      Repo.one(
        from d in ours,
          where: d.state in @in_force,
          limit: 1,
          # D-146: and the build it was made from, without its manifest or stated commits.
          preload: [:manifest_version, :promotion, build: ^Builds.shown()]
      )

    deployments =
      Repo.all(
        from d in ours,
          where: d.id != ^((in_force && in_force.id) || Ecto.UUID.generate()),
          limit: ^limit,
          preload: [:promotion, build: ^Builds.shown()]
      )

    nexts = nexts([in_force | deployments], names?)
    in_force = in_force && promoted(in_force, environment)

    refused = refused(application, environment, limit)

    labels =
      [in_force | deployments]
      |> Enum.reject(&is_nil/1)
      |> Enum.map(& &1.deployed_by_id)
      |> Enum.concat(for event <- refused, event.actor_id, do: event.actor_id)
      |> Accounts.principal_labels()

    about = %{"application" => application.name, "environment" => environment.name}

    before =
      Enum.map(deployments, &Map.put(listed(&1, labels), :next, nexts[&1.id])) ++
        Enum.map(refused, &listed_refusal(&1, labels, about))

    %{
      in_force: in_force && listed(in_force, labels),
      addresses: addresses(in_force, application, environment),
      # Both times come from the database's clock; an id settles the same microsecond.
      before: Enum.sort_by(before, &{DateTime.to_unix(&1.at, :microsecond), listed_id(&1)}, :desc)
    }
  end

  defp listed_id(%{deployment: %Deployment{id: id}}), do: id
  defp listed_id(%{id: id}), do: id

  # #802: each deployment read, by id, to the one after it among those read, in EHOS's order: by
  # the moment each was decided, then by id. One superseded names the first after it that did not
  # fail and was not withdrawn, which took its place; any other, the one decided next. The newest
  # read has none.
  defp nexts(deployments, names?) do
    sorted =
      deployments
      |> Enum.reject(&is_nil/1)
      |> Enum.sort_by(&{DateTime.to_unix(&1.inserted_at, :microsecond), &1.id})

    sorted
    |> Enum.with_index()
    |> Enum.flat_map(fn {older, index} ->
      later = Enum.drop(sorted, index + 1)

      case next_of(older, later) do
        nil ->
          []

        newer ->
          [
            {older.id,
             %{
               id: newer.id,
               at: newer.inserted_at,
               state: newer.state,
               changes: changes(older, newer, names?)
             }}
          ]
      end
    end)
    |> Map.new()
  end

  defp next_of(%Deployment{state: :superseded}, later),
    do: Enum.find(later, &(&1.state not in [:failed, :withdrawn])) || List.first(later)

  defp next_of(_older, later), do: List.first(later)

  # D-105, #802: a rotation of production's secrets keeps the promoted image and manifest, and no
  # promotion names the deployment it made: the approved promotion of that version whose own
  # deployment ran brought it, not one approved again whose deployment failed.
  defp promoted(%Deployment{promotion: nil} = deployment, %Environment{type: :production}) do
    promotion =
      Repo.one(
        from p in Ehos.Promotions.Promotion,
          join: brought in assoc(p, :deployment),
          where:
            p.application_id == ^deployment.application_id and
              p.environment_id == ^deployment.environment_id and p.state == :approved and
              p.image_digest == ^deployment.image_digest and
              p.manifest_digest == ^deployment.manifest_digest and
              brought.state not in [:failed, :withdrawn],
          order_by: [desc: p.inserted_at, desc: p.id],
          limit: 1
      )

    %{deployment | promotion: promotion}
  end

  defp promoted(deployment, _environment), do: deployment

  # The secrets by name to someone who may list them (`Secrets.listable?/3`); to anyone else, that
  # secrets changed and not which.
  defp changes(older, newer, names?) do
    secrets =
      case changed_secrets(older.spec, newer.spec) do
        [] -> false
        names when names? -> {:secrets, names}
        _names -> {:secrets, []}
      end

    Enum.reject(
      [
        older.image_digest != newer.image_digest && :image,
        older.manifest_digest != newer.manifest_digest && :manifest,
        secrets
      ],
      &(&1 == false)
    )
  end

  # D-99: a secret's version, or where it is read from, as the deployment was given it; one given
  # to only one of the two changed too.
  defp changed_secrets(older, newer) do
    {before, now} = {given_secrets(older), given_secrets(newer)}

    (Map.keys(before) ++ Map.keys(now))
    |> Enum.uniq()
    |> Enum.filter(&(before[&1] != now[&1]))
    |> Enum.sort()
  end

  defp given_secrets(%{"secrets" => secrets}) when is_list(secrets),
    do: Map.new(secrets, &{&1["name"], Map.take(&1, ~w(path version versionId))})

  defp given_secrets(_spec), do: %{}

  # D-39: what the decision refused once it knew the application. An environment of the same name
  # removed before this one was created is not this one.
  defp refused(application, environment, limit) do
    Repo.all(
      from e in Event,
        where:
          e.action == "deployment.deploy" and e.outcome == :refused and
            fragment("(?->>'application')", e.details) == ^application.name and
            fragment("(?->>'environment')", e.details) == ^environment.name and
            e.occurred_at >= ^environment.inserted_at,
        order_by: [desc: e.occurred_at, desc: e.id],
        limit: ^limit
    )
  end

  defp listed(deployment, labels),
    do: %{
      kind: :deployment,
      at: deployment.inserted_at,
      deployment: deployment,
      by: label(labels, deployment.deployed_by_id)
    }

  defp listed_refusal(event, labels, about) do
    why =
      case Map.fetch(@recorded, event.reason) do
        {:ok, reason} -> sentence(reason, event.details, about)
        :error -> "refused: #{event.reason}"
      end

    %{
      kind: :refused,
      at: event.occurred_at,
      id: event.id,
      image: text(event.details["image"]),
      digest: text(event.details["digest"]),
      by: label(labels, event.actor_id),
      why: why
    }
  end

  defp text(value) when is_binary(value), do: value
  defp text(_value), do: nil

  defp label(labels, id) do
    case Map.fetch(labels, id) do
      {:ok, %{label: label}} -> label
      :error -> nil
    end
  end

  @doc """
  The addresses of `deployment`'s public entries in `environment`, its manifest version preloaded:
  where a person opens a candidate (D-105).
  """
  @spec addresses_of(Deployment.t(), Application.t(), Environment.t()) :: [String.t()]
  def addresses_of(%Deployment{} = deployment, application, environment),
    do: addresses(deployment, application, environment)

  # D-55: a public entry is served at `<entry's name>.<environment>.<domain>`.
  defp addresses(nil, _application, _environment), do: []

  defp addresses(%Deployment{manifest_version: version}, application, environment) do
    domain = URI.parse(Credentials.issuer()).host

    for %{"name" => name, "public" => true} <- ManifestVersion.document(version)["serves"] || [],
        do: "https://" <> host(application.name, name, environment, domain)
  end

  # D-55: as the operator's Ingress names it, from the domain the chart sets for both.
  defp host(application, entry, environment, domain),
    do: "#{Ehos.Cluster.entry_name(application, entry)}.#{environment.name}.#{domain}"

  @doc """
  Of the application × environment pairs given, by ids, those whose active deployment signs people
  in (D-69) and is a client of sign-in, its key reported, as `Ehos.SignIn.Clients.Deployments`
  has it; each with the address of its pages (D-68), for a person to open (D-82). One query.
  """
  @spec pages([{Ecto.UUID.t(), Ecto.UUID.t()}]) :: %{{Ecto.UUID.t(), Ecto.UUID.t()} => String.t()}
  def pages([]), do: %{}

  def pages(pairs) do
    wanted = MapSet.new(pairs)
    application_ids = pairs |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    environment_ids = pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    Repo.all(
      from d in Deployment,
        join: a in assoc(d, :application),
        join: e in assoc(d, :environment),
        where:
          d.application_id in ^application_ids and d.environment_id in ^environment_ids and
            d.state == :active and is_nil(e.removed_at) and not is_nil(d.client_key) and
            fragment("jsonb_typeof(?->'signIn') = 'object'", d.spec),
        select: {{d.application_id, d.environment_id}, {a.name, e.name}}
    )
    |> Enum.filter(fn {pair, _names} -> MapSet.member?(wanted, pair) end)
    |> Map.new(fn {pair, {application, environment}} ->
      {pair, web_address(application, environment)}
    end)
  end

  @doc """
  The address of `application`'s entry `web` in `environment`, both by name (D-55): its own host,
  `https://<application>.<environment>.<installation domain>`, the domain being EHOS's issuer's
  host, as the chart sets the operator's. Sign-in's callback and post-logout addresses, and the
  one address that names the application as `resource`, are on it (D-68).
  """
  @spec web_address(String.t(), String.t()) :: String.t()
  def web_address(application, environment)
      when is_binary(application) and is_binary(environment) do
    domain = URI.parse(Credentials.issuer()).host
    "https://" <> host(application, "web", %{name: environment}, domain)
  end

  @doc """
  What is deployed in `environment`, as `scope` may see it: each application whose deployments
  there it may see (`history/3`), with the deployment in force, in the order of the applications'
  names. Applications it may not see are left out, so it does not learn they are there.
  """
  @spec deployed(Scope.t() | nil, Environment.t()) :: [
          %{application: Application.t(), deployment: Deployment.t()}
        ]
  def deployed(scope, %Environment{id: environment_id}) do
    case held(scope) do
      [] ->
        []

      held ->
        Repo.all(
          from d in Deployment,
            join: a in assoc(d, :application),
            where: d.environment_id == ^environment_id and d.state in @in_force,
            distinct: d.application_id,
            order_by: [asc: d.application_id, desc: d.inserted_at, desc: d.id],
            preload: [application: a]
        )
        |> Enum.filter(fn deployment ->
          Enum.any?(
            held,
            &Authority.contains?(&1, {:application, deployment.application_id, environment_id})
          )
        end)
        |> Enum.map(&%{application: &1.application, deployment: &1})
        |> Enum.sort_by(& &1.application.name)
    end
  end

  # D-110: a person, or a deployment identity carrying the person it acts for, which Ehos.Authority
  # allows only its application's ephemeral environments.
  defp principal(scope), do: Scope.principal(scope)
end
