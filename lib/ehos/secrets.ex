defmodule Ehos.Secrets do
  @moduledoc """
  The secrets people supply for an application (D-99, D-103): set, rotated, listed and deleted
  here, kept in OpenBao, and never read back by anyone (FM-24).

  A secret is an application's, `where` it applies:

    * `{:environment, name}` — in that environment, at `{:application, app, env}`;
    * `{:template, name}` — as that template's default for the application, at
      `{:application, app}`, which an ephemeral environment made from it resolves to when it has
      no value of its own (D-98).

  Setting and deleting need `ehos.secret.manage` there (D-103). Listing needs it, or
  `ehos.application.deploy`, since a deployer sees what is missing before a deployment is refused
  for it. A value passes through `set/5` once, to OpenBao, and is kept in no row, assign or log;
  what is recorded is the secret's name, where, and the version OpenBao gave.
  """

  import Ecto.Query

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Cluster.SecretStore
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Template, Templates}
  alias Ehos.Repo
  alias Ehos.Secrets.{Deletion, Secret, Version}

  @manage "ehos.secret.manage"
  @deploy "ehos.application.deploy"
  @max_value_bytes 65_536
  # OpenBao keeps as many versions of a path (D-99); EHOS keeps a row for no more.
  @kept_versions 1000
  # A list shows the newest versions of each secret.
  @listed_versions 10

  @typedoc "Where a secret applies: an environment, or a template's default."
  @type where :: {:environment, String.t()} | {:template, String.t()}

  @typedoc "Why a call was refused."
  @type refusal ::
          :forbidden
          | :not_found
          | :not_its_environment
          | :secrets_unavailable
          | {:invalid, String.t(), String.t()}
          | {:in_use, [Ecto.UUID.t()]}

  @typedoc "A secret as it is listed: never its value."
  @type listed :: %{
          name: String.t(),
          version: pos_integer(),
          versions: [%{version: pos_integer(), set_by: String.t() | nil, set_at: DateTime.t()}],
          updated_at: DateTime.t()
        }

  @doc "The largest value, in bytes."
  @spec max_value_bytes() :: pos_integer()
  def max_value_bytes, do: @max_value_bytes

  @doc """
  The secrets of `application` `where`, newest change first, each with its newest versions: who
  set each and when. Never a value.
  """
  @spec list(Scope.t() | nil, String.t(), where()) :: {:ok, [listed()]} | {:error, refusal()}
  def list(scope, application, where) do
    given = given(application, where)

    with {:ok, app, place, at} <- found(scope, application, where, "secret.read", given),
         :ok <- may(scope, [@manage, @deploy], at, "secret.read", given) do
      {:ok, listed(app, place)}
    end
  end

  @doc """
  Sets `name` for `application` `where` to `value`: a new version in OpenBao, the first if there
  was none, recorded without the value. A pinned deployment keeps the version it resolved
  (FM-25).
  """
  @spec set(Scope.t() | nil, String.t(), where(), String.t(), term()) ::
          {:ok, %{secret: Secret.t(), version: pos_integer()}} | {:error, refusal()}
  def set(scope, application, where, name, value) do
    given = given(application, where) |> Map.put("name", Audit.given(name))

    with {:ok, app, place, at} <- found(scope, application, where, "secret.set", given),
         :ok <- may(scope, [@manage], at, "secret.set", given),
         entry = [capability: @manage, scope: at, details: given],
         :ok <- valid(scope, entry, name, value) do
      Audit.decide(scope, "secret.set", entry, fn ->
        set_decided(scope, app, place, name, value)
      end)
    end
  end

  # Under the place's row, shared, so it is not removed meanwhile, and the path's lock, so a
  # deletion of the same path waits; then OpenBao, then the rows.
  defp set_decided(scope, app, place, name, value) do
    path = path(app, place, name)

    with :ok <- its_own(app, place),
         %{} <- held(place) || {:error, :not_found},
         :ok <- lock_path(path),
         :ok <- cleared(path),
         {:ok, version} <- written(path, value) do
      secret = recorded(scope, app, place, name, path, version)
      {:ok, %{secret: secret, version: version}, details: %{"version" => version}}
    end
  end

  # A path still queued for deletion is a removed secret's: its values go before a new one is
  # written, so no version of the new one is an old one's value.
  defp cleared(path) do
    cond do
      not Repo.exists?(from d in Deletion, where: d.path == ^path) ->
        :ok

      SecretStore.delete(path) == :ok ->
        Repo.delete_all(from d in Deletion, where: d.path == ^path)
        :ok

      true ->
        {:error, :secrets_unavailable}
    end
  end

  defp held(%Environment{id: id}), do: Environments.lock_current(id, :share)

  defp held(%Template{id: id}),
    do:
      Repo.one(from t in Template, where: t.id == ^id and is_nil(t.removed_at), lock: "FOR SHARE")

  # One path at a time, across setting it, deleting it and purging it, for the transaction.
  defp lock_path(path) do
    _ = Repo.query!("SELECT pg_advisory_xact_lock(hashtext($1))", [path])
    :ok
  end

  # Checked before OpenBao is asked; recorded as `invalid` with the field, told with its rule.
  defp valid(scope, entry, name, value) do
    case invalid(name, value) do
      nil ->
        :ok

      {field, rule} ->
        entry = Keyword.update!(entry, :details, &Map.put(&1, "field", field))
        _ = Audit.refused(scope, "secret.set", :invalid, entry)
        {:error, {:invalid, field, rule}}
    end
  end

  @doc """
  Deletes `name` for `application` `where`, with every version, in EHOS and in OpenBao. Refused
  while a deployment that may be in force resolves to it, pinned or not (D-103).
  """
  @spec delete(Scope.t() | nil, String.t(), where(), String.t()) ::
          {:ok, Secret.t()} | {:error, refusal()}
  def delete(scope, application, where, name) do
    given = given(application, where) |> Map.put("name", Audit.given(name))

    with {:ok, app, place, at} <- found(scope, application, where, "secret.delete", given),
         :ok <- may(scope, [@manage], at, "secret.delete", given) do
      entry = [capability: @manage, scope: at, details: given]

      scope
      |> Audit.decide("secret.delete", entry, fn -> delete_decided(app, place, name) end)
      |> in_use_told(path(app, place, name))
      |> purged()
    end
  end

  # The row goes, and its path is queued: OpenBao deletes the values once this has committed.
  defp delete_decided(app, place, name) do
    with :ok <- lock_path(path(app, place, name)),
         %Secret{} = secret <- locked(app, place, name) || {:error, :not_found},
         :ok <- unused(secret) do
      Repo.delete!(secret)
      :ok = queued([secret.path])
      {:ok, secret, details: %{"version" => secret.current_version}}
    end
  end

  defp purged({:ok, %Secret{path: path}} = result) do
    _ = purge([path])
    result
  end

  defp purged(result), do: result

  @doc false
  # Queues `paths` for deletion in OpenBao, in the transaction that deleted their secrets.
  @spec queued([String.t()]) :: :ok
  def queued([]), do: :ok

  def queued(paths) do
    now = DateTime.utc_now(:second)
    rows = for path <- paths, do: %{path: path, inserted_at: now}
    _ = Repo.insert_all(Deletion, rows, on_conflict: :nothing)
    :ok
  end

  @doc """
  Deletes the values of `paths`, queued once their secrets were deleted, in OpenBao, in one login:
  each under its path's lock, and only while no secret holds the path again. A path OpenBao does
  not take stays queued for `purge_pending/0`. Returns the paths deleted.
  """
  @spec purge([String.t()]) :: [String.t()]
  def purge([]), do: []

  def purge(paths) do
    case SecretStore.session() do
      {:ok, session} -> Enum.filter(paths, &purged?(session, &1))
      {:error, :unavailable} -> []
    end
  end

  @doc "Deletes every value still queued: the poller's pass calls it (FM-29)."
  @spec purge_pending() :: [String.t()]
  def purge_pending,
    do: purge(Repo.all(from d in Deletion, select: d.path, order_by: d.inserted_at))

  defp purged?(session, path) do
    result =
      Repo.transact(fn ->
        :ok = lock_path(path)

        cond do
          not Repo.exists?(from d in Deletion, where: d.path == ^path) ->
            {:ok, false}

          # Set again since: the path is a secret's once more, and its values stay.
          Repo.exists?(from s in Secret, where: s.path == ^path) ->
            Repo.delete_all(from d in Deletion, where: d.path == ^path)
            {:ok, false}

          SecretStore.delete(session, path) == :ok ->
            Repo.delete_all(from d in Deletion, where: d.path == ^path)
            {:ok, true}

          true ->
            {:ok, false}
        end
      end)

    match?({:ok, true}, result)
  end

  # The record keeps the reason; the caller is told which deployments use the secret.
  defp in_use_told({:error, :in_use}, path), do: {:error, {:in_use, using(path)}}
  defp in_use_told(result, _path), do: result

  @doc "Whether `scope` may set and delete `application`'s secrets in `environment`."
  @spec manageable?(Scope.t() | nil, Application.t(), Environment.t() | :application) :: boolean()
  def manageable?(scope, %Application{id: id}, %Environment{id: environment_id}),
    do: Authority.allowed?(principal(scope), @manage, {:application, id, environment_id})

  def manageable?(scope, %Application{id: id}, :application),
    do: Authority.allowed?(principal(scope), @manage, {:application, id})

  @doc "Whether `scope` may see which secrets `application` has in `environment`."
  @spec listable?(Scope.t() | nil, Application.t(), Environment.t()) :: boolean()
  def listable?(scope, %Application{id: id}, %Environment{id: environment_id}) do
    at = {:application, id, environment_id}
    Enum.any?([@manage, @deploy], &Authority.allowed?(principal(scope), &1, at))
  end

  @doc "Why a value is refused, for a person."
  @spec value_rule() :: String.t()
  def value_rule, do: "UTF-8 text of 1 to #{@max_value_bytes} bytes"

  # The application and where, looked up, and the scope a capability is asked at. A name that is
  # none is told only to someone who holds the capability over what would contain it (D-82's way).
  defp found(scope, application, where, action, given) when is_binary(application) do
    app = Applications.get_application_by_name(application)

    case {app, place(where)} do
      {%Application{} = app, %Environment{} = environment} ->
        {:ok, app, environment, {:application, app.id, environment.id}}

      {%Application{} = app, %Template{} = template} ->
        {:ok, app, template, {:application, app.id}}

      {app, _none} ->
        unknown(scope, app, action, given)
    end
  end

  defp found(scope, _application, _where, action, given),
    do: unknown(scope, nil, action, given)

  defp place({:environment, name}) when is_binary(name),
    do: Environments.get_environment_by_name(name)

  defp place({:template, name}) when is_binary(name), do: Templates.get_template_by_name(name)
  defp place(_where), do: nil

  defp unknown(scope, app, action, given) do
    at = if app, do: {:application, app.id}, else: :platform

    held =
      Authority.scopes(principal(scope), @manage) ++ Authority.scopes(principal(scope), @deploy)

    if Enum.any?(held, &Authority.contains?(&1, at)) do
      {:error, :not_found}
    else
      _ = Audit.refused(scope, action, :missing_capability, capability: @manage, details: given)
      {:error, :forbidden}
    end
  end

  defp may(scope, capabilities, at, action, given) do
    if Enum.any?(capabilities, &Authority.allowed?(principal(scope), &1, at)) do
      :ok
    else
      _ =
        Audit.refused(scope, action, :missing_capability,
          capability: hd(capabilities),
          scope: at,
          details: given
        )

      {:error, :forbidden}
    end
  end

  # D-98: an ephemeral environment of another application holds none of this one's secrets.
  defp its_own(%Application{id: id}, %Environment{application_id: owner})
       when not is_nil(owner) and owner != id,
       do: {:error, :not_its_environment}

  defp its_own(_application, _place), do: :ok

  # The field a setting breaks a rule of, and the rule, or nil; checked before OpenBao is asked.
  defp invalid(name, value) do
    cond do
      not Secret.name_valid?(name) -> {"name", Secret.name_rule()}
      not valid_value?(value) -> {"value", value_rule()}
      true -> nil
    end
  end

  defp valid_value?(value),
    do: is_binary(value) and byte_size(value) in 1..@max_value_bytes//1 and String.valid?(value)

  defp path(app, %Environment{name: environment}, name),
    do: SecretStore.environment_path(environment, app.name, name)

  defp path(app, %Template{name: template}, name),
    do: SecretStore.template_path(template, app.name, name)

  defp written(path, value) do
    case SecretStore.write(path, value) do
      {:ok, version} -> {:ok, version}
      {:error, :unavailable} -> {:error, :secrets_unavailable}
    end
  end

  # The secret's row with the version OpenBao gave, made or moved on, and the version's own row.
  # Two settings at once each write a version; the row keeps the higher.
  defp recorded(scope, app, place, name, path, version) do
    attrs =
      %{application_id: app.id, name: name, path: path, current_version: version}
      |> Map.merge(placed(place))

    secret =
      %Secret{}
      |> Secret.changeset(attrs)
      |> Repo.insert!(
        on_conflict:
          from(s in Secret,
            update: [
              set: [
                current_version:
                  fragment("GREATEST(?, EXCLUDED.current_version)", s.current_version),
                updated_at: fragment("EXCLUDED.updated_at")
              ]
            ]
          ),
        conflict_target: :path,
        returning: true
      )

    Repo.insert!(%Version{secret_id: secret.id, version: version, set_by_id: principal(scope).id})

    # Beyond what OpenBao keeps, a version's row describes a value that is gone.
    Repo.delete_all(
      from v in Version,
        where:
          v.secret_id == ^secret.id and v.version <= ^(secret.current_version - @kept_versions)
    )

    secret
  end

  defp placed(%Environment{id: id}), do: %{environment_id: id}
  defp placed(%Template{id: id}), do: %{template_id: id}

  defp locked(app, place, name) do
    query =
      from s in Secret,
        where: s.application_id == ^app.id and s.name == ^name,
        lock: "FOR UPDATE"

    query
    |> where_placed(place)
    |> Repo.one()
  end

  defp where_placed(query, %Environment{id: id}), do: where(query, [s], s.environment_id == ^id)
  defp where_placed(query, %Template{id: id}), do: where(query, [s], s.template_id == ^id)

  # D-103: a deployment that may be in force keeps every value it resolved: its spec names each
  # secret's path, pinned or not.
  defp unused(%Secret{path: path}) do
    if using(path) == [], do: :ok, else: {:error, :in_use, details: %{"path" => path}}
  end

  defp using(path) do
    Repo.all(
      from d in Deployment,
        where: d.state in ^Deployment.in_force(),
        where:
          fragment(
            "EXISTS (SELECT 1 FROM jsonb_array_elements(COALESCE(?->'secrets', '[]'::jsonb)) r WHERE r->>'path' = ?)",
            d.spec,
            ^path
          ),
        select: d.id
    )
  end

  defp listed(app, place) do
    versions = from v in Version, order_by: [desc: v.version]

    secrets =
      from(s in Secret,
        where: s.application_id == ^app.id,
        order_by: [desc: s.updated_at, asc: s.name],
        preload: [versions: ^versions]
      )
      |> where_placed(place)
      |> Repo.all()

    names =
      who(
        Enum.flat_map(secrets, fn secret ->
          secret.versions |> Enum.take(@listed_versions) |> Enum.map(& &1.set_by_id)
        end)
      )

    Enum.map(secrets, fn secret ->
      %{
        name: secret.name,
        version: secret.current_version,
        updated_at: secret.updated_at,
        versions:
          Enum.map(Enum.take(secret.versions, @listed_versions), fn version ->
            %{
              version: version.version,
              set_by: Map.get(names, version.set_by_id),
              set_at: version.inserted_at
            }
          end)
      }
    end)
  end

  # Who set each version, as the console names a principal: a person's email, an agent's name.
  defp who([]), do: %{}

  defp who(ids) do
    ids = Enum.uniq(ids)

    people =
      Repo.all(from p in Ehos.Accounts.Person, where: p.id in ^ids, select: {p.id, p.email})

    agents = Repo.all(from a in Ehos.Agents.Agent, where: a.id in ^ids, select: {a.id, a.name})
    Map.new(people ++ agents)
  end

  defp given(application, {kind, name}) when kind in [:environment, :template],
    do: %{"application" => Audit.given(application), Atom.to_string(kind) => Audit.given(name)}

  defp given(application, _where), do: %{"application" => Audit.given(application)}

  defp principal(scope), do: scope && scope.person
end
