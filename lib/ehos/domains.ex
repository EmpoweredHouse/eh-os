defmodule Ehos.Domains do
  @moduledoc """
  Domains of the company's own mapped to an application's public entry in a production environment
  (D-155): who maps one, what is refused, the DNS record the company makes, the DNS check, and
  how a mapping reaches the cluster and moves on from there.

  - `list/2` and `get/2` are what the console's Domains pages and `GET /api/v1/domains` show, from
    the same functions;
  - `choices/2` lists what a domain may be mapped to, for the console's form;
  - `map/2` makes a mapping, `remove/2` removes one, each a decision in the audit record, allowed
    or refused;
  - `check_due/1` checks the mappings whose DNS check is due, and `advance/0` moves on those the
    cluster's report moves, each for `Ehos.Domains.Checker`;
  - `return_hosts/4` says where a sign-in of a mapped application may return, for
    `Ehos.SignIn.Clients`.

  Each needs `ehos.domain.manage` at the platform. A mapping needs the installation to have public
  certificates and the values of its DNS records (D-162): the `CNAME` points at
  `edge.<the console's host>`, which leads to the server's address.

  From *Issuing*, a mapping is in the `spec.domains` the deployments of its application write in
  its environment (`Ehos.Deployments.serve_domains/3`), *Failed* and *Waiting for DNS* ones not;
  `Ehos.Domains.Progress` decides each move from what the operator reports. A switched mapping is
  removed in steps, its row kept until the workload is back at its canonical address.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Clock,
      Ehos.DNS,
      Ehos.Deployments,
      Ehos.Environments,
      Ehos.Installation,
      Ehos.Principals,
      Ehos.Repo
    ],
    exports: [Checker, Check, Mapping, Name]

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Deployments
  alias Ehos.Domains.{Check, Mapping, Name, Progress}
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Installation.Domain
  alias Ehos.Installation.Settings
  alias Ehos.Principals
  alias Ehos.Repo

  require Logger

  @manage "ehos.domain.manage"
  # What a mapping's reading names.
  @shown [:application, :environment]

  # D-155: a mapping's first DNS check comes a minute after it is made; the backoff after it is
  # Ehos.Domains.Progress.waited/2's.
  @first_check_seconds 60

  # A node holds a claimed check this long; a check ends within seconds (Ehos.DNS).
  @claim_seconds 5 * 60

  # At most so many checks in one pass of the checker: each asks a few name servers.
  @checks_per_pass 20

  # The states whose DNS the checker asks: waiting for it, at Switching, and switched.
  @checked [:waiting_for_dns, :switching, :active, :lost]

  @typedoc "The DNS record the company makes for a mapping: a `CNAME` to `edge.<host>`."
  @type dns_record :: %{name: String.t(), type: String.t(), value: String.t()}

  @typedoc """
  A mapping as the console and EHOS's API show it: the domain, what it is mapped to, its state,
  whether it is being removed, cert-manager's reason when it failed, who mapped it and when, the
  record to make, the last check (`nil` before the first), when the next is due, and the
  applications whose deployments there name this one in their `signIn`, whose calls to its
  canonical address stop once its entry `web` is mapped.
  """
  @type reading :: %{
          name: String.t(),
          application: String.t(),
          environment: String.t(),
          entry: String.t(),
          state: Mapping.state(),
          removing: boolean(),
          failure: String.t() | nil,
          mapped_by: String.t() | nil,
          mapped_at: DateTime.t(),
          record: dns_record(),
          check: Check.t() | nil,
          checked_at: DateTime.t() | nil,
          next_check_at: DateTime.t(),
          named_by: [String.t()]
        }

  @typedoc """
  What a domain may be mapped to: an application's public entries in a production environment,
  and the applications there that name it in their `signIn`.
  """
  @type choice :: %{
          application: String.t(),
          environment: String.t(),
          entries: [String.t()],
          named_by: [String.t()]
        }

  @typedoc """
  Why a mapping or a removal was refused; each is recorded:

    * `:forbidden` — the caller does not hold `ehos.domain.manage` at the platform;
    * `:not_public` — the installation has no public certificates;
    * `:values_unknown` — the installation's chart has not the values of its DNS records;
    * `:invalid` — not a domain name (`Ehos.Domains.Name`);
    * `:not_allowed`, `:public_suffix`, `:console_host` — `Ehos.Domains.Name.mappable/3`;
    * `:apex` — the domain is a zone's apex, which can hold no `CNAME`;
    * `:unknown_application`, `:unknown_environment` — no application or environment of the
      name given;
    * `:not_found` — no such mapping, or no application or environment named;
    * `:not_production` — the environment is ephemeral;
    * `:not_public_entry` — the application's deployment in force there has no such public entry,
      or the entry is not text;
    * `:taken` — the domain is mapped already;
    * `:entry_taken` — the entry has a mapped domain already.
  """
  @type refusal ::
          :forbidden
          | :not_public
          | :values_unknown
          | Name.refusal()
          | :apex
          | :unknown_application
          | :unknown_environment
          | :not_found
          | :not_production
          | :not_public_entry
          | :taken
          | :entry_taken

  @doc """
  Every mapping, by domain, for `scope`, who must hold `ehos.domain.manage` at the platform; a
  refusal is recorded as `domain.read`. With `application: name`, only the mappings to that
  application, and none when EHOS has no application of that name.
  """
  @spec list(Scope.t() | nil, [{:application, String.t()}]) ::
          {:ok, [reading()]} | {:error, :forbidden}
  def list(scope, opts \\ []) do
    with :ok <- may_read(scope) do
      {:ok, readings(mappings(opts[:application]))}
    end
  end

  defp mappings(nil), do: Repo.all(from m in Mapping, order_by: m.name, preload: ^@shown)

  # An application named and unknown has no mappings.
  defp mappings(name) do
    case Applications.get_application_by_name(name) do
      %Application{id: id} ->
        Repo.all(
          from m in Mapping, where: m.application_id == ^id, order_by: m.name, preload: ^@shown
        )

      nil ->
        []
    end
  end

  @doc "The mapping of the domain `name`, for `scope`, as `list/2`."
  @spec get(Scope.t() | nil, term()) :: {:ok, reading()} | {:error, :forbidden | :not_found}
  def get(scope, name) do
    with :ok <- may_read(scope),
         {:ok, normal} <- found_name(name),
         %Mapping{} = mapping <- by_name(normal) || {:error, :not_found} do
      [reading] = readings([Repo.preload(mapping, [:application, :environment])])
      {:ok, reading}
    end
  end

  # #1735: a domain mapped before idna 8 may be one its rules refuse now, such as a label of
  # digits beside a Hebrew one; it is still found by the name it is kept as.
  defp found_name(name) do
    case Name.normal(name) do
      {:ok, normal} ->
        {:ok, normal}

      {:error, :invalid} when is_binary(name) ->
        {:ok, name |> String.trim() |> String.replace_suffix(".", "") |> String.downcase()}

      {:error, :invalid} ->
        {:error, :not_found}
    end
  end

  defp by_name(name), do: Repo.get_by(Mapping, name: name)

  @doc """
  What a domain may be mapped to, for `scope`, as `list/2`: each application's public entries in
  each production environment, from its deployment in force there. With `application: name`,
  only that application's.
  """
  @spec choices(Scope.t() | nil, [{:application, String.t()}]) ::
          {:ok, [choice()]} | {:error, :forbidden}
  def choices(scope, opts \\ []) do
    with :ok <- may_read(scope) do
      choices = in_production(opts[:application])
      naming = choices |> Enum.map(& &1.environment.id) |> Deployments.naming_in_sign_in()

      {:ok,
       for choice <- choices do
         %{
           application: choice.application.name,
           environment: choice.environment.name,
           entries: choice.entries,
           named_by: Map.get(naming, {choice.environment.id, choice.application.name}, [])
         }
       end}
    end
  end

  defp in_production(nil), do: Deployments.public_entries_in_production()

  defp in_production(name) do
    case Applications.get_application_by_name(name) do
      %Application{id: id} -> Deployments.public_entries_in_production(application_id: id)
      nil -> []
    end
  end

  @doc """
  The domains the installation allows a person to map under, or why it can map none now: it has
  no public certificates (`:not_public`), no values of its DNS records (`:values_unknown`), or
  allows no domain (`:none_allowed`).
  """
  @spec allowed() ::
          {:ok, [String.t(), ...]} | {:error, :not_public | :values_unknown | :none_allowed}
  def allowed do
    with {:ok, _values} <- known(),
         [_ | _] = allowed <- Settings.current().allowed_domains() do
      {:ok, allowed}
    else
      [] -> {:error, :none_allowed}
      refused -> refused
    end
  end

  defp may_read(scope) do
    if allowed?(scope) do
      :ok
    else
      _ = Audit.refused(scope, "domain.read", :missing_capability, capability: @manage)
      {:error, :forbidden}
    end
  end

  @doc "Whether `scope` holds `ehos.domain.manage` at the platform, for a page's link; nothing is recorded."
  @spec manages?(Scope.t() | nil) :: boolean()
  def manages?(scope), do: allowed?(scope)

  defp allowed?(scope), do: Authority.allowed?(scope && scope.person, @manage, :platform)

  @doc """
  Whether a domain is mapped in the environment `environment_id`: its removal waits for the
  mapping's (`Ehos.EnvironmentLifecycle`). It checks no authority.
  """
  @spec mapped_in?(Ecto.UUID.t()) :: boolean()
  def mapped_in?(environment_id),
    do: Repo.exists?(from m in Mapping, where: m.environment_id == ^environment_id)

  @doc """
  Maps, as a decision of `scope`, the domain `"domain"` to the entry `"entry"` (`web` unless
  given) of the application `"application"` in the production environment `"environment"`, each
  by name, from `params`. The mapping waits for DNS; its first check is a minute on.

  Refused, and recorded, as `t:refusal/0` lists. With `application: name`, as an application's
  page asks, a target of another application is refused as `:not_found`.
  """
  @spec map(Scope.t() | nil, map(), [{:application, String.t()}]) ::
          {:ok, reading()} | {:error, refusal()}
  def map(scope, params, opts \\ []) when is_map(params) do
    asked = asked(params)
    # The refusals that need no row, and the apex question, come before the decision's
    # transaction, which holds the environment's and the application's rows: the name servers can
    # take seconds to answer.
    named = named(scope, params)
    apex? = apex?(named)

    Audit.decide(
      scope,
      "domain.map",
      [capability: @manage, scope: :platform, details: asked],
      fn -> mapped(scope, params, named, apex?, opts[:application]) end
    )
  end

  defp named(scope, params) do
    with :ok <- allowed(scope),
         {:ok, _values} <- known(),
         {:ok, name} <- Name.normal(params["domain"]),
         :ok <- Name.mappable(name, Settings.current().allowed_domains(), Domain.host()),
         do: {:ok, name}
  end

  defp mapped(scope, params, named, apex?, only) do
    with {:ok, name} <- named,
         :ok <- if(apex?, do: {:error, :apex}, else: :ok),
         :ok <- of_only(params["application"], only),
         {:ok, application, environment} <- target(params),
         {:ok, entry} <- public_entry(application, environment, params["entry"] || "web"),
         :ok <- free(name, application, environment, entry),
         {:ok, mapping} <- inserted(scope, name, application, environment, entry) do
      [reading] = readings([mapping])
      {:ok, reading, details: details(reading)}
    end
  end

  # An application's page maps to that application alone, refused before any row of another one is
  # read or locked. Names compare exactly, as `target/1` looks them up.
  defp of_only(_application, nil), do: :ok
  defp of_only(name, name), do: :ok
  defp of_only(_application, _only), do: {:error, :not_found}

  # What a refusal records of the request: each field cut as any text a caller gives is (D-46).
  defp asked(params) do
    for key <- ["domain", "application", "environment", "entry"],
        is_binary(params[key]),
        into: %{},
        do: {key, Audit.given(params[key])}
  end

  defp details(reading),
    do: %{
      "domain" => reading.name,
      "application" => reading.application,
      "environment" => reading.environment,
      "entry" => reading.entry
    }

  defp allowed(scope), do: if(allowed?(scope), do: :ok, else: {:error, :forbidden})

  defp known do
    case Settings.current().domain_records() do
      :off -> {:error, :not_public}
      :unknown -> {:error, :values_unknown}
      values -> {:ok, values}
    end
  end

  # The application and the environment, under the environment's shared lock, which its removal
  # waits for (D-58), and the application's row, as a deployment takes them.
  defp target(%{"application" => application, "environment" => environment})
       when is_binary(application) and is_binary(environment) do
    with %Environment{} = found <-
           Environments.get_environment_by_name(environment) || {:error, :unknown_environment},
         %Environment{} = locked <-
           Environments.lock_current(found.id) || {:error, :unknown_environment},
         :ok <- production(locked),
         %Application{} = app <-
           Applications.lock_application({:name, application}) ||
             {:error, :unknown_application} do
      {:ok, app, locked}
    end
  end

  defp target(_params), do: {:error, :not_found}

  defp production(%Environment{type: :production}), do: :ok
  defp production(%Environment{}), do: {:error, :not_production}

  defp public_entry(application, environment, entry) when is_binary(entry) do
    if entry in Deployments.public_entries_in_production(application.id, environment.id),
      do: {:ok, entry},
      else: {:error, :not_public_entry}
  end

  defp public_entry(_application, _environment, _entry), do: {:error, :not_public_entry}

  defp free(name, application, environment, entry) do
    cond do
      by_name(name) ->
        {:error, :taken}

      Repo.exists?(
        from m in Mapping,
          where:
            m.application_id == ^application.id and m.environment_id == ^environment.id and
                m.entry == ^entry
      ) ->
        {:error, :entry_taken}

      true ->
        :ok
    end
  end

  # D-155: an apex cannot be a CNAME. Asked only for a name `named/2` let through. A domain whose
  # name servers do not answer in time is mapped, and its check says why it waits.
  defp apex?({:ok, name}) do
    case within(name) do
      nil -> false
      within -> Check.apex(name, within, Ehos.DNS.current()) == true
    end
  end

  defp apex?({:error, _refusal}), do: false

  # The closest allowed domain `name` is under, or nil.
  defp within(name) do
    Settings.current().allowed_domains()
    |> Enum.filter(&Name.under?(name, &1))
    |> Enum.max_by(&String.length/1, fn -> nil end)
  end

  # A mapping made at the same moment for the same domain or entry is refused by its unique index,
  # as `free/4` refuses one made before.
  defp inserted(scope, name, application, environment, entry) do
    now = Ehos.Clock.current().utc_now()

    %Mapping{
      name: name,
      application_id: application.id,
      environment_id: environment.id,
      entry: entry,
      state: :waiting_for_dns,
      mapped_by_id: scope.person.id,
      next_check_at: DateTime.add(now, @first_check_seconds)
    }
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.unique_constraint(:name, name: :domain_mappings_name_index)
    |> Ecto.Changeset.unique_constraint(:entry,
      name: :domain_mappings_application_id_environment_id_entry_index
    )
    |> Repo.insert()
    |> case do
      {:ok, mapping} -> {:ok, Repo.preload(mapping, [:application, :environment])}
      {:error, %Ecto.Changeset{errors: [name: _taken]}} -> {:error, :taken}
      {:error, %Ecto.Changeset{errors: [entry: _taken]}} -> {:error, :entry_taken}
    end
  end

  @doc """
  Removes, as a decision of `scope`, the mapping of the domain `name`. One never switched goes at
  once, and leaves the spec of its application's deployments. A switched one is removed in steps
  (D-155), its row kept meanwhile: the entry's canonical address comes back, the workload rolls
  back to it, then the domain leaves the spec. A mapping being removed already is left as it is.
  The company then deletes its DNS record. Refused, and recorded, as `:forbidden` or
  `:not_found`.
  """
  @spec remove(Scope.t() | nil, term()) :: {:ok, reading()} | {:error, :forbidden | :not_found}
  def remove(scope, name) do
    asked = if is_binary(name), do: %{"domain" => Audit.given(name)}, else: %{}

    Audit.decide(
      scope,
      "domain.remove",
      [capability: @manage, scope: :platform, details: asked],
      fn ->
        with :ok <- allowed(scope),
             {:ok, normal} <- found_name(name),
             %Mapping{} = mapping <- locked(normal) || {:error, :not_found} do
          mapping = Repo.preload(mapping, [:application, :environment])
          [reading] = readings([removed(mapping)])
          {:ok, reading, details: details(reading)}
        end
      end
    )
  end

  defp locked(name), do: Repo.one(from m in Mapping, where: m.name == ^name, lock: "FOR UPDATE")

  defp removed(%Mapping{removal: removal} = mapping) when not is_nil(removal), do: mapping

  defp removed(%Mapping{switched: true} = mapping) do
    removing = mapping |> Ecto.Changeset.change(removal: :canonical) |> Repo.update!()
    :ok = serve(mapping.application_id, mapping.environment_id)
    removing
  end

  defp removed(%Mapping{} = mapping) do
    _deleted = Repo.delete!(mapping)
    :ok = serve(mapping.application_id, mapping.environment_id)
    mapping
  end

  @doc """
  Checks, with `dns`, at most twenty mappings whose DNS check is due, one at a time, each claimed
  first, so that two nodes never check one together: the number checked. They are those waiting
  for DNS, those at *Switching* whose DNS is checked again before the mark, and the switched ones,
  every hour, a removal's steps included, so that a domain lost meanwhile stops sign-in there; what
  each outcome changes is `Ehos.Domains.Progress.checked/4`'s. A mapping whose installation lost
  its public certificates or its values waits.
  """
  @spec check_due(module()) :: non_neg_integer()
  def check_due(dns \\ Ehos.DNS.current()) do
    case known() do
      {:ok, values} -> values |> due_checks(dns) |> Enum.count(& &1)
      {:error, _reason} -> 0
    end
  end

  # The name servers of `edge.<host>` are found once for the whole pass.
  defp due_checks(values, dns) do
    case due() do
      [] ->
        []

      ids ->
        edge = Check.edge(Domain.host(), dns)
        Enum.map(ids, &checked?(&1, values, edge, dns))
    end
  end

  defp due do
    now = Ehos.Clock.current().utc_now()

    Repo.all(
      from m in Mapping,
        where: m.state in @checked and m.next_check_at <= ^now,
        order_by: m.next_check_at,
        limit: @checks_per_pass,
        select: m.id
    )
  end

  defp checked?(id, values, edge, dns) do
    case claimed(id) do
      nil ->
        false

      mapping ->
        # A domain no longer under an allowed one is looked for above it, as any name is.
        result = Check.run(mapping.name, within(mapping.name), edge, values.address, dns)
        :ok = recorded(mapping, result)
        true
    end
  end

  # One statement claims a mapping still due, so of two nodes one checks it.
  defp claimed(id) do
    now = Ehos.Clock.current().utc_now()

    case Repo.update_all(
           from(m in Mapping,
             where: m.id == ^id and m.state in @checked and m.next_check_at <= ^now,
             select: m
           ),
           set: [next_check_at: DateTime.add(now, @claim_seconds)]
         ) do
      {1, [mapping]} -> mapping
      {0, []} -> nil
    end
  end

  # The result is kept only while the mapping is as the check found it, and the spec of its
  # application's deployments follows a move into it or out of it, or a new mark.
  defp recorded(mapping, result) do
    now = Ehos.Clock.current().utc_now()

    if result.outcome == :unknown,
      do: Logger.warning("The DNS of #{mapping.name} was not checked: #{result.error}")

    served = Deployments.served_domains(mapping.application_id, mapping.environment_id)
    changes = Progress.checked(mapping, result.outcome, served, now)

    {:ok, :ok} =
      Repo.transact(fn ->
        {count, _rows} =
          Repo.update_all(
            from(m in Mapping,
              where:
                m.id == ^mapping.id and m.state == ^mapping.state and
                  m.switched == ^mapping.switched
            )
            |> same_removal(mapping.removal),
            set: [check: stored(result), checked_at: now, updated_at: now] ++ changes
          )

        # Each check serves again, which changes the spec only when the check moved the mapping,
        # so that what the addresses EHOS shows read follows Lost, a row written before "lost"
        # was included (#2029).
        if count == 1, do: :ok = serve(mapping.application_id, mapping.environment_id)

        {:ok, :ok}
      end)

    :ok
  end

  defp same_removal(query, nil), do: from(m in query, where: is_nil(m.removal))
  defp same_removal(query, removal), do: from(m in query, where: m.removal == ^removal)

  @doc """
  Moves on, from what the operator last reported (`Ehos.Deployments.served_domains/2`), each
  mapping the cluster can move: at *Issuing*, switched at *Switching*, or being removed, as
  `Ehos.Domains.Progress.next/4` decides; the number moved. Each move is made only while the
  mapping is as it was read, so two nodes passing at once move it once, and the spec of its
  application's deployments follows it.
  """
  @spec advance() :: non_neg_integer()
  def advance do
    now = Ehos.Clock.current().utc_now()

    Repo.all(
      from m in Mapping,
        where:
          m.state == :issuing or (m.state == :switching and m.switched) or not is_nil(m.removal),
        order_by: [m.application_id, m.environment_id, m.name]
    )
    |> Enum.chunk_by(&{&1.application_id, &1.environment_id})
    |> Enum.flat_map(&advanced(&1, now))
    |> Enum.count(& &1)
  end

  defp advanced([first | _] = mappings, now) do
    served = Deployments.served_domains(first.application_id, first.environment_id)

    entries = Deployments.public_entries_in_production(first.application_id, first.environment_id)
    host = Deployments.host_entry(entries)

    for mapping <- mappings,
        change = Progress.next(mapping, served, entry(mapping, host, entries, served), now),
        change != :none,
        do: moved?(mapping, change)
  end

  # An entry the deployment in force no longer serves publicly is gone only once the workload no
  # longer runs with its domain either: a deployment that drops it may still be rolling out.
  defp entry(%Mapping{entry: host}, host, _entries, _served), do: :host

  defp entry(mapping, _host, entries, served) do
    if mapping.entry in entries or Enum.any?(served.available, &(&1["name"] == mapping.name)),
      do: :other,
      else: :gone
  end

  defp moved?(mapping, change) do
    {:ok, moved?} =
      Repo.transact(fn ->
        case Repo.one(
               from m in Mapping,
                 where: m.id == ^mapping.id and m.updated_at == ^mapping.updated_at,
                 lock: "FOR UPDATE"
             ) do
          nil -> {:ok, false}
          unchanged -> {:ok, changed(unchanged, change)}
        end
      end)

    moved?
  end

  defp changed(mapping, :delete) do
    _deleted = Repo.delete!(mapping)
    :ok = serve(mapping.application_id, mapping.environment_id)
    true
  end

  defp changed(mapping, {:update, fields}) do
    _updated = mapping |> Ecto.Changeset.change(fields) |> Repo.update!()
    :ok = serve(mapping.application_id, mapping.environment_id)
    true
  end

  # D-155: from Issuing on, a mapping is in the spec, its mark and its removal with it; a failed one
  # leaves it, so the operator withdraws its route and its certificate.
  defp served?(state), do: state in [:issuing, :switching, :active, :lost]

  # Under a lock of the application and environment until the transaction ends, so that two moves
  # there at once write the domains one after the other, the second reading the first's.
  defp serve(application_id, environment_id) do
    :ok = Deployments.lock_served_domains(application_id, environment_id)

    domains =
      Repo.all(
        from m in Mapping,
          where: m.application_id == ^application_id and m.environment_id == ^environment_id,
          order_by: m.entry
      )
      |> Enum.filter(&served?(&1.state))
      |> Enum.map(
        &%{
          "entry" => &1.entry,
          "name" => &1.name,
          "switched" => &1.switched,
          "removing" => not is_nil(&1.removal),
          "lost" => &1.state == :lost
        }
      )

    Deployments.serve_domains(application_id, environment_id, domains)
  end

  @doc """
  Where a sign-in of the application `application_id` in `environment_id` returns, for its entry
  `entry`, the one `PHX_HOST` names, whose own address is `canonical`: the host its pages are at,
  and the other one it may return to as well while a mapping moves the workload, as
  `Ehos.Domains.Progress.accepted/1` says.
  """
  @spec return_hosts(Ecto.UUID.t(), Ecto.UUID.t(), String.t(), String.t()) ::
          {String.t(), [String.t()]}
  def return_hosts(application_id, environment_id, entry, canonical) do
    mapping =
      Repo.get_by(Mapping,
        application_id: application_id,
        environment_id: environment_id,
        entry: entry
      )

    case Progress.accepted(mapping) do
      :canonical -> {canonical, []}
      :mapped -> {"https://" <> mapping.name, []}
      :both -> {canonical, ["https://" <> mapping.name]}
    end
  end

  defp readings(mappings) do
    labels = mappings |> Enum.map(& &1.mapped_by_id) |> Principals.labels()
    host = Domain.host()

    naming =
      mappings
      |> Enum.filter(&(&1.entry == "web"))
      |> Enum.map(& &1.environment_id)
      |> Deployments.naming_in_sign_in()

    for mapping <- mappings do
      %{
        name: mapping.name,
        application: mapping.application.name,
        environment: mapping.environment.name,
        entry: mapping.entry,
        state: mapping.state,
        removing: not is_nil(mapping.removal),
        failure: mapping.failure,
        mapped_by: label(labels, mapping.mapped_by_id),
        mapped_at: mapping.inserted_at,
        record: record(mapping.name, host),
        check: loaded(mapping.check),
        checked_at: mapping.checked_at,
        next_check_at: mapping.next_check_at,
        named_by:
          if(mapping.entry == "web",
            do: Map.get(naming, {mapping.environment_id, mapping.application.name}, []),
            else: []
          )
      }
    end
  end

  @doc """
  The record the company makes for the domain `name` on an installation whose console is at
  `host`.

      iex> Ehos.Domains.record("ledger.client.example", "ehos.client.example")
      %{name: "ledger.client.example", type: "CNAME", value: "edge.ehos.client.example."}
  """
  @spec record(String.t(), String.t()) :: dns_record()
  def record(name, host), do: %{name: name, type: "CNAME", value: "edge.#{host}."}

  defp label(labels, id) do
    case Map.fetch(labels, id) do
      {:ok, %{label: label}} -> label
      :error -> nil
    end
  end

  defp stored(result) do
    %{
      "outcome" => Atom.to_string(result.outcome),
      "reason" => result.reason && Atom.to_string(result.reason),
      "found" => result.found,
      "error" => result.error
    }
  end

  @outcomes %{"agrees" => :agrees, "disagrees" => :disagrees, "unknown" => :unknown}
  @reasons Map.new(
             ~w(apex missing other_target not_cname edge_address aaaa no_answer)a,
             &{Atom.to_string(&1), &1}
           )

  defp loaded(%{"outcome" => outcome} = check) when is_map_key(@outcomes, outcome) do
    %{
      outcome: @outcomes[outcome],
      reason: @reasons[check["reason"]],
      found: check["found"] || [],
      error: check["error"]
    }
  end

  defp loaded(_check), do: nil
end
