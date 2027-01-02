defmodule Ehos.Applications do
  @moduledoc """
  Registers the applications EHOS governs and the versions of their manifests, and answers which
  version is in force in each environment (D-32, D-38).

  A manifest is submitted by someone who holds `ehos.application.register`: at the whole platform
  for an application that does not exist yet, which the first submission creates, and for the
  application for a later one. Only a deployment puts a version in force in an environment, and in
  production only the deployment of a promotion; nobody puts one in force by hand. A version can be
  compared with the one in force (`review_named/4`), which changes nothing.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Environments,
      Ehos.JsonSchema,
      Ehos.Repo,
      Ehos.Text
    ],
    exports: [
      Application,
      EhosYaml,
      EhosYaml.Compute,
      EhosYaml.Database,
      EhosYaml.Mail,
      EhosYaml.People,
      EhosYaml.Schema,
      EhosYaml.Secret,
      EhosYaml.Service,
      EhosYaml.SignIn,
      Manifest,
      Manifest.NewerVersion,
      ManifestVersion,
      VersionInForce
    ]

  import Ecto.Query, warn: false

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications.{Application, EhosYaml, Manifest, ManifestVersion, VersionsKept}
  alias Ehos.Applications.{SubscriptionGrant, VersionInForce}
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Environments.Environment
  alias Ehos.Repo

  @register "ehos.application.register"
  @deploy Authority.capability!("ehos.application.deploy")

  @doc """
  How many applications and utility services are registered, as the license report counts them
  (D-212).
  """
  @spec count_by_kind() :: %{application: non_neg_integer(), service: non_neg_integer()}
  def count_by_kind do
    counts = Repo.all(from a in Application, group_by: a.kind, select: {a.kind, count()})
    Map.merge(%{application: 0, service: 0}, Map.new(counts))
  end

  @doc "The largest manifest accepted, in bytes (D-38)."
  @spec max_manifest_bytes() :: pos_integer()
  def max_manifest_bytes, do: Manifest.max_bytes()

  @typedoc """
  A manifest as `check_document/1` shows it: what EHOS would act on. `runtime` is what EHOS reads
  from a v2's `needs`, `serves`, `health` and `sign_in`, and nil for a v1, which has none.
  """
  @type checked_manifest :: %{
          version: String.t(),
          application: String.t(),
          kind: :application | :service,
          digest: String.t(),
          authority_digest: String.t(),
          capabilities: [%{name: String.t(), label: String.t()}],
          roles: [%{name: String.t(), label: String.t(), capabilities: [String.t()]}],
          runtime: EhosYaml.t() | nil
        }

  @doc """
  Checks a document and records nothing (D-51): an `ehos.yaml` of a version EHOS accepts, read
  into its internal model, or an application manifest, with what EHOS would act on. It decides
  nothing, so it needs no capability, and the console's checking page and the API call it alike.

  A document is a manifest when it is a JSON object that names one, `"schema": "ehos.manifest/…"`,
  as its text or, within a manifest's size, its decoded value shows; anything else is read as
  `ehos.yaml`, which is YAML and so may be written as JSON too. A manifest's reasons
  are those `submit_manifest/2` would give, each about the document as a whole. It takes no scope:
  what it answers is the same for anyone.
  """
  @spec check_document(binary()) ::
          {:ok, {:ehos_yaml, EhosYaml.t()} | {:manifest, checked_manifest()}}
          | {:error, [EhosYaml.error()]}
  def check_document(document) when is_binary(document) do
    # Found by its text first, so that a manifest written plainly is refused for a syntax error and
    # decoded once; one whose schema is escaped is found only when it decodes. Only a JSON object
    # is one, so an ehos.yaml that mentions a manifest in a comment or a value is read as ehos.yaml.
    if manifest?(document) do
      check_manifest(document)
    else
      with {:ok, model} <- EhosYaml.validate(document), do: {:ok, {:ehos_yaml, model}}
    end
  end

  defp manifest?(document) do
    String.starts_with?(String.trim_leading(document), "{") and
      (Regex.match?(~r/"schema"\s*:\s*"ehos\.manifest\//, document) or
         (byte_size(document) <= Manifest.max_bytes() and
            names_a_manifest?(Jason.decode(document))))
  end

  # JSON may escape any character of the schema's value, `ehos.manifest\/v9` among them, which
  # the text does not show: a JSON object is then told by the value it decodes to. Only one a
  # manifest may be is decoded, since the checking page takes a paste of any length.
  defp names_a_manifest?({:ok, %{"schema" => "ehos.manifest/" <> _version}}), do: true
  defp names_a_manifest?(_decoded), do: false

  defp check_manifest(document) do
    case Manifest.parse(document) do
      {:ok, %{manifest: manifest, authority: authority} = parsed} ->
        {:ok,
         {:manifest,
          %{
            version: manifest.schema,
            application: manifest.application,
            kind: Manifest.kind(manifest),
            digest: parsed.digest,
            authority_digest: parsed.authority_digest,
            # The authority form's lists are sorted, and hold v1's and v2's alike.
            capabilities:
              Enum.map(authority["capabilities"], &%{name: &1["name"], label: &1["label"]}),
            roles:
              Enum.map(
                authority["roles"],
                &%{name: &1["name"], label: &1["label"], capabilities: &1["capabilities"]}
              ),
            runtime: Map.get(manifest, :runtime)
          }}}

      {:error, reasons} ->
        {:error, Enum.map(reasons, &%{path: "", line: nil, message: &1})}
    end
  end

  @doc """
  Submits a manifest (D-32).

  Returns the version, with its application, and whether it is new. A document whose digest the
  application already has creates nothing, and returns the version that has it.
  """
  @spec submit_manifest(Scope.t() | nil, binary()) ::
          {:ok, ManifestVersion.t(), :created | :known}
          | {:error, :forbidden}
          | {:error, [String.t()]}
  def submit_manifest(scope, document) do
    with :ok <- registers_anywhere(scope),
         {:ok, parsed} <- parse(scope, document),
         do: decide_submission(scope, parsed)
  end

  @doc """
  Submits a file the console's upload takes (D-175): an application manifest, as
  `submit_manifest/2` does, or the `ehos.yaml` of a utility service, from which EHOS writes the
  manifest (`EhosYaml.service_manifest/1`) and submits it. A file is a
  manifest as `check_document/1` tells one. An `ehos.yaml` refused, or an application's, is
  refused with its reasons and recorded, as a manifest refused is.
  """
  @spec submit_file(Scope.t() | nil, binary()) ::
          {:ok, ManifestVersion.t(), :created | :known}
          | {:error, :forbidden}
          | {:error, [String.t()]}
  def submit_file(scope, document) do
    # D-50: refused before the file is read, even to tell what it is.
    with :ok <- registers_anywhere(scope), do: submit_read(scope, document)
  end

  defp submit_read(scope, document) do
    with {:ok, manifest} <- manifest_of(scope, document),
         {:ok, parsed} <- parse(scope, manifest),
         do: decide_submission(scope, parsed)
  end

  defp manifest_of(scope, document) do
    if manifest?(document), do: {:ok, document}, else: written(scope, document)
  end

  defp written(scope, document) do
    with {:error, reasons} <- EhosYaml.service_manifest(document) do
      _ = Audit.refused(scope, "manifest.submit", reasons, capability: @register)
      {:error, reasons}
    end
  end

  # D-50: someone who may register no application is refused before the document is read, so
  # none of it is parsed or reaches the record. Where exactly the capability is needed depends on
  # the document: the whole platform or the application, never one environment of it.
  defp registers_anywhere(scope) do
    scopes = Authority.scopes(scope && scope.person, @register)

    if Enum.any?(scopes, &(&1 == :platform or match?({:application, _}, &1))) do
      :ok
    else
      _ = Audit.refused(scope, "manifest.submit", :forbidden, capability: @register)
      {:error, :forbidden}
    end
  end

  # Parsed before the decision's transaction opens: a document of up to 1 MiB takes a while to
  # validate, and anyone with a credential can send one, so it must not hold a connection. A
  # refused document is recorded as `Audit.decide/4` would record it.
  defp parse(scope, document) do
    with {:error, reasons} <- Manifest.parse(document) do
      _ = Audit.refused(scope, "manifest.submit", reasons, capability: @register)
      {:error, reasons}
    end
  end

  defp decide_submission(scope, parsed) do
    decided =
      Audit.decide(scope, "manifest.submit", [capability: @register], fn ->
        submit_parsed(scope, parsed)
      end)

    case decided do
      {:ok, {version, outcome}} -> {:ok, version, outcome}
      {:error, _reason} = refused -> refused
    end
  end

  # A refusal names the application it was for, as a submission does.
  defp submit_parsed(scope, parsed) do
    name = parsed.manifest.application
    register_scope = register_scope(name)
    about = [scope: register_scope, details: %{"application" => name}]

    with :ok <- authorize(scope, register_scope),
         {:ok, {version, outcome}} <- record(scope.person, name, parsed) do
      {:ok, {version, outcome},
       scope: {:application, version.application_id},
       details: %{"application" => name, "digest" => version.digest, "outcome" => outcome}}
    else
      {:error, reason} -> {:error, reason, about}
    end
  end

  defp register_scope(name) do
    case get_application_by_name(name) do
      nil -> :platform
      application -> {:application, application.id}
    end
  end

  # The same document submitted twice at once inserts one row: the second insert does nothing, and
  # both return the row that is there. It is new when its id is the one this call generated.
  # D-175: the application is created with the manifest's kind, and a manifest of the other kind
  # is refused, whichever of two first submissions of one name created it.
  defp record(person, name, parsed) do
    application = get_or_create_application(name, Manifest.kind(parsed.manifest))

    with :ok <- same_kind(application, parsed), do: {:ok, record_in(person, application, parsed)}
  end

  defp record_in(person, application, %{digest: digest, canonical: canonical} = parsed) do
    candidate =
      Repo.insert!(
        %ManifestVersion{
          id: Ecto.UUID.generate(),
          application_id: application.id,
          digest: digest,
          authority_digest: parsed.authority_digest,
          canonical: canonical,
          submitted_by_id: person.id
        },
        on_conflict: :nothing,
        conflict_target: [:application_id, :digest]
      )

    version =
      ManifestVersion
      |> Repo.get_by!(application_id: application.id, digest: digest)
      |> with_authority_digest(parsed.authority_digest)
      |> Map.put(:application, application)

    {version, if(version.id == candidate.id, do: :created, else: :known)}
  end

  @doc """
  Whether `parsed`, a valid manifest, is of the kind `application` was registered as (D-175): `:ok`
  for a name EHOS does not know yet, which the manifest would register as its own kind, or a
  refusal of the manifest, whose reason says both kinds. A registered workload never changes its
  kind, so a manifest of the other kind is refused wherever one is taken.
  """
  @spec same_kind(Application.t() | nil, Manifest.parsed()) :: :ok | {:error, [String.t()]}
  def same_kind(nil, _parsed), do: :ok

  def same_kind(%Application{kind: kind} = application, parsed) do
    case Manifest.kind(parsed.manifest) do
      ^kind ->
        :ok

      other ->
        {:error,
         [
           "kind: #{application.name} is registered as #{kind_name(kind)}, and the manifest " <>
             "is #{kind_name(other)}'s. A registered name never changes its kind"
         ]}
    end
  end

  defp kind_name(:application), do: "an application"
  defp kind_name(:service), do: "a utility service"

  # D-76: a version stored by a governance plane on older rules, during a rollout after the migration
  # recomputed the column, is given the digest of the rules in force when it is submitted again, so
  # what a deployment of it records and the console shows agree with what was decided.
  defp with_authority_digest(%ManifestVersion{authority_digest: digest} = version, digest),
    do: version

  defp with_authority_digest(version, digest) do
    {1, _} =
      Repo.update_all(from(v in ManifestVersion, where: v.id == ^version.id),
        set: [authority_digest: digest]
      )

    %{version | authority_digest: digest}
  end

  # Two first submissions of one name may race: the unique index keeps one row, and both use it.
  defp get_or_create_application(name, kind) do
    Repo.insert!(%Application{name: name, kind: kind},
      on_conflict: :nothing,
      conflict_target: :name
    )

    Repo.get_by!(Application, name: name)
  end

  # D-32: what putting a version in force changes is recorded with it, a role's growth included, and
  # what a diff of names cannot see: a capability's label, kind or principals, or a role's label,
  # changed under the same name (#185).
  defp activation_details(current, version) do
    from = current && ManifestVersion.authority(current)
    to = ManifestVersion.authority(version)
    authority_digest = Manifest.authority_digest(to)

    %{
      "replaced" => current && current.digest,
      "authority" => change(from, authority_digest),
      "authority_digest" => authority_digest,
      "diff" => json_diff(diff(from, to)),
      "redescribed" => recordable_redescribed(redescribed(from, to))
    }
  end

  # As JSON holds it: string keys, a kind as its name, and of each change only what changed, so a
  # row keeps no label that stayed as it was.
  defp recordable_redescribed(changes) do
    for %{name: name, from: from, to: to} <- changes do
      changed = for {key, value} <- from, to[key] != value, do: key

      %{
        "name" => name,
        "from" => recordable_description(Map.take(from, changed)),
        "to" => recordable_description(Map.take(to, changed))
      }
    end
  end

  defp recordable_description(description),
    do:
      Map.new(description, fn {key, value} -> {Atom.to_string(key), recordable_value(value)} end)

  defp recordable_value(value) when is_atom(value), do: Atom.to_string(value)
  defp recordable_value(value), do: value

  @doc """
  Keeps a parsed manifest as a version of its application, which is created when EHOS does not
  know it yet, and returns the version, with its application. A document whose digest the
  application has already returns that version.

  For a decision that has authorized it, inside that decision's transaction: a deployment keeps
  the manifest it deploys (D-52). It checks no capability and records nothing itself. A name EHOS
  did not know when the decision checked its kind may have been registered meanwhile, as the
  other kind, by a submission that no lock of the decision holds back: the manifest is then
  refused as `same_kind/2` refuses it (D-175).
  """
  @spec record_version(Scope.t(), Manifest.parsed()) ::
          {:ok, ManifestVersion.t()} | {:error, [String.t()]}
  def record_version(%Scope{} = scope, parsed) do
    # D-110: a pipeline's deployment records it as the person it acts for.
    %Person{} = person = Scope.acting_person(scope)

    with {:ok, {version, _outcome}} <- record(person, parsed.manifest.application, parsed),
         do: {:ok, version}
  end

  @doc """
  Puts `version` in force in `environment`, and returns what the decision records of it, under
  the key `activation`: the version it replaced, whether the authority changed, and the difference.
  `{:error, :not_found}` when the environment is removed. D-226: and keeps since when each grant of
  its subscriptions is in force (`grants_in_force/1`).

  For a decision that has authorized it, inside that decision's transaction: a deployment whose
  authority digest is the one in force needs `ehos.application.deploy` only, and one that changes
  it `ehos.application.register` as well, which the deployment checks (D-52). It checks no
  capability and records nothing itself.
  """
  @spec put_version_in_force(Scope.t(), ManifestVersion.t(), Environment.t()) ::
          {:ok, map()} | {:error, :not_found}
  def put_version_in_force(%Scope{} = scope, %ManifestVersion{} = version, %Environment{} = env) do
    %Person{} = person = Scope.acting_person(scope)
    # Serialised per application, and never past a removal (D-58).
    %Application{} = lock_application(version.application_id)

    case Ehos.Environments.lock_current(env.id) do
      %Environment{} ->
        current = in_force(version.application_id, env.id)
        details = activation_details(current, version)
        in_force = put_in_force(person, version, env)
        :ok = grants_timed(in_force, current, version)
        {:ok, details}

      nil ->
        {:error, :not_found}
    end
  end

  @doc """
  Since when each grant of a subscription is in force (D-226), for each of `pairs`, an application's
  and an environment's ids: by pair, each engine consumer that its version in force subscribes with,
  as `{event, engine_consumer}`, to the time. A pair without a version in force, or whose version
  subscribes to nothing, has none. D-228: a revoked grant is not in force; nor is a time that a
  change of the version may have broken, which `grants_current/2` replaces when the object is
  written.
  """
  @spec grants_in_force([{Ecto.UUID.t(), Ecto.UUID.t()}]) ::
          %{{Ecto.UUID.t(), Ecto.UUID.t()} => %{{String.t(), String.t()} => DateTime.t()}}
  def grants_in_force([]), do: %{}

  def grants_in_force(pairs) do
    wanted = MapSet.new(pairs)
    applications = pairs |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    environments = pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    # D-228: a time whose count differs is left out, so that the poller finds the object differs,
    # and its writer decides it again (`grants_current/2`).
    Repo.all(
      from [g, f] in grants_held(),
        where: g.application_id in ^applications and g.environment_id in ^environments,
        select: {{g.application_id, g.environment_id}, {g.event, g.engine_consumer}, g.since}
    )
    |> Enum.filter(fn {pair, _grant, _since} -> MapSet.member?(wanted, pair) end)
    |> Enum.reduce(%{}, fn {pair, grant, since}, grants ->
      Map.update(grants, pair, %{grant => since}, &Map.put(&1, grant, since))
    end)
  end

  @doc """
  Which of `pairs`, an application's and an environment's ids, have a grant whose count differs
  from its version in force's (D-228): its time, which `grants_in_force/1` leaves out, waits for
  the writer of the object to decide it again.
  """
  @spec stale_grants([{Ecto.UUID.t(), Ecto.UUID.t()}]) :: MapSet.t({Ecto.UUID.t(), Ecto.UUID.t()})
  def stale_grants([]), do: MapSet.new()

  def stale_grants(pairs) do
    wanted = MapSet.new(pairs)
    applications = pairs |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    environments = pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    Repo.all(
      from g in SubscriptionGrant,
        join: f in VersionInForce,
        on: f.id == g.version_in_force_id,
        where:
          g.application_id in ^applications and g.environment_id in ^environments and
            g.writes != f.writes,
        distinct: true,
        select: {g.application_id, g.environment_id}
    )
    |> MapSet.new()
    |> MapSet.intersection(wanted)
  end

  @doc """
  `grants_in_force/1` for one application and environment, as the object written there carries
  them (D-228, item 3). A grant whose count differs from its version in force's, as after a write
  by a governance plane that does not know the count, is decided again from what that version
  subscribes with, under the application's lock: one it subscribes with takes a new time, later
  than its last, and one it does not is marked revoked. For the writer of the object, inside its
  transaction, with the object's lock taken: the application's row comes after it, as a deployment
  takes them, and is held until the transaction ends, a rare case.
  """
  @spec grants_current(Ecto.UUID.t(), Ecto.UUID.t()) :: %{
          {String.t(), String.t()} => DateTime.t()
        }
  def grants_current(application_id, environment_id) do
    held = held_grants(application_id, environment_id)

    if Enum.any?(held, &stale?/1) do
      _locked = lock_application(application_id)
      granted = subscribed(in_force(application_id, environment_id))
      now = DateTime.utc_now()

      application_id
      |> held_grants(environment_id)
      |> Enum.flat_map(&decided(&1, granted, now))
      |> granted_times()
    else
      held |> Enum.reject(fn {grant, _in_force} -> grant.revoked end) |> granted_times()
    end
  end

  # D-228: the rows of grants in force, those not revoked whose count is their version in force's.
  defp grants_held do
    from g in SubscriptionGrant,
      join: f in VersionInForce,
      on: f.id == g.version_in_force_id,
      where: not g.revoked and g.writes == f.writes
  end

  defp held_grants(application_id, environment_id) do
    Repo.all(
      from g in SubscriptionGrant,
        join: f in VersionInForce,
        on: f.id == g.version_in_force_id,
        where: g.application_id == ^application_id and g.environment_id == ^environment_id,
        select: {g, f}
    )
  end

  defp stale?({grant, in_force}), do: grant.writes != in_force.writes

  # A grant whose count holds stays as it is. A stale one the version subscribes with takes a new
  # time, also one marked revoked that an older governance plane gave again; one it does not is
  # revoked, with its last time. A row a removal of the environment deleted since the read, which
  # takes no lock this holds, is gone.
  defp decided({grant, in_force} = held, granted, now) do
    cond do
      not stale?(held) ->
        if grant.revoked, do: [], else: [held]

      {grant.event, grant.engine_consumer} in granted ->
        since = later_than(grant, now)

        if updated(grant,
             since: since,
             revoked: false,
             writes: in_force.writes,
             manifest_version_id: in_force.manifest_version_id
           ),
           do: [{%{grant | since: since}, in_force}],
           else: []

      true ->
        _updated = updated(grant, revoked: true, writes: in_force.writes)
        []
    end
  end

  defp updated(grant, changes) do
    {count, _} =
      Repo.update_all(from(g in SubscriptionGrant, where: g.id == ^grant.id), set: changes)

    count == 1
  end

  defp granted_times(held),
    do:
      Map.new(held, fn {grant, _in_force} ->
        {{grant.event, grant.engine_consumer}, grant.since}
      end)

  @doc """
  Deletes the versions in force of `application_ids` in `environment`, for a decision that has
  withdrawn their deployments there: a preview's copies of utility services its template no longer
  gives (D-188, rule 3). It checks no capability and records nothing itself.
  """
  @spec drop_in_force([Ecto.UUID.t()], Environment.t()) :: :ok
  def drop_in_force([], _environment), do: :ok

  def drop_in_force(application_ids, %Environment{id: environment_id}) do
    {_count, _} =
      Repo.delete_all(
        from f in VersionInForce,
          where: f.application_id in ^application_ids and f.environment_id == ^environment_id
      )

    :ok
  end

  @doc """
  Whether putting in force a version whose authority digest is `authority_digest`, where
  `current` is, changes anyone's authority (D-52): `"unchanged"` when `current` has that authority
  digest, `"changed"` otherwise, and when nothing is in force. `current`'s digest is computed from
  its stored document, not read from its row's `authority_digest`, which a governance plane on
  older rules may have written during a rollout (D-76).
  """
  @spec authority_change(ManifestVersion.t() | nil, String.t()) :: String.t()
  def authority_change(current, authority_digest),
    do: change(current && ManifestVersion.authority(current), authority_digest)

  # The same, from the authority form of the version in force, when the caller has it already.
  defp change(nil, _authority_digest), do: "changed"

  defp change(from, authority_digest),
    do: if(Manifest.authority_digest(from) == authority_digest, do: "unchanged", else: "changed")

  @doc """
  A diff (`diff/2`) as JSON holds it, in an audit row and in the API: the pairs of a role and the
  names that change become an object, an empty one when there are none, so each key has one type.
  `capabilities_opened` is left out when it names none, as it is of every diff made before D-214.
  """
  @spec json_diff(map()) :: map()
  def json_diff(diff) do
    diff
    |> Map.update!(:roles_grown, &Map.new/1)
    |> Map.update!(:roles_shrunk, &Map.new/1)
    |> Map.update!(:grants_widened, &Map.new/1)
    |> Map.update!(:grants_narrowed, &Map.new/1)
    |> Map.reject(fn {key, value} -> key == :capabilities_opened and value == [] end)
  end

  # D-228: a grant the new version keeps keeps its time while its row's count is the count of the
  # version in force before this write: the count the write returns, less one if it changed the
  # version. Another count means another writer, as an older governance plane, changed the version
  # in between. A grant given again, or after such a write, takes a new time, later than its last.
  # One the version drops is marked revoked, and keeps its last time.
  defp grants_timed(%VersionInForce{} = in_force, previous, %ManifestVersion{} = version) do
    held =
      Repo.all(
        from g in SubscriptionGrant,
          where:
            g.application_id == ^in_force.application_id and
              g.environment_id == ^in_force.environment_id
      )

    granted = subscribed(version)
    now = DateTime.utc_now()

    before =
      if previous && previous.id != version.id,
        do: in_force.writes - 1,
        else: in_force.writes

    # Each one the version does not subscribe with takes this write's count too, revoked earlier
    # or now, so that only another writer's change makes a row stale.
    gone = for grant <- held, {grant.event, grant.engine_consumer} not in granted, do: grant.id

    {_count, _} =
      Repo.update_all(from(g in SubscriptionGrant, where: g.id in ^gone),
        set: [revoked: true, writes: in_force.writes]
      )

    by_grant = Map.new(held, &{{&1.event, &1.engine_consumer}, &1})

    rows =
      for {event, engine_consumer} = grant <- granted do
        held = by_grant[grant]

        %{
          id: Ecto.UUID.generate(),
          version_in_force_id: in_force.id,
          application_id: in_force.application_id,
          environment_id: in_force.environment_id,
          event: event,
          engine_consumer: engine_consumer,
          since: held_since(held, before) || later_than(held, now),
          manifest_version_id: version.id,
          writes: in_force.writes,
          revoked: false
        }
      end

    {_count, _} =
      Repo.insert_all(SubscriptionGrant, rows,
        on_conflict:
          {:replace, [:version_in_force_id, :since, :manifest_version_id, :writes, :revoked]},
        conflict_target: [:application_id, :environment_id, :event, :engine_consumer]
      )

    :ok
  end

  defp held_since(%SubscriptionGrant{revoked: false, writes: writes, since: since}, writes),
    do: since

  defp held_since(_held, _before), do: nil

  # D-228: a new time is the later of now and one second after the grant's last, so that the
  # operator, which reads whole seconds rounded up, tells it from the last.
  defp later_than(nil, now), do: now

  defp later_than(%SubscriptionGrant{since: last}, now),
    do: Enum.max([now, DateTime.add(last, 1)], DateTime)

  # The engine consumers of each event the version subscribes to, as its canonical form holds them.
  defp subscribed(nil), do: []

  defp subscribed(version) do
    subscriptions = get_in(ManifestVersion.document(version), ["needs", "subscribes"]) || []

    for %{"name" => event, "consumers" => consumers} <- subscriptions,
        engine_consumer <- consumers,
        uniq: true,
        do: {event, engine_consumer}
  end

  defp put_in_force(person, version, environment) do
    Repo.insert!(
      %VersionInForce{
        application_id: version.application_id,
        environment_id: environment.id,
        manifest_version_id: version.id,
        activated_by_id: person.id,
        activated_at: DateTime.utc_now(:second)
      },
      on_conflict: {:replace, [:manifest_version_id, :activated_by_id, :activated_at]},
      conflict_target: [:application_id, :environment_id],
      returning: true
    )
  end

  @doc """
  Whether a binding at `scope` reaches into the application: the platform, the application, or
  one of its environments.
  """
  @spec within_application?(Authority.scope(), Ecto.UUID.t()) :: boolean()
  def within_application?(:platform, _application_id), do: true
  def within_application?({:application, application_id}, application_id), do: true

  def within_application?({:application, application_id, _environment_id}, application_id),
    do: true

  def within_application?(_scope, _application_id), do: false

  # D-98, #647: another application's ephemeral environment is refused, and recorded with what was
  # given: only its own application's versions are reviewed there.
  defp its_own_for_review(scope, application, environment, given) do
    if Ehos.Environments.of_application?(environment, application.id) do
      :ok
    else
      _ =
        Audit.refused(scope, "manifest.review", :not_its_environment,
          capability: @register,
          scope: {:application, application.id, environment.id},
          details: cut(given)
        )

      {:error, :not_its_environment}
    end
  end

  defp preview(application, version, environment) do
    in_force = version_in_force(application, environment)
    from = in_force && ManifestVersion.authority(in_force)
    to = ManifestVersion.authority(version)
    diff = diff(from, to)

    %{
      version: version,
      environment: environment,
      in_force: in_force,
      authority: change(from, Manifest.authority_digest(to)),
      diff: diff,
      described: described_diff(from, to)
    }
  end

  ## Through EHOS's API

  @doc """
  What one of the application's versions changes against the version in force in an environment
  now, for someone who holds `ehos.application.register` for the application in that environment,
  each named as EHOS's API names them: the application by its name, the version by its digest, the
  environment by its name. Only a deployment puts the version in force (D-154).

  Someone who may not review there is refused, and recorded as a refused `manifest.review` with
  what they gave (D-46), before the version is looked up: in that environment, or for the whole
  application when no environment has that name, so the answer does not tell them which names
  exist. Only someone allowed is told `:not_found`, which is not recorded; a review allowed
  changes nothing and is not recorded either. Another application's ephemeral environment is
  `:not_its_environment`, recorded (D-98, #647). An unknown application is told as `named/2`
  tells it.
  """
  @spec review_named(Scope.t() | nil, String.t(), String.t(), String.t()) ::
          {:ok,
           %{
             version: ManifestVersion.t(),
             environment: Environment.t(),
             in_force: ManifestVersion.t() | nil,
             authority: String.t(),
             diff: map(),
             described: described_diff()
           }}
          | {:error, :forbidden | :not_found | :no_application | :not_its_environment}
  def review_named(scope, name, digest, environment_name)
      when is_binary(name) and is_binary(digest) and is_binary(environment_name) do
    given = %{"application" => name, "digest" => digest, "environment" => environment_name}

    with {:ok, application} <- named_for(scope, name, given),
         environment = Ehos.Environments.get_environment_by_name(environment_name),
         :ok <- may_review(scope, application, environment, given),
         {:ok, environment} <- found(environment),
         :ok <- its_own_for_review(scope, application, environment, given),
         {:ok, version} <- found(get_version_by_digest(application, digest)) do
      {:ok, preview(application, version, environment)}
    end
  end

  defp found(nil), do: {:error, :not_found}
  defp found(found), do: {:ok, found}

  @doc """
  The application named `name`, for `scope` about to read it. As the application's page tells it,
  only someone who holds `ehos.application.register` at the whole platform, and so could see every
  application, learns that a name names none (`:no_application`); anyone else is `:forbidden`.
  It does not authorize: `{:ok, application}` says only that the name names one, so the caller
  asks whether `scope` may read it. Nothing is recorded: the caller records its own refusal.
  """
  @spec named(Scope.t() | nil, String.t()) ::
          {:ok, Application.t()} | {:error, :forbidden | :no_application}
  def named(scope, name) do
    case get_application_by_name(name) do
      %Application{} = application ->
        {:ok, application}

      nil ->
        if authorize(scope, :platform) == :ok,
          do: {:error, :no_application},
          else: {:error, :forbidden}
    end
  end

  defp named_for(scope, name, given) do
    with {:error, :forbidden} = refused <- named(scope, name) do
      _ =
        Audit.refused(scope, "manifest.review", :forbidden,
          capability: @register,
          details: cut(given)
        )

      refused
    end
  end

  # Where a review is decided: the environment, or the whole application when no
  # environment has that name, which is then not found.
  defp may_review(scope, application, environment, given) do
    at =
      if environment,
        do: {:application, application.id, environment.id},
        else: {:application, application.id}

    with {:error, :forbidden} = refused <- authorize(scope, at) do
      _ =
        Audit.refused(scope, "manifest.review", :forbidden,
          capability: @register,
          scope: at,
          details: cut(given)
        )

      refused
    end
  end

  # What a caller gave, as the record keeps it (D-46): each value cut as `Audit.given/1` cuts it,
  # but a digest in its form whole, 71 characters, so the row names the version it was about.
  defp cut(given), do: Map.new(given, fn {key, value} -> {key, kept(key, value)} end)

  defp kept("digest", digest) when is_binary(digest),
    do: if(digest =~ ~r/\Asha256:[0-9a-f]{64}\z/, do: digest, else: Audit.given(digest))

  defp kept(_key, value), do: Audit.given(value)

  defp authorize(scope, authority_scope) do
    if Authority.allowed?(scope && scope.person, @register, authority_scope),
      do: :ok,
      else: {:error, :forbidden}
  end

  @doc """
  Lists every application, in the order of its name, for someone who holds
  `ehos.application.register` at the whole platform.
  """
  @spec list_applications(Scope.t() | nil) :: {:ok, [Application.t()]} | {:error, :forbidden}
  def list_applications(scope) do
    with :ok <- authorize(scope, :platform) do
      {:ok, Repo.all(from a in Application, order_by: a.name)}
    end
  end

  @doc """
  The applications `scope`'s person may make ephemeral environments for, in the order of their
  names: every application for one holding `ehos.application.deploy` on the whole platform, else
  those they hold it on (D-98). A binding to one application in one environment makes none.
  """
  @spec ephemeral_applications(Scope.t() | nil) :: [Application.t()]
  def ephemeral_applications(%Scope{person: %{} = person}) do
    held = Authority.scopes(person, @deploy)

    query =
      if :platform in held do
        from(a in Application)
      else
        ids = for {:application, id} <- held, do: id
        from(a in Application, where: a.id in ^ids)
      end

    Repo.all(from a in query, order_by: a.name)
  end

  def ephemeral_applications(_scope), do: []

  @doc """
  Locks the application's row, by its id or its name, until the transaction ends, and returns it,
  or nil when there is none, as for a name no application can have (`name?/1`): submissions and
  deployments of one application take it, so what is in force cannot change between their checks
  and their writes (D-32, D-52).

  The lock is `FOR NO KEY UPDATE`, which the check of a foreign key does not wait for: another
  transaction may still insert a version or an audit row naming the application while it is held.
  `FOR UPDATE` would make such an insert wait for the lock, while the holder waited for the row
  being inserted, a deadlock.
  """
  @spec lock_application(Ecto.UUID.t() | {:name, String.t()}) :: Application.t() | nil
  def lock_application({:name, name}) do
    if name?(name),
      do: Repo.one(from a in Application, where: a.name == ^name, lock: "FOR NO KEY UPDATE")
  end

  def lock_application(id),
    do: Repo.one(from a in Application, where: a.id == ^id, lock: "FOR NO KEY UPDATE")

  @doc """
  Locks the application's row against `lock_application/1` until the transaction ends, so nothing
  in force for it changes while the holder reads it, and returns whether there is one. Readers
  share it, and a deployment of the application waits for them (D-214).
  """
  @spec share_application(Ecto.UUID.t()) :: boolean()
  def share_application(id),
    do: Repo.exists?(from a in Application, where: a.id == ^id, lock: "FOR SHARE")

  @doc """
  What a person named for an application, as a record of a decision keeps it: the application's
  name when `given` is an application's id, which a console or API looked up from the name the
  person sent, and `given` as it came otherwise. A refusal then reads the same whether the name
  is an application's or none, so the person's own record does not tell which (#1689).
  """
  @spec as_named(term()) :: term()
  def as_named(given) when is_binary(given) and byte_size(given) == 36 do
    with {:ok, id} <- Ecto.UUID.cast(given),
         %Application{name: name} <- Repo.get(Application, id) do
      name
    else
      _none -> given
    end
  end

  def as_named(given), do: given

  @doc """
  Whether `name` is one an application can have (D-38, D-48): a DNS label of at most 63
  characters that starts with a letter. It is `Ehos.Cluster.application_name?/1`, the rule the
  operator checks too, which may not call into this module.

  A lookup by name asks this first, so a name from a URL or an event that no application can have,
  a NUL among its bytes, finds nothing rather than reaching PostgreSQL, which refuses it.

      iex> Ehos.Applications.name?("ledger")
      true
      iex> Ehos.Applications.name?("-ledger")
      false
  """
  @spec name?(term()) :: boolean()
  defdelegate name?(name), to: Ehos.Cluster, as: :application_name?

  @doc """
  The name of every application, of either kind, in order. It asks nothing of who calls it: a
  caller shows them only to someone who may see every application, such as a reader of the audit
  record at the whole platform.
  """
  @spec names() :: [String.t()]
  def names, do: Repo.all(from a in Application, order_by: a.name, select: a.name)

  @doc "The applications with the ids `ids`, of either kind, in no particular order."
  @spec get_applications([Ecto.UUID.t()]) :: [Application.t()]
  def get_applications(ids) when is_list(ids),
    do: Repo.all(from a in Application, where: a.id in ^ids)

  @doc "The utility services named in `names` (D-175); a name that is none, or an application's, gives none."
  @spec get_services_by_name([String.t()]) :: [Application.t()]
  def get_services_by_name(names) when is_list(names),
    do: Repo.all(from a in Application, where: a.name in ^names and a.kind == :service)

  @doc "Gets the application with this name, or nil, as for any name no application can have."
  @spec get_application_by_name(String.t()) :: Application.t() | nil
  def get_application_by_name(name) when is_binary(name) do
    if name?(name), do: Repo.get_by(Application, name: name)
  end

  @doc "The application's versions, newest first."
  @spec list_versions(Application.t()) :: [ManifestVersion.t()]
  def list_versions(%Application{id: id}) do
    Repo.all(
      from v in ManifestVersion,
        where: v.application_id == ^id,
        order_by: [desc: v.inserted_at, desc: v.id]
    )
  end

  @doc "The application's newest version, or nil when it has none."
  @spec latest_version(Application.t()) :: ManifestVersion.t() | nil
  def latest_version(%Application{id: id}) do
    Repo.one(
      from v in ManifestVersion,
        where: v.application_id == ^id,
        order_by: [desc: v.inserted_at, desc: v.id],
        limit: 1
    )
  end

  @doc "Gets one of the application's versions by id, or nil when it is not the application's."
  @spec get_version(Application.t(), term()) :: ManifestVersion.t() | nil
  def get_version(%Application{id: application_id}, id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.get_by(ManifestVersion, id: id, application_id: application_id)
      :error -> nil
    end
  end

  @doc "Gets the application's version with this digest, or nil."
  @spec get_version_by_digest(Application.t(), String.t()) :: ManifestVersion.t() | nil
  def get_version_by_digest(%Application{id: application_id}, digest) when is_binary(digest),
    do: Repo.get_by(ManifestVersion, application_id: application_id, digest: digest)

  @doc "The version of the application in force in `environment`, or nil."
  @spec version_in_force(Application.t(), Environment.t()) :: ManifestVersion.t() | nil
  def version_in_force(%Application{id: application_id}, %Environment{id: environment_id}),
    do: in_force(application_id, environment_id)

  defp in_force(application_id, environment_id) do
    Repo.one(
      from f in VersionInForce,
        join: v in assoc(f, :manifest_version),
        where: f.application_id == ^application_id and f.environment_id == ^environment_id,
        select: v
    )
  end

  @doc """
  The roles of the version in force for the application in the environment, each with its
  capabilities, or nil when no version is in force there. A role binding means what this says
  (D-32).
  """
  @spec roles_in_force(Ecto.UUID.t(), Ecto.UUID.t()) :: %{String.t() => [String.t()]} | nil
  def roles_in_force(application_id, environment_id) do
    case in_force_authority(application_id, environment_id) do
      nil -> nil
      authority -> roles(authority)
    end
  end

  @doc """
  The authority form of the version in force for the application in the environment, or nil when
  none is: one read, from which what a role grants and how it is described both come, so the two
  cannot be of different versions (#184).
  """
  @spec in_force_authority(Ecto.UUID.t(), Ecto.UUID.t()) :: map() | nil
  def in_force_authority(application_id, environment_id) do
    case in_force(application_id, environment_id) do
      nil -> nil
      version -> ManifestVersion.authority(version)
    end
  end

  @doc """
  The roles of a version, or of a manifest's canonical form or authority form of any version, each
  with its capabilities.
  """
  @spec roles(ManifestVersion.t() | map()) :: %{String.t() => [String.t()]}
  def roles(%ManifestVersion{} = version), do: version |> ManifestVersion.authority() |> roles()
  def roles(%{} = document), do: document |> authority() |> roles_of()

  defp roles_of(authority), do: Map.new(authority["roles"], &{&1["name"], &1["capabilities"]})

  @typedoc """
  A capability as the console shows it to whoever binds a role that holds it: the manifest's
  `label` for that person (docs/manifest.md), and whether it is a command, a query or a recording
  (D-73). A v1 declares commands only.
  """
  @type described :: %{
          name: String.t(),
          label: String.t(),
          kind: :command | :query | :record,
          principals: [String.t()]
        }

  @doc """
  The capabilities of a version, or of a manifest's canonical form or authority form of any
  version, by name, each described.
  """
  @spec capabilities(ManifestVersion.t() | map() | nil) :: %{String.t() => described()}
  def capabilities(nil), do: %{}

  def capabilities(%ManifestVersion{} = version),
    do: version |> ManifestVersion.authority() |> capabilities()

  def capabilities(%{} = document) do
    Map.new(authority(document)["capabilities"], fn capability ->
      {capability["name"],
       %{
         name: capability["name"],
         label: capability["label"],
         kind: kind(capability),
         principals: Enum.sort(capability["principals"] || [])
       }}
    end)
  end

  defp kind(%{"query" => _query}), do: :query
  defp kind(%{"record" => _record}), do: :record
  defp kind(%{} = _command), do: :command

  @typedoc "A role as the console shows it: its label, and each capability it grants, described."
  @type described_role :: %{
          name: String.t(),
          label: String.t(),
          capabilities: [described()],
          may_grant: [String.t()]
        }

  @doc """
  For each application × environment in `pairs`, the roles of the version in force there, in the
  order of their names, each with its label and its capabilities described: what binding one of
  them grants (D-32). A pair where no version is in force is left out. Two queries for all of
  them, whatever their number, and each version read and described once, however many
  environments it is in force in (#183).
  """
  @spec described_roles_in_force([{Ecto.UUID.t(), Ecto.UUID.t()}]) ::
          %{{Ecto.UUID.t(), Ecto.UUID.t()} => [described_role()]}
  def described_roles_in_force([]), do: %{}

  def described_roles_in_force(pairs) when is_list(pairs),
    do: pairs |> versions_in_force() |> each_once(&described_roles/1)

  @doc """
  For each application × environment in `pairs`, the roles of the version in force there, each
  with its capabilities, as `roles_in_force/2` says them: what a binding there grants (D-32). A
  pair where no version is in force is left out. Two queries for all of them, and each version
  read once, however many environments it is in force in (#329).
  """
  @spec roles_in_force([{Ecto.UUID.t(), Ecto.UUID.t()}]) ::
          %{{Ecto.UUID.t(), Ecto.UUID.t()} => %{String.t() => [String.t()]}}
  def roles_in_force([]), do: %{}

  def roles_in_force(pairs) when is_list(pairs),
    do: pairs |> versions_in_force() |> each_once(&roles/1)

  @doc """
  The hosts outside the installation that the version in force for each application × environment
  pair lets its workload reach (D-135), each `host:port` as `egress/1` says it; a pair with no
  version in force is not in the map. A utility service's hosts are what its callers reach through
  it (D-175).
  """
  @spec egress_in_force([{Ecto.UUID.t(), Ecto.UUID.t()}]) ::
          %{{Ecto.UUID.t(), Ecto.UUID.t()} => [String.t()]}
  def egress_in_force([]), do: %{}

  # A version never changes, so its hosts are read from its manifest once on a node (#1620): the
  # poller asks for them each pass.
  def egress_in_force(pairs) when is_list(pairs) do
    in_force = version_ids_in_force(pairs)

    hosts =
      VersionsKept.kept(:hosts, in_force |> Map.values() |> Enum.uniq(), &egress_of_versions/1)

    Map.new(in_force, fn {pair, version_id} -> {pair, Map.fetch!(hosts, version_id)} end)
  end

  @typedoc "The integration events of the version in force for one application, in `events_in_force/2`."
  @type events_in_force :: %{
          application_id: Ecto.UUID.t(),
          application: String.t(),
          publishes: [described_publication()],
          subscribes: [String.t()]
        }

  @doc "The applications with a version in force in the environment `environment_id`, by id."
  @spec applications_in_force(Ecto.UUID.t()) :: [Ecto.UUID.t()]
  def applications_in_force(environment_id),
    do:
      Repo.all(
        from f in VersionInForce,
          where: f.environment_id == ^environment_id,
          select: f.application_id
      )

  @doc """
  For each of the applications `application_ids` with a version in force in the environment
  `environment_id`, the integration events that version publishes, as `t:described_publication/0`,
  and the names of those of other applications it subscribes to (D-41), from its authority form:
  what is granted there. An application whose version names neither is left out. By the
  application's name. Only those applications' versions are read, each decoded once on a node
  (`Ehos.Applications.VersionsKept`).
  """
  @spec events_in_force(Ecto.UUID.t(), [Ecto.UUID.t()]) :: [events_in_force()]
  def events_in_force(_environment_id, []), do: []

  def events_in_force(environment_id, application_ids) do
    environment_id
    |> events_of_in_force(dynamic([f], f.application_id in ^application_ids))
    |> Enum.map(fn {application, events} ->
      %{application_id: application.id, application: application.name}
      |> Map.merge(events)
    end)
    |> Enum.reject(&(&1.publishes == [] and &1.subscribes == []))
  end

  @typedoc "An application and the names of another's events its version in force subscribes to."
  @type subscriber :: %{
          application: %{id: Ecto.UUID.t(), name: String.t()},
          subscribed: MapSet.t(String.t())
        }

  @doc """
  The applications other than `application_id` whose version in force in the environment
  `environment_id` subscribes to a name beginning with `prefix`, with those names, from its
  authority form: what is granted there (D-41). By the application's name.
  """
  @spec subscribers_in_force(Ecto.UUID.t(), Ecto.UUID.t(), String.t()) :: [subscriber()]
  def subscribers_in_force(environment_id, application_id, prefix) do
    # D-175: a utility service's manifest subscribes to nothing, so its version is not decoded.
    environment_id
    |> events_of_in_force(
      dynamic([f, a], f.application_id != ^application_id and a.kind != :service)
    )
    |> Enum.map(fn {application, events} ->
      subscribed =
        for name <- events.subscribes,
            String.starts_with?(name, prefix),
            into: MapSet.new(),
            do: name

      %{application: application, subscribed: subscribed}
    end)
    |> Enum.reject(&(MapSet.size(&1.subscribed) == 0))
  end

  # Each application with a version in force in the environment that `where` admits, as `%{id,
  # name}`, with the events of that version, by the application's name: only the versions' ids are
  # read here, and a version is decoded once on a node.
  defp events_of_in_force(environment_id, where) do
    in_force =
      Repo.all(
        from f in VersionInForce,
          join: a in assoc(f, :application),
          where: f.environment_id == ^environment_id,
          where: ^where,
          order_by: a.name,
          select: {%{id: a.id, name: a.name}, f.manifest_version_id}
      )

    events =
      VersionsKept.kept(
        :events,
        in_force |> Enum.map(&elem(&1, 1)) |> Enum.uniq(),
        &events_of_versions/1
      )

    for {application, version_id} <- in_force, do: {application, Map.fetch!(events, version_id)}
  end

  defp events_of_versions(version_ids),
    do:
      Map.new(authorities_of(version_ids), fn {id, authority} ->
        {id,
         %{
           publishes: described_publications(authority, Map.keys(publications(authority))),
           subscribes: Enum.sort(subscriptions(authority))
         }}
      end)

  defp egress_of_versions(version_ids),
    do: Map.new(authorities_of(version_ids), fn {id, authority} -> {id, egress(authority)} end)

  # The authority form of each version in `version_ids`, by id.
  defp authorities_of(version_ids),
    do:
      Repo.all(from v in ManifestVersion, where: v.id in ^version_ids)
      |> Map.new(&{&1.id, ManifestVersion.authority(&1)})

  # The id of the version in force for each pair that has one: over every application ×
  # environment the pairs name, then only where a pair asks.
  defp version_ids_in_force(pairs) do
    wanted = MapSet.new(pairs)
    applications = pairs |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    environments = pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    Repo.all(
      from f in VersionInForce,
        where: f.application_id in ^applications and f.environment_id in ^environments,
        select: {{f.application_id, f.environment_id}, f.manifest_version_id}
    )
    |> Enum.filter(fn {pair, _version_id} -> MapSet.member?(wanted, pair) end)
    |> Map.new()
  end

  # The version in force for each pair that has one: the keys first, light, then only the versions
  # in force where a pair asks.
  defp versions_in_force(pairs) do
    in_force = version_ids_in_force(pairs)
    version_ids = in_force |> Map.values() |> Enum.uniq()

    versions =
      if version_ids == [],
        do: %{},
        else:
          Repo.all(from v in ManifestVersion, where: v.id in ^version_ids)
          |> Map.new(&{&1.id, &1})

    Map.new(in_force, fn {pair, version_id} -> {pair, Map.fetch!(versions, version_id)} end)
  end

  # `fun` applied to each version once, however many pairs it is in force for.
  defp each_once(by_pair, fun) do
    of_version =
      by_pair |> Map.values() |> Enum.uniq_by(& &1.id) |> Map.new(&{&1.id, fun.(&1)})

    Map.new(by_pair, fn {pair, version} -> {pair, Map.fetch!(of_version, version.id)} end)
  end

  @doc """
  The roles of a version, or of a manifest's canonical form or authority form, in the order of
  their names, each described as `t:described_role/0`.
  """
  @spec described_roles(ManifestVersion.t() | map()) :: [described_role()]
  def described_roles(%ManifestVersion{} = version),
    do: version |> ManifestVersion.authority() |> described_roles()

  def described_roles(%{} = document) do
    authority = authority(document)
    described = capabilities(authority)

    for role <- Enum.sort_by(authority["roles"], & &1["name"]) do
      %{
        name: role["name"],
        label: role["label"],
        capabilities: Enum.map(role["capabilities"], &Map.fetch!(described, &1)),
        may_grant: grant_rule(role)
      }
    end
  end

  @typedoc """
  What a review shows beside `diff/2` (#177), which the audit record keeps as it is:

  - `capabilities`, each capability the diff names, described as `to` says it, or as `from` does
    for one removed;
  - `roles_added`, each role added, described as `t:described_role/0`, so that what binding it
    grants is read before it is in force;
  - `redescribed`, each capability both have whose label, kind or principals changed, and each
    role both have whose label changed, as `from` and `to` say it. None changes a name, so the diff
    names none; each changes the authority digest, and what a person reads before binding a role;
  - `grants_changed`, those of `redescribed` whose kind or principals changed: a query that
    becomes a command lets everyone bound to a role that holds it act where they only read (D-73),
    and new principals let another kind of principal use it (#185);
  - `grantable_grown`, each role both have that grows or whose grant rule widens, and that a rule
    named before and still names, `granted_by`: whoever holds one of those may then give more than
    before, though their own rule did not change (D-112, #722). `gains` are the capabilities it
    gains and `may_grant` the roles its rule adds. A rule that starts naming it is not counted:
    `diff/2`'s `grants_widened` names that one. A capability whose kind or principals change is
    `grants_changed`'s, for every role that holds it;
  - `publications_added`, each integration event `to` publishes and `from` does not (D-41), with
    the fields it carries, each as `name: type`, and its `idempotent_on`, so that a person sees
    what would leave the application before approving it.
  """
  @type described_diff :: %{
          capabilities: %{String.t() => described()},
          roles_added: [described_role()],
          redescribed: [%{name: String.t(), from: map(), to: map()}],
          grants_changed: [%{name: String.t(), from: map(), to: map()}],
          grantable_grown: [grantable_grown()],
          publications_added: [described_publication()]
        }

  @typedoc "An integration event a version adds to what it publishes, in `t:described_diff/0`."
  @type described_publication :: %{
          name: String.t(),
          fields: [String.t()],
          idempotent_on: [String.t()]
        }

  @typedoc "A role others may grant that gives more, in `t:described_diff/0`."
  @type grantable_grown :: %{
          role: String.t(),
          granted_by: [String.t()],
          gains: [String.t()],
          may_grant: [String.t()]
        }

  @doc """
  Describes what putting `to` in force where `from` is (or nil) changes, for the person who
  reviews it: what `diff/2` of the two names, and what it cannot (`t:described_diff/0`). Each is a
  canonical form or an authority form.
  """
  @spec described_diff(map() | nil, map()) :: described_diff()
  def described_diff(from, to) do
    from = from && authority(from)
    to = authority(to)
    diff = diff(from, to)
    before = capabilities(from)
    later = capabilities(to)
    capabilities_redescribed = redescribed_capabilities(before, later)

    %{
      capabilities: before |> Map.merge(later) |> Map.take(diff_names(diff)),
      roles_added: to |> described_roles() |> Enum.filter(&(&1.name in diff.roles_added)),
      redescribed: capabilities_redescribed ++ relabelled_roles(from, to),
      grants_changed:
        Enum.filter(
          capabilities_redescribed,
          &(&1.from.kind != &1.to.kind or &1.from.principals != &1.to.principals)
        ),
      grantable_grown: grantable_grown(diff, from, to),
      publications_added: described_publications(to, diff.publications_added)
    }
  end

  defp described_publications(to, names) do
    for {name, publication} <- to |> publications() |> Map.take(names) |> Enum.sort(),
        do: %{
          name: name,
          fields: published_fields(publication),
          idempotent_on: Map.get(publication, "idempotent_on", [])
        }
  end

  defp grantable_grown(_diff, nil, _to), do: []

  defp grantable_grown(diff, from, to) do
    gains = Map.new(diff.roles_grown)
    may_grant = Map.new(diff.grants_widened)
    named_before = named_by(from)
    named_now = named_by(to)

    for role <- Enum.sort(Enum.uniq(Map.keys(gains) ++ Map.keys(may_grant))),
        before = Map.get(named_before, role),
        now = Map.get(named_now, role),
        before != nil and now != nil,
        granted_by = before |> MapSet.intersection(now) |> Enum.sort(),
        granted_by != [],
        do: %{
          role: role,
          granted_by: granted_by,
          gains: Map.get(gains, role, []),
          may_grant: Map.get(may_grant, role, [])
        }
  end

  # Each role a rule names, and the roles whose rule names it: once, so a manifest's rules are read
  # in one pass whatever their number.
  defp named_by(authority) do
    for {granter, rule} <- rules_of(authority), role <- rule, reduce: %{} do
      named -> Map.update(named, role, MapSet.new([granter]), &MapSet.put(&1, granter))
    end
  end

  defp diff_names(diff) do
    changed = for {_role, names} <- diff.roles_grown ++ diff.roles_shrunk, name <- names, do: name
    Enum.uniq(diff.capabilities_added ++ diff.capabilities_removed ++ changed)
  end

  # What a capability says beyond its name, which a diff of names does not see (#177, #185).
  @redescribed [:label, :kind, :principals]

  # Each capability and role whose description changed under the same name, of two authority forms.
  defp redescribed(from, to),
    do:
      redescribed_capabilities(capabilities(from), capabilities(to)) ++ relabelled_roles(from, to)

  defp redescribed_capabilities(before, later) do
    for {name, %{} = was} <- Enum.sort(before),
        now = later[name],
        now != nil and Map.take(was, @redescribed) != Map.take(now, @redescribed),
        do: %{name: name, from: Map.take(was, @redescribed), to: Map.take(now, @redescribed)}
  end

  defp relabelled_roles(nil, _to), do: []

  defp relabelled_roles(from, to) do
    labels = fn document -> Map.new(authority(document)["roles"], &{&1["name"], &1["label"]}) end
    was = labels.(from)
    now = labels.(to)

    for {name, label} <- Enum.sort(was),
        Map.has_key?(now, name) and now[name] != label,
        do: %{name: name, from: %{label: label}, to: %{label: now[name]}}
  end

  # A canonical form names its version; an authority form names none and is already one.
  defp authority(%{"schema" => _version} = canonical), do: Manifest.authority_form(canonical)
  defp authority(%{} = authority), do: authority

  @doc """
  What putting the manifest `to` in force changes against `from`, the one in force, or nil when none
  is: capabilities and roles added and removed, roles whose capabilities grew or shrank, and roles
  whose grant rule widened or narrowed, and hosts outside the installation the workload reaches that
  were added or removed, each `host:port` (D-135). A role that grew gives everyone bound to it more
  than they had (D-10); so does a rule that widened, a new role's included, since whoever holds it
  may then let more people in (D-112); so does a host added, which the application may then send
  data to. Each is a manifest's canonical form or authority form, of any version, so a v1 and a v2
  are compared by what they grant.

  From `ehos.manifest/v10` (D-41), it also names the integration events the application publishes
  that were added or removed, each publication both have whose fields or `idempotent_on` changed,
  each field as `name: type`, a field retyped being one removed and one added, and the names
  subscribed to that were added or removed.

  It names `capabilities_opened` empty: what a deployment opens to an AI assistant is told by its
  assistant document, not its manifest (D-214), so the deployment, or the promotion's review, puts
  it there from `opened/2`.
  """
  @spec diff(map() | nil, map()) :: %{
          capabilities_added: [String.t()],
          capabilities_removed: [String.t()],
          roles_added: [String.t()],
          roles_removed: [String.t()],
          roles_grown: [{String.t(), [String.t()]}],
          roles_shrunk: [{String.t(), [String.t()]}],
          grants_widened: [{String.t(), [String.t()]}],
          grants_narrowed: [{String.t(), [String.t()]}],
          egress_added: [String.t()],
          egress_removed: [String.t()],
          publications_added: [String.t()],
          publications_removed: [String.t()],
          publications_changed: [publication_change()],
          subscriptions_added: [String.t()],
          subscriptions_removed: [String.t()],
          capabilities_opened: [String.t()]
        }
  def diff(from, to) do
    from = if from, do: authority(from), else: %{"capabilities" => [], "roles" => []}
    to = authority(to)
    from_roles = roles_of(from)
    to_roles = roles_of(to)
    common = to_roles |> Map.keys() |> Enum.filter(&Map.has_key?(from_roles, &1))
    from_rules = rules_of(from)
    to_rules = rules_of(to)
    from_egress = egress(from)
    to_egress = egress(to)
    from_publications = publications(from)
    to_publications = publications(to)

    %{
      capabilities_added: difference(names(to["capabilities"]), names(from["capabilities"])),
      capabilities_removed: difference(names(from["capabilities"]), names(to["capabilities"])),
      roles_added: difference(Map.keys(to_roles), Map.keys(from_roles)),
      roles_removed: difference(Map.keys(from_roles), Map.keys(to_roles)),
      roles_grown: changed(common, to_roles, from_roles),
      roles_shrunk: changed(common, from_roles, to_roles),
      grants_widened: changed(Map.keys(to_rules), to_rules, from_rules),
      grants_narrowed: changed(common, from_rules, to_rules),
      # Kept in the authority form's order, by host and then port, as every record writes them.
      egress_added: to_egress -- from_egress,
      egress_removed: from_egress -- to_egress,
      publications_added: difference(Map.keys(to_publications), Map.keys(from_publications)),
      publications_removed: difference(Map.keys(from_publications), Map.keys(to_publications)),
      publications_changed: publications_changed(from_publications, to_publications),
      subscriptions_added: difference(subscriptions(to), subscriptions(from)),
      subscriptions_removed: difference(subscriptions(from), subscriptions(to)),
      capabilities_opened: []
    }
  end

  @doc """
  The capabilities `to`, an assistant document (D-214), opens that `from`, the one in force, hides,
  by name, sorted: every one it opens when none is in force, and none when `to` is nil. A
  capability listed by one and featured by the other is open in both, so it is not named.
  """
  @spec opened(map() | nil, map() | nil) :: [String.t()]
  def opened(from, to), do: from |> assistant_changes(to) |> opened_in()

  @doc """
  Of `changes`, as `assistant_changes/2` gives them, the capabilities hidden before and open
  after, by name: what the later document opens. The one rule of what opens a capability, for a
  review that already holds the changes.
  """
  @spec opened_in([assistant_change()]) :: [String.t()]
  def opened_in(changes),
    do:
      for(
        %{from: %{exposure: "hidden"}, to: %{exposure: exposure}} = change <- changes,
        exposure != "hidden",
        do: change.capability
      )

  @typedoc """
  One side of an `t:assistant_change/0`: how a document opens a capability. A capability a
  document does not name is hidden, with neither confirmation, guidance nor who opened it.
  """
  @type assistant_side :: %{
          exposure: String.t(),
          confirm: boolean() | nil,
          guidance: String.t() | nil,
          opened_by: String.t() | nil
        }

  @typedoc """
  A capability whose exposure, confirmation or guidance differs between two assistant documents
  (D-214): its name, kind and label as the document that opens it gives them, `to`'s first, and
  each side.
  """
  @type assistant_change :: %{
          capability: String.t(),
          kind: String.t(),
          label: String.t(),
          from: assistant_side(),
          to: assistant_side()
        }

  @doc """
  The capabilities whose exposure, confirmation or guidance differ between `from`, the assistant
  document in force, and `to`, sorted by name (D-214). Either may be nil, which opens nothing. A
  change of only who opened a capability, the contract or its domain, is not one.
  """
  @spec assistant_changes(map() | nil, map() | nil) :: [assistant_change()]
  def assistant_changes(from, to) do
    from = assistant_capabilities(from)
    to = assistant_capabilities(to)

    (Map.keys(from) ++ Map.keys(to))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.flat_map(&assistant_change(&1, from[&1], to[&1]))
  end

  # One capability's change, or none when only who opened it differs.
  defp assistant_change(name, was, now) do
    from = assistant_side(was)
    to = assistant_side(now)

    if Map.delete(from, :opened_by) == Map.delete(to, :opened_by) do
      []
    else
      named = now || was
      [%{capability: name, kind: named["kind"], label: named["label"], from: from, to: to}]
    end
  end

  defp assistant_capabilities(nil), do: %{}

  defp assistant_capabilities(%{"capabilities" => capabilities}),
    do: Map.new(capabilities, &{&1["capability"], &1})

  defp assistant_side(nil),
    do: %{exposure: "hidden", confirm: nil, guidance: nil, opened_by: nil}

  defp assistant_side(capability),
    do: %{
      exposure: capability["exposure"],
      confirm: capability["confirm"],
      guidance: capability["guidance"],
      opened_by: capability["opened_by"]
    }

  @typedoc """
  A publication both versions have whose fields or `idempotent_on` changed (D-41): the fields
  added and removed, each `name: type`, and `idempotent_on` before and after, nil when it is the
  same.
  """
  @type publication_change :: %{
          name: String.t(),
          fields_added: [String.t()],
          fields_removed: [String.t()],
          idempotent_on: %{from: [String.t()], to: [String.t()]} | nil
        }

  defp publications(authority), do: Map.new(authority["publishes"] || [], &{&1["name"], &1})

  defp subscriptions(authority), do: get_in(authority, ["needs", "subscribes"]) || []

  defp publications_changed(from, to) do
    for {name, now} <- Enum.sort(to),
        was = from[name],
        was != now,
        do: publication_change(name, was, now)
  end

  defp publication_change(name, was, now) do
    before = published_fields(was)
    later = published_fields(now)
    idempotent_before = Map.get(was, "idempotent_on", [])
    idempotent_later = Map.get(now, "idempotent_on", [])

    %{
      name: name,
      fields_added: difference(later, before),
      fields_removed: difference(before, later),
      idempotent_on:
        if(idempotent_before != idempotent_later,
          do: %{from: idempotent_before, to: idempotent_later}
        )
    }
  end

  defp published_fields(publication),
    do: Enum.map(publication["fields"], &"#{&1["name"]}: #{&1["type"]}")

  @doc """
  The hosts an authority form lets the workload reach (D-135), each as `host:port`, in the form's
  order. A port written 443.0 is 443, as the digest's RFC 8785 writes it.
  """
  @spec egress(map()) :: [String.t()]
  def egress(authority) do
    for host <- get_in(authority, ["needs", "egress"]) || [],
        do: "#{host["host"]}:#{trunc(host["port"])}"
  end

  defp rules_of(authority), do: Map.new(authority["roles"], &{&1["name"], grant_rule(&1)})

  # D-112: a role's grant rule in an authority form, an empty one for a role that has none.
  defp grant_rule(role), do: Map.get(role, "may_grant", [])

  defp names(declarations), do: Enum.map(declarations, & &1["name"])
  defp difference(these, those), do: Enum.sort(these -- those)

  defp changed(roles, more, less) do
    for role <- Enum.sort(roles),
        added = difference(more[role], Map.get(less, role, [])),
        added != [],
        do: {role, added}
  end
end
