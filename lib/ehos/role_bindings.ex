defmodule Ehos.RoleBindings do
  @moduledoc """
  Binds roles to principals, and removes them, in the console (D-31).

  A binding is refused unless the binder holds `ehos.role_binding.manage` over a scope that
  contains the binding's. Beyond that:

  - **A platform role** (`ehos.…`) is refused unless the binder also holds, in that scope, every
    capability it grants. Without this an application administrator could make themselves
    `ehos.administrator` of their application. This is Kubernetes RBAC's escalation rule.
  - **An application role** is bound in one application × environment (P-6). Its namespace must be
    that application's name, and it must be a role of the version in force there.
    `ehos.role_binding.manage` over that scope is enough: nobody holds an application's
    capabilities before its first binding, so requiring them would leave the role unbindable.
    This is how the rule above reads for application roles.
  - **An agent** is never bound a role that grants a capability its owner does not hold in that
    scope, platform or application alike (FM-18).

  - **A role binding to a production environment's data**, of `ehos.data_reader` or
    `ehos.data_writer` in a production environment, has an end and its binder's reason, and no
    other role binding has either (D-203). Bound again, it gets the new end, reason and binder.

  A binding names a role, and an application role means what the version in force says. When a
  later version drops the role, the binding stays and grants nothing, and it is listed as gone.

  Every decision, a refusal as well as a binding, is in the audit record.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Agents,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Clock,
      Ehos.DataAccess,
      Ehos.Environments,
      Ehos.Repo
    ]

  import Ecto.Query, warn: false

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Agents
  alias Ehos.Agents.Agent
  alias Ehos.Applications
  alias Ehos.Applications.{Application, Manifest}
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Authority.Principal
  alias Ehos.Authority.RoleBinding
  alias Ehos.DataAccess.Settings
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.Repo

  @manage "ehos.role_binding.manage"
  @administrator "ehos.administrator"

  # D-203: a role binding to production data lasts at least an hour, and its reason is one line.
  @min_duration 3_600
  @reason_length 10..500
  @reason_max_bytes 2_000
  @not_one_line ~r/[\p{C}\x{2028}\x{2029}]/u
  # D-203: the reason of an end the release command gives a role binding made before ends existed.
  @upgrade_reason "Bound before bindings at production had an end (D-203)"

  @type refusal ::
          :forbidden
          | :escalation
          | :beyond_owner
          | :unknown_principal
          | :unknown_scope
          | :unknown_role
          | :needs_environment
          | :wrong_application
          | :not_in_force
          | :already_bound
          | :platform_only
          | :production_only
          | :environment_only
          | :not_its_environment
          | :not_found
          | :reason_required
          | :invalid_reason
          | :invalid_duration
          | :not_expiring

  @typedoc """
  What a role binding to a production environment's data is given (D-203): `duration`, in
  seconds, the installation's default when absent, and `reason`, its binder's words. Each is what
  the caller sent, checked by the decision; neither is given for any other role binding.
  """
  @type terms :: %{optional(:duration) => term(), optional(:reason) => term()}

  @typedoc """
  A binding as the console lists it: `gone?` when the version in force no longer has its role, and
  `beyond_owner?` when it is an agent's and grants something its owner does not hold there, which
  the agent then does not hold either (D-47). `included_by` is another binding of the same
  principal, among those listed, whose platform role includes this one where it holds, so this one
  adds nothing (`included_by/3`). `granted_by` labels who made it, nil when the release
  command did; `grant` is set for one a person made through their application (D-112): the role of
  theirs whose rule named it, and the application. `from_template` names the environment template
  whose role entry made it (D-161), and then `granted_by` is who set that entry.
  """
  @type listed :: %{
          binding: RoleBinding.t(),
          principal: String.t(),
          kind: :person | :agent | :workload | :deployment_identity,
          gone?: boolean(),
          beyond_owner?: boolean(),
          included_by: RoleBinding.t() | nil,
          granted_by: String.t() | nil,
          grant: %{rule: String.t(), through: String.t()} | nil,
          from_template: String.t() | nil
        }

  ## Binding

  @doc """
  Binds `role` to the principal `principal_id` at `binding_scope`, for a binder who may. The id
  and the scope come from the console, so either may name nothing.

  Where an environment template's role entry made the same role binding, it is taken over: its
  origin is cleared, the binder becomes who granted it, and the audit row names the template, so
  it is a rule to grant by from now on (D-161, rule 5). Bound already by hand, it is refused
  `:already_bound`.

  A role binding of `ehos.data_reader` or `ehos.data_writer` in a production environment takes
  `terms` (D-203): its reason is required (`:reason_required`), from 10 to 500 code points after
  trimming, on one line and with no character of Unicode's category C (`:invalid_reason`); its
  duration is the installation's default when none is given, or a whole number of seconds from an
  hour to the installation's maximum (`:invalid_duration`), and its end counts from now. Bound
  again, the same row gets the new end, reason and binder, and the audit row the ones it replaced.
  Terms given for any other role binding are refused `:not_expiring`.
  """
  @spec bind(Scope.t() | nil, String.t(), String.t(), Authority.scope(), terms()) ::
          {:ok, RoleBinding.t()} | {:error, refusal()}
  def bind(scope, principal_id, role, binding_scope, terms \\ %{}) when is_binary(role),
    # D-46: until it is found to be a role, it is only what the console sent.
    do: decide(scope, principal_id, role, binding_scope, terms, %{"role" => Audit.given(role)})

  defp decide(scope, principal_id, role, binding_scope, terms, details) do
    entry = [
      capability: @manage,
      scope: binding_scope,
      subject_id: principal_id,
      details: details
    ]

    Audit.decide(scope, "role_binding.bind", entry, fn ->
      # D-47: taken before any check, so the binder's own bindings cannot go while they are relied on.
      :ok = Authority.lock_bindings()
      bind_decided(scope && scope.person, principal_id, role, binding_scope, terms)
    end)
  end

  @doc """
  As `bind/4`, with the scope named as EHOS's API names it (Stage 7, step 9, #340): an application
  and an environment by their names, the environment only with the application, and neither for
  the whole platform. `terms` are as `bind/5` takes them.

  Someone who manages bindings nowhere is refused before any name is looked up, and recorded with
  what they gave (D-46). A name that names nothing is told apart from a refusal only for someone
  who manages bindings at the whole platform, as the application page tells an unknown name only
  to someone who could see every application.
  """
  @spec bind_named(
          Scope.t() | nil,
          String.t(),
          String.t(),
          String.t() | nil,
          String.t() | nil,
          terms()
        ) :: {:ok, RoleBinding.t()} | {:error, refusal()}
  def bind_named(scope, principal_id, role, application, environment, terms \\ %{})
      when is_binary(role) and (is_binary(application) or is_nil(environment)) do
    given =
      %{
        "principal" => principal_id,
        "role" => role,
        "application" => application,
        "environment" => environment
      }
      |> Map.reject(fn {_key, value} -> is_nil(value) end)
      |> Map.new(fn {key, value} -> {key, Audit.given(value)} end)

    with :ok <- may_manage(scope, "role_binding.bind", given),
         {:ok, binding_scope} <- named_scope(scope, principal_id, application, environment, given) do
      # #1689: recorded as a name that is none is, so the binder's own record does not tell which.
      decide(scope, principal_id, role, binding_scope, terms, given)
    end
  end

  defp named_scope(_scope, _principal_id, nil, nil, _given), do: {:ok, :platform}

  defp named_scope(scope, principal_id, application, environment, given) do
    with %Application{id: application_id} <- Applications.get_application_by_name(application),
         {:ok, environment} <- named_environment(environment),
         # D-98, #654: by name, another application's preview is no environment of this one's,
         # refused as a name that is none, so naming one tells nothing of whether it exists.
         true <- is_nil(environment) or Environments.of_application?(environment, application_id) do
      application_scope(application_id, environment)
    else
      _nothing -> unknown_scope(scope, principal_id, given)
    end
  end

  defp application_scope(application_id, nil), do: {:ok, {:application, application_id}}

  defp application_scope(application_id, %Environment{id: environment_id}),
    do: {:ok, {:application, application_id, environment_id}}

  defp named_environment(nil), do: {:ok, nil}

  defp named_environment(name) do
    case Environments.get_environment_by_name(name) do
      nil -> :error
      environment -> {:ok, environment}
    end
  end

  defp unknown_scope(scope, principal_id, given) do
    reason =
      if Authority.allowed?(scope && scope.person, @manage, :platform),
        do: :unknown_scope,
        else: :forbidden

    _ =
      Audit.refused(scope, "role_binding.bind", reason,
        capability: @manage,
        subject_id: principal_id,
        details: given
      )

    {:error, reason}
  end

  @doc """
  `:ok` when `scope` holds `ehos.role_binding.manage` anywhere, asked before anything is looked up
  by a name or an id the caller gave, so someone who manages no binding learns nothing of which
  exist; otherwise the refusal is recorded as `action`, with what the caller gave as `details`, each
  value cut as `Ehos.Audit.given/1` cuts it, and `{:error, :forbidden}`. The decision asks again,
  over the binding's own scope.
  """
  @spec may_manage(Scope.t() | nil, Audit.action(), map()) :: :ok | {:error, :forbidden}
  def may_manage(scope, action, details) do
    if manages_anywhere?(scope) do
      :ok
    else
      details = Map.new(details, fn {key, value} -> {key, Audit.given(value)} end)
      _ = Audit.refused(scope, action, :forbidden, capability: @manage, details: details)
      {:error, :forbidden}
    end
  end

  defp manages_anywhere?(scope), do: Authority.scopes(scope && scope.person, @manage) != []

  defp bind_decided(binder, principal_id, role, binding_scope, terms) do
    with :ok <- manages(binder, binding_scope),
         {:ok, binding_scope} <- existing_scope(binding_scope),
         {:ok, principal} <- fetch_principal(principal_id),
         {:ok, kind, capabilities, in_force} <- role_capabilities(role, binding_scope) do
      binder
      |> bind_role(principal, role, {kind, capabilities, in_force}, binding_scope, terms)
      |> whole_role(role)
    end
  end

  # A role that EHOS holds, in its catalogue or in the version in force, is kept whole.
  defp whole_role({:ok, binding, more}, role),
    do:
      {:ok, binding,
       Keyword.update(more, :details, %{"role" => role}, &Map.put(&1, "role", role))}

  defp whole_role({:error, reason}, role), do: {:error, reason, details: %{"role" => role}}

  defp bind_role(binder, principal, role, {kind, capabilities, in_force}, binding_scope, terms) do
    with :ok <- not_escalating(binder, kind, capabilities, binding_scope),
         :ok <- within_owner(principal, kind, capabilities, binding_scope, in_force),
         {:ok, ends} <- ends(expiring_at?(role, binding_scope), terms) do
      place(ends, binder, principal, role, ids(binding_scope))
    end
  end

  defp place(nil, binder, principal, role, {application_id, environment_id} = ids) do
    principal.id
    |> from_template(role, application_id, environment_id)
    |> by_hand(binder, principal, role, ids)
  end

  defp place(ends, binder, principal, role, ids) do
    principal.id
    |> bound_already(role, ids)
    |> expiring(binder, principal, role, ids, ends)
    |> with_ends(ends)
  end

  @doc """
  How long a role binding to a production environment's data lasts, in seconds, as the chart
  says: when its binder gives no time, and at most (D-203).
  """
  @spec production_durations() :: Settings.production_binding()
  def production_durations, do: Settings.current().production_binding()

  @doc """
  Removes every role binding whose end is `now` or earlier, and records `role_binding.expire` for
  each, as the governance plane's own decision (D-203). It reads first, without a lock, whether
  any has ended; only then does it take D-47's lock and delete, in one transaction, the rows whose
  end has still passed, so a role binding extended between the read and the delete stays, and two
  nodes remove and record each one once. `Ehos.RoleBindings.Expirer` calls it every minute.
  Returns the role bindings it removed.
  """
  @spec expire_ended(DateTime.t()) :: {:ok, [RoleBinding.t()]}
  def expire_ended(now) do
    now = DateTime.truncate(now, :second)
    ended = from b in RoleBinding, where: not is_nil(b.expires_at) and b.expires_at <= ^now

    if Repo.exists?(ended),
      do: Repo.transact(fn -> removed(ended) end),
      else: {:ok, []}
  end

  defp removed(ended) do
    :ok = Authority.lock_bindings()
    {_count, removed} = Repo.delete_all(from(b in ended, select: b))

    for binding <- removed do
      _event =
        Audit.allowed!(Scope.governance(), "role_binding.expire",
          scope: scope_of(binding),
          subject_id: binding.principal_id,
          details: %{
            "binding_id" => binding.id,
            "role" => binding.role,
            "expires_at" => DateTime.to_iso8601(binding.expires_at),
            "reason" => binding.reason
          }
        )
    end

    {:ok, removed}
  end

  @doc """
  Gives each role binding of `ehos.data_reader` or `ehos.data_writer` in a production environment
  that has no end the installation's default end, counted from now, and a reason that says why,
  and records `role_binding.expire_set` for each (D-203). The release command runs it after the
  migrations, on every start of a governance plane, so a role binding made before ends existed gets
  one. One that an older pod makes during a rolling upgrade, after the last new pod started, gets
  one at the next start; until then it grants nothing, since `Ehos.Authority.allowed_by_name?/3`
  counts no role binding without an end.

  It is one update under D-47's lock with its records in the same transaction: two pods starting
  together record each role binding once, and a role binding that has an end keeps it. Returns how
  many got one.
  """
  @spec end_unended_production() :: {:ok, non_neg_integer()}
  def end_unended_production do
    %{default_duration: duration} = production_durations()

    Repo.transact(fn ->
      :ok = Authority.lock_bindings()
      expires_at = DateTime.add(DateTime.utc_now(:second), duration, :second)

      production =
        for %Environment{type: :production, id: id} <- Environments.list_environments(), do: id

      # An update_all, not a changeset per row: its `where` decides against a pod doing the same.
      {count, ended} =
        Repo.update_all(
          from(b in RoleBinding,
            where: b.role in ^Authority.production_data_roles(),
            where: is_nil(b.expires_at),
            where: b.environment_id in ^production,
            select: b
          ),
          set: [expires_at: expires_at, reason: @upgrade_reason]
        )

      for binding <- ended do
        _event =
          Audit.allowed!(Scope.release(), "role_binding.expire_set",
            scope: scope_of(binding),
            subject_id: binding.principal_id,
            details: %{
              "role" => binding.role,
              "expires_at" => DateTime.to_iso8601(expires_at),
              "reason" => @upgrade_reason
            }
          )
      end

      {:ok, count}
    end)
  end

  @doc """
  Whether a role binding of `role` in `environment` ends and has a reason: `ehos.data_reader` or
  `ehos.data_writer` in a production environment (D-203).
  """
  @spec expiring?(String.t(), Environment.t()) :: boolean()
  def expiring?(role, %Environment{type: type}),
    do: type == :production and expiring_role?(role)

  @doc """
  When `binding` ends (D-203): `:never` for one that has no end and needs none; `:no_end` for a
  data role's in a production environment that has none, and so opens no data; otherwise its end,
  `:ended` once it has passed as `Ehos.Authority.ended?/1` decides. Its environment is preloaded.
  """
  @spec ends(RoleBinding.t()) ::
          :never | :no_end | {:ends, DateTime.t()} | {:ended, DateTime.t()}
  def ends(%RoleBinding{expires_at: nil, environment: %Environment{} = environment} = binding),
    do: if(expiring?(binding.role, environment), do: :no_end, else: :never)

  def ends(%RoleBinding{expires_at: nil}), do: :never

  def ends(%RoleBinding{expires_at: at}),
    do: if(Authority.ended?(at), do: {:ended, at}, else: {:ends, at})

  @doc """
  Whether `role` is one whose role binding in a production environment ends and has a reason
  (D-203): `ehos.data_reader` or `ehos.data_writer`.
  """
  @spec expiring_role?(String.t()) :: boolean()
  def expiring_role?(role), do: role in Authority.production_data_roles()

  # D-203: only these two roles, bound in one production environment, end and have a reason.
  defp expiring_at?(role, {:application, _application, %Environment{} = environment}),
    do: expiring?(role, environment)

  defp expiring_at?(_role, _binding_scope), do: false

  # The end and the reason a role binding is given, or nil for one that has neither.
  defp ends(false, terms) do
    if Map.get(terms, :duration) == nil and Map.get(terms, :reason) == nil,
      do: {:ok, nil},
      else: {:error, :not_expiring}
  end

  defp ends(true, terms) do
    with {:ok, reason} <- reason(Map.get(terms, :reason)),
         {:ok, duration} <- duration(Map.get(terms, :duration), production_durations()) do
      expires_at =
        DateTime.utc_now() |> DateTime.add(duration, :second) |> DateTime.truncate(:second)

      {:ok, %{expires_at: expires_at, reason: reason}}
    end
  end

  defp reason(reason) when is_binary(reason) do
    trimmed = String.trim(reason)

    cond do
      trimmed == "" -> {:error, :reason_required}
      # Bounded before it is counted: 500 code points are at most 2000 bytes, and a request may
      # carry megabytes, counted under D-47's lock.
      byte_size(trimmed) > @reason_max_bytes -> {:error, :invalid_reason}
      # Code points, as D-203 counts them, not graphemes.
      length(String.to_charlist(trimmed)) not in @reason_length -> {:error, :invalid_reason}
      Regex.match?(@not_one_line, trimmed) -> {:error, :invalid_reason}
      true -> {:ok, trimmed}
    end
  end

  defp reason(nil), do: {:error, :reason_required}
  defp reason(_reason), do: {:error, :invalid_reason}

  defp duration(nil, %{default_duration: default}), do: {:ok, default}

  defp duration(duration, %{max_duration: max})
       when is_integer(duration) and duration in @min_duration..max//1,
       do: {:ok, duration}

  defp duration(_duration, _settings), do: {:error, :invalid_duration}

  # The role binding of the same principal, role and environment, whether its end has passed or
  # not: one that ended and is not removed yet never blocks binding again.
  defp bound_already(principal_id, role, {application_id, environment_id}) do
    Repo.one(
      from b in RoleBinding,
        where:
          b.principal_id == ^principal_id and b.role == ^role and
            b.application_id == ^application_id and b.environment_id == ^environment_id
    )
  end

  defp expiring(nil, binder, principal, role, {application_id, environment_id}, ends) do
    %RoleBinding{
      principal_id: principal.id,
      role: role,
      application_id: application_id,
      environment_id: environment_id,
      granted_by_id: binder.id,
      expires_at: ends.expires_at,
      reason: ends.reason
    }
    |> Repo.insert!()
    |> ended(expire_pending_links(principal))
  end

  # D-203: bound again, the same row gets the new end, reason and binder, matched by the row read
  # under D-47's lock: the removal of its environment deletes it under the environment's row alone,
  # so a row gone since it was read is refused, not raised.
  defp expiring(%RoleBinding{} = binding, binder, _principal, _role, _ids, ends) do
    Repo.update_all(
      from(b in RoleBinding, where: b.id == ^binding.id),
      set: [expires_at: ends.expires_at, reason: ends.reason, granted_by_id: binder.id]
    )
    |> taken_over(
      %{
        binding
        | expires_at: ends.expires_at,
          reason: ends.reason,
          granted_by_id: binder.id,
          extended: true
      },
      %{
        "replaced_expires_at" => binding.expires_at && DateTime.to_iso8601(binding.expires_at),
        "replaced_reason" => binding.reason,
        "replaced_granted_by" => binding.granted_by_id
      }
    )
  end

  # The audit row keeps the end and the reason, so they outlive the role binding.
  defp with_ends({:ok, binding, more}, ends) do
    said = %{"expires_at" => DateTime.to_iso8601(ends.expires_at), "reason" => ends.reason}
    {:ok, binding, Keyword.update(more, :details, said, &Map.merge(&1, said))}
  end

  defp with_ends(refused, _ends), do: refused

  # D-161, rule 5: the role binding a template's role entry made for the same principal, role and
  # environment, which a binding by hand takes over. Only an environment has one.
  defp from_template(_principal_id, _role, _application_id, nil), do: nil

  defp from_template(principal_id, role, application_id, environment_id) do
    Repo.one(
      from b in RoleBinding,
        where:
          b.principal_id == ^principal_id and b.role == ^role and
            b.application_id == ^application_id and b.environment_id == ^environment_id and
            not is_nil(b.from_template_id),
        preload: :from_template
    )
  end

  # Bound by hand over a template's role binding: its origin is cleared and the binder becomes
  # who granted it, so it counts as a rule to grant by from now on, and the template is recorded.
  # Its person had joined when it was made, so no sign-in link of theirs is pending. Updated where
  # it still has its origin: an unbinding takes D-47's lock, which this decision holds, but the
  # removal of the environment deletes it under the environment's row alone, so a row gone since it
  # was read is refused, not raised.
  defp by_hand(%RoleBinding{from_template: template} = binding, binder, _principal, _role, _ids) do
    Repo.update_all(
      from(b in RoleBinding, where: b.id == ^binding.id and not is_nil(b.from_template_id)),
      set: [from_template_id: nil, granted_by_id: binder.id]
    )
    |> taken_over(
      %{binding | from_template_id: nil, from_template: nil, granted_by_id: binder.id},
      %{
        "cleared_template" => template.name,
        "cleared_template_id" => template.id,
        "cleared_set_by" => binding.granted_by_id
      }
    )
  end

  defp by_hand(nil, binder, principal, role, {application_id, environment_id}) do
    %RoleBinding{
      principal_id: principal.id,
      role: role,
      application_id: application_id,
      environment_id: environment_id,
      granted_by_id: binder.id
    }
    |> Ecto.Changeset.change()
    # PostgreSQL cut the index's name to 63 characters, so it is matched by its start.
    |> Ecto.Changeset.unique_constraint(:role,
      name: :role_bindings_principal_id_role_application_id_environment_id,
      match: :prefix
    )
    |> Repo.insert()
    |> case do
      {:ok, binding} -> ended(binding, expire_pending_links(principal))
      {:error, %Ecto.Changeset{}} -> {:error, :already_bound}
    end
  end

  defp taken_over({1, _}, binding, details), do: {:ok, binding, details: details}
  defp taken_over({0, _}, _binding, _details), do: {:error, :not_found}

  # D-47: a role bound to someone who has not joined would reach them through a sign-in link handed
  # out before. Ended whatever the mail setting is now, since it can differ from the one the link
  # was handed out under.
  defp expire_pending_links(%Principal{kind: :person, id: person_id}),
    do: Accounts.end_pending_sign_in_links(person_id)

  defp expire_pending_links(_agent), do: 0

  # The binding says how many links it ended, and so does its row in the audit record.
  defp ended(binding, 0), do: {:ok, binding, []}

  defp ended(binding, expired),
    do:
      {:ok, %{binding | sign_in_links_ended: expired},
       details: %{"sign_in_links_expired" => expired}}

  defp manages(binder, binding_scope) do
    if valid_scope?(binding_scope) and Authority.allowed?(binder, @manage, binding_scope),
      do: :ok,
      else: {:error, :forbidden}
  end

  defp valid_scope?(:platform), do: true

  defp valid_scope?({:application, application_id}), do: uuid?(application_id)

  defp valid_scope?({:application, application_id, environment_id}),
    do: uuid?(application_id) and uuid?(environment_id)

  defp valid_scope?(_scope), do: false

  # Only the text form: Ecto.UUID.cast/1 also takes any 16 bytes as a UUID's raw form, which the
  # console never sends and a row could not keep as text.
  defp uuid?(id),
    do: is_binary(id) and byte_size(id) == 36 and match?({:ok, _}, Ecto.UUID.cast(id))

  # The application and the environment are loaded, so the role's namespace can be checked.
  defp existing_scope(:platform), do: {:ok, :platform}

  defp existing_scope({:application, application_id}) do
    case Repo.get(Application, application_id) do
      nil -> {:error, :unknown_scope}
      application -> {:ok, {:application, application}}
    end
  end

  # D-58: an environment is shared-locked, so a removal cannot pass between this check and the
  # binding, and a removed one is no scope. D-98, #654: another application's ephemeral
  # environment holds nothing of this one, so no binding of it is made there.
  defp existing_scope({:application, application_id, environment_id}) do
    with %Application{} = application <- Repo.get(Application, application_id),
         %Environment{} = environment <- Environments.lock_current(environment_id),
         true <- Environments.of_application?(environment, application.id) do
      {:ok, {:application, application, environment}}
    else
      nil -> {:error, :unknown_scope}
      false -> {:error, :not_its_environment}
    end
  end

  defp fetch_principal(id) do
    with true <- uuid?(id),
         %Principal{} = principal <- Repo.get(Principal, id) do
      bindable(principal)
    else
      _ -> {:error, :unknown_principal}
    end
  end

  defp bindable(%Principal{kind: :person} = principal), do: enabled(principal)
  defp bindable(%Principal{kind: :agent, id: id}), do: enabled_owner(Repo.get!(Agent, id))
  # D-81: a workload holds only a people manager's agreement, never a role.
  defp bindable(%Principal{kind: :workload}), do: {:error, :unknown_principal}
  # D-110: a deployment identity's reach is fixed by its kind; no administrator widens it.
  defp bindable(%Principal{kind: :deployment_identity}), do: {:error, :unknown_principal}
  # D-EI: a recipient of the `ei` role reads what the export documents in force export, and the
  # domain feeds of the applications that export; no role widens it.
  defp bindable(%Principal{kind: :recipient}), do: {:error, :unknown_principal}

  # #714: a disabled person holds nothing, and is bound nothing that would come into force once
  # they are enabled again; refused as no one, with no refusal of its own.
  defp enabled(%Principal{id: id} = principal) do
    if Person.disabled?(Repo.get!(Person, id)),
      do: {:error, :unknown_principal},
      else: {:ok, principal}
  end

  # #726: nor is an agent whose owner is disabled, since it can hold only what its owner holds.
  defp enabled_owner(%Agent{owner_id: owner_id} = agent) do
    if Person.disabled?(Repo.get!(Person, owner_id)),
      do: {:error, :unknown_principal},
      else: {:ok, agent}
  end

  defp role_capabilities("ehos." <> _ = role, binding_scope) do
    case Map.fetch(Authority.roles(), role) do
      {:ok, capabilities} -> placed(role, binding_scope, capabilities)
      :error -> {:error, :unknown_role}
    end
  end

  defp role_capabilities(role, {:application, application, environment}) do
    cond do
      not String.contains?(role, ".") ->
        {:error, :unknown_role}

      namespace(role) != application.name ->
        {:error, :wrong_application}

      # D-48: only a role a manifest may declare now is bound. A version stored before the limit
      # is not validated again, and a role of it over 255 characters would also crash the insert.
      String.length(role) > Manifest.max_name(application.name) ->
        {:error, :unknown_role}

      true ->
        # The roles in force are read once, and the owner's check uses them too.
        in_force = in_force(application.id, environment.id)

        case Map.fetch(in_force, role) do
          {:ok, capabilities} -> {:ok, :application, capabilities, in_force}
          :error -> {:error, :not_in_force}
        end
    end
  end

  # P-6: an application role is bound in one environment, never at a wider scope.
  defp role_capabilities(_role, _binding_scope), do: {:error, :needs_environment}

  # A platform role is refused where it holds nothing, or more than it may.
  defp placed(role, binding_scope, capabilities) do
    cond do
      binding_scope != :platform and Authority.platform_only?(role) ->
        {:error, :platform_only}

      outside_production?(binding_scope) and Authority.production_only?(role) ->
        {:error, :production_only}

      not match?({:application, _application, _environment}, binding_scope) and
          Authority.environment_only?(role) ->
        {:error, :environment_only}

      true ->
        {:ok, :platform, capabilities, nil}
    end
  end

  # D-105: one environment that is not production, where approving a promotion holds nothing.
  defp outside_production?({:application, _application, %Environment{type: type}}),
    do: type != :production

  defp outside_production?(_binding_scope), do: false

  @doc "The part of a role's name before its first dot: `ehos`, or the application it belongs to."
  @spec namespace(String.t()) :: String.t()
  def namespace(role), do: role |> String.split(".", parts: 2) |> hd()

  defp in_force(application_id, environment_id),
    do: Applications.roles_in_force(application_id, environment_id) || %{}

  defp not_escalating(_binder, :application, _capabilities, _binding_scope), do: :ok

  defp not_escalating(binder, :platform, capabilities, binding_scope) do
    if holds_all?(binder, capabilities, authority_scope(binding_scope)),
      do: :ok,
      else: {:error, :escalation}
  end

  @doc """
  Where `binder` may bind each platform role without raising anyone above themselves (FM-17): a
  function of the role and a scope, by ids, true where they hold every capability it grants. The
  bindings page offers a platform role only there; `bind/4` decides, and records. The binder's
  scopes are read once per capability, however many roles and scopes are asked about.
  """
  @spec within_binder(Person.t() | nil) :: (String.t(), Authority.scope() -> boolean())
  def within_binder(binder) do
    roles = Authority.roles()

    held =
      roles
      |> Map.values()
      |> List.flatten()
      |> Enum.uniq()
      |> Map.new(&{&1, Authority.scopes(binder, &1)})

    fn role, scope ->
      case Map.fetch(roles, role) do
        {:ok, capabilities} -> Enum.all?(capabilities, &held_at?(held, &1, scope))
        :error -> false
      end
    end
  end

  defp held_at?(held, capability, scope),
    do: Enum.any?(Map.fetch!(held, capability), &Authority.contains?(&1, scope))

  defp holds_all?(binder, capabilities, scope),
    do: Enum.all?(capabilities, &Authority.allowed?(binder, &1, scope))

  # FM-18: an agent never holds more than its owner, whatever its role's kind. An agent of a
  # disabled owner is refused before this, as no one (#726).
  defp within_owner(%Agent{owner_id: owner_id}, kind, capabilities, binding_scope, in_force) do
    owner = Repo.get!(Person, owner_id)

    if Enum.all?(capabilities, owner_holds(owner, kind, binding_scope, in_force)),
      do: :ok,
      else: {:error, :beyond_owner}
  end

  defp within_owner(_person, _kind, _capabilities, _binding_scope, _in_force), do: :ok

  # What `holds?/3` says of the owner. An application role's capabilities are checked against
  # what the owner is bound there, read once from the roles already in hand, not once per
  # capability; the owner is a person, whose own capabilities no one else's narrow.
  defp owner_holds(owner, :application, {:application, application, environment}, in_force) do
    held = bound_capabilities(owner, application.id, environment.id, in_force)
    &MapSet.member?(held, &1)
  end

  defp owner_holds(owner, :platform, binding_scope, nil),
    do: &holds?(owner, &1, authority_scope(binding_scope))

  defp authority_scope(:platform), do: :platform
  defp authority_scope({:application, application}), do: {:application, application.id}

  defp authority_scope({:application, application, environment}),
    do: {:application, application.id, environment.id}

  defp ids(:platform), do: {nil, nil}
  defp ids({:application, application}), do: {application.id, nil}
  defp ids({:application, application, environment}), do: {application.id, environment.id}

  ## Holding

  @doc """
  Whether `principal` holds `capability` at `scope`.

  A platform capability is held as `Ehos.Authority.allowed?/3` says. An application's capability
  is held only in one application × environment, through a binding there whose role grants it in
  the version in force (D-32): a binding in one environment holds nothing in another (P-6).
  """
  @spec holds?(Authority.principal() | nil, String.t(), Authority.scope()) :: boolean()
  def holds?(principal, "ehos." <> _ = capability, scope),
    do: Authority.allowed?(principal, capability, scope)

  def holds?(principal, capability, {:application, application_id, environment_id}),
    do: capability in application_capabilities(principal, application_id, environment_id)

  def holds?(_principal, _capability, _scope), do: false

  @doc """
  The application's capabilities `principal` holds in the environment: the union of what the
  version in force grants the roles bound to them there (D-31). A disabled person holds none, and
  an agent holds only those its owner holds there too (FM-18, D-47).
  """
  @spec application_capabilities(Authority.principal() | nil, Ecto.UUID.t(), Ecto.UUID.t()) ::
          MapSet.t(String.t())
  def application_capabilities(principal, application_id, environment_id),
    do:
      grants(
        principal,
        application_id,
        environment_id,
        in_force(application_id, environment_id)
      )

  @doc """
  As `application_capabilities/3`, against `authority`, the authority form of the version in force
  there as `Ehos.Applications.in_force_authority/2` read it, or nil when none is: who reads the
  version once can say what it grants and describe it from the same read (#184). What a role grants
  comes from that form only (D-32). No version in force is `nil`, not an empty map.
  """
  @spec application_capabilities(
          Authority.principal() | nil,
          Ecto.UUID.t(),
          Ecto.UUID.t(),
          map() | nil
        ) :: MapSet.t(String.t())
  def application_capabilities(principal, application_id, environment_id, authority) do
    in_force = if authority, do: Applications.roles(authority), else: %{}
    grants(principal, application_id, environment_id, in_force)
  end

  defp grants(principal, application_id, environment_id, in_force) do
    bound = bound_capabilities(principal, application_id, environment_id, in_force)

    case Authority.owner(principal) do
      nil ->
        bound

      owner ->
        MapSet.intersection(
          bound,
          bound_capabilities(owner, application_id, environment_id, in_force)
        )
    end
  end

  defp bound_capabilities(principal, application_id, environment_id, in_force),
    do: principal |> application_roles(application_id, environment_id) |> granted_by(in_force)

  # What `roles` grant, by the roles in force there.
  defp granted_by(roles, in_force) do
    for role <- roles,
        capability <- Map.get(in_force, role, []),
        into: MapSet.new(),
        do: capability
  end

  @doc """
  The application's roles bound to `principal` in the environment, sorted, whether or not the
  version in force still has them. A disabled person has none.
  """
  @spec application_roles(Authority.principal() | nil, Ecto.UUID.t(), Ecto.UUID.t()) ::
          [String.t()]
  def application_roles(nil, _application_id, _environment_id), do: []

  def application_roles(%{id: principal_id}, application_id, environment_id) do
    Repo.all(
      from b in held_application_roles([principal_id], application_id, environment_id),
        order_by: b.role,
        select: b.role
    )
  end

  @doc """
  The ids of the people bound, in the environment, at least one role of the application that the
  version in force there declares (D-259), as a query for `Ehos.People` to narrow the directory by
  and page. The version is read when the query is built. An agent is none of them, and neither is a
  disabled person, who has no roles. With no version in force it finds nobody.
  """
  # A query and not ids, so that one statement filters, orders and pages the directory however many
  # people the application has: under 1 ms with 120,000 role bindings (#2914).
  @spec people_with_role(Ecto.UUID.t(), Ecto.UUID.t()) :: Ecto.Query.t()
  def people_with_role(application_id, environment_id) do
    declared = application_id |> in_force(environment_id) |> Map.keys()

    from [b, p] in held_application_roles(application_id, environment_id),
      where: b.role in ^declared and not is_nil(p.id),
      select: p.id
  end

  @doc """
  The ids of the people whose roles in the environment grant every one of `capabilities`, whichever
  of their roles grants each (D-259), as a query for `Ehos.People` to narrow, as
  `people_with_role/2` is, or the capabilities that the version in force there does not declare, a
  platform capability included. What it declares and what its roles grant come from one read of it.
  A disabled person is none of them, and neither is an agent; someone invited who has not joined
  can be, which is the caller's to check.
  """
  # One statement filters and pages by it, as by `people_with_role/2`: a page of 100 took 2 to 4 ms
  # with 120,000 role bindings, and reads the application's rows only (#2926).
  @spec people_holding(Ecto.UUID.t(), Ecto.UUID.t(), [String.t(), ...]) ::
          {:ok, Ecto.Query.t()} | {:error, {:unknown_capabilities, [String.t(), ...]}}
  def people_holding(application_id, environment_id, [_ | _] = capabilities) do
    authority = Applications.in_force_authority(application_id, environment_id)
    declared = Applications.capabilities(authority)

    case Enum.reject(capabilities, &is_map_key(declared, &1)) do
      [] ->
        granting = roles_granting(Enum.uniq(capabilities), Applications.roles(authority))
        {:ok, holding_each(held_application_roles(application_id, environment_id), granting)}

      unknown ->
        {:error, {:unknown_capabilities, Enum.uniq(unknown)}}
    end
  end

  # For each capability, the roles that grant it, by `granted_by/2` as a credential's capabilities
  # are. Each role's set is built once: a manifest can hold hundreds of roles.
  defp roles_granting(capabilities, in_force) do
    granted = Map.new(in_force, fn {role, _} -> {role, granted_by([role], in_force)} end)

    for capability <- capabilities,
        do: for({role, held} <- granted, capability in held, do: role)
  end

  # Whoever is bound a role from each of the lists in `granting`.
  defp holding_each(held, granting) do
    one_of_each =
      Enum.reduce(granting, dynamic(true), fn roles, others ->
        dynamic([b], ^others and fragment("bool_or(?)", b.role in ^roles))
      end)

    from [b, p] in held,
      where: b.role in ^Enum.concat(granting) and not is_nil(p.id),
      group_by: p.id,
      having: ^one_of_each,
      select: p.id
  end

  @doc """
  The applications where a role is bound to `person` in the environment, by name, each with its
  roles bound there, sorted, in one query: `application_roles/3` for each at once. A disabled
  person has none. What the roles grant is `granted_by_authority/2`'s.
  """
  @spec person_roles_by_application(Person.t(), Ecto.UUID.t()) ::
          [{Application.t(), [String.t()]}]
  def person_roles_by_application(%Person{id: person_id}, environment_id) do
    Repo.all(
      from b in held_application_roles([person_id]),
        join: a in assoc(b, :application),
        where: b.environment_id == ^environment_id,
        order_by: [a.name, b.role],
        select: {a, b.role}
    )
    |> Enum.chunk_by(fn {application, _role} -> application.id end)
    |> Enum.map(fn [{application, _role} | _rest] = rows ->
      {application, rows |> Enum.map(&elem(&1, 1)) |> Enum.uniq()}
    end)
  end

  @doc """
  What `roles` grant by `authority`, the authority form of the version in force as
  `Ehos.Applications.in_force_authority/2` reads it, or nil when none is in force (D-32).
  """
  @spec granted_by_authority([String.t()], map() | nil) :: MapSet.t(String.t())
  def granted_by_authority(_roles, nil), do: MapSet.new()
  def granted_by_authority(roles, authority), do: granted_by(roles, Applications.roles(authority))

  @doc """
  The application's roles bound to `person` in the environment that may be a rule to grant by
  (D-112): those bound by hand, leaving out each role binding made from an environment template's
  role entry (D-161, rule 5), sorted. A disabled person has none.
  """
  @spec rule_roles(Person.t(), Ecto.UUID.t(), Ecto.UUID.t()) :: [String.t()]
  def rule_roles(%Person{id: person_id}, application_id, environment_id) do
    Repo.all(
      from b in held_application_roles([person_id], application_id, environment_id),
        where: is_nil(b.from_template_id),
        order_by: b.role,
        select: b.role
    )
  end

  # The application's roles bound to the principals, of a person only while they are not disabled:
  # what `application_roles/3` reads for one, and the listing for every agent's owner at once.
  defp held_application_roles(principal_ids),
    do: from(b in held_application_roles(), where: b.principal_id in ^principal_ids)

  # The same in one application × environment: of the principals, or of everyone bound there, so
  # `application_roles/3`, `people_with_role/2` and `people_holding/3` share one condition.
  defp held_application_roles(principal_ids, application_id, environment_id) do
    from b in held_application_roles(application_id, environment_id),
      where: b.principal_id in ^principal_ids
  end

  defp held_application_roles(application_id, environment_id) do
    from b in held_application_roles(),
      where: b.application_id == ^application_id and b.environment_id == ^environment_id
  end

  defp held_application_roles do
    from b in RoleBinding,
      left_join: p in Person,
      on: p.id == b.principal_id,
      where: is_nil(p.disabled_at) and not like(b.role, "ehos.%")
  end

  @doc """
  Whether `holder` could have bound each of `principal`'s bindings themselves, under the rule
  `bind/4` applies: holding `ehos.role_binding.manage` over its scope and, for a platform role,
  every capability it grants there. Acting as `principal` then
  gives `holder` nothing they could not give themselves (D-47). `ehos.member` is left out, since an
  invitation binds it anyway (D-131). A binding whose role is gone grants
  nothing and asks nothing.
  """
  @spec covers?(Authority.principal() | nil, Authority.principal()) :: boolean()
  def covers?(holder, %{id: principal_id}) do
    # D-131: `ehos.member` is what an invitation binds anyway, so handing its link over gives the
    # inviter nothing for it.
    member = Authority.member_role()

    bindings =
      Repo.all(
        from b in RoleBinding, where: b.principal_id == ^principal_id and b.role != ^member
      )

    in_force = in_force_for(bindings)

    Enum.all?(bindings, fn binding ->
      scope = scope_of(binding)

      case granted(binding, in_force) do
        [] -> true
        capabilities -> could_bind?(holder, binding, capabilities, scope)
      end
    end)
  end

  defp could_bind?(holder, %RoleBinding{role: "ehos." <> _}, capabilities, scope),
    do: Enum.all?([@manage | capabilities], &Authority.allowed?(holder, &1, scope))

  defp could_bind?(holder, %RoleBinding{}, _capabilities, scope),
    do: Authority.allowed?(holder, @manage, scope)

  @doc """
  Writes in one statement the role bindings an ephemeral environment gets from its environment
  template's role entries (D-161, rule 3): for each `{person_id, role, set_by_id}`, the role bound
  to the person in `environment`, made by the entry's setter, with the template as its origin.
  A person who holds that role there already keeps their binding, and it is not returned.

  For `Ehos.TemplateEntries` alone, inside its decision, which holds D-47's lock and has checked
  each entry: it checks nothing but that it runs in a transaction, in an ephemeral environment made
  from a template. The people have all joined, so no sign-in link is ended (D-47).
  """
  @spec bind_from_template(Environment.t(), [{Ecto.UUID.t(), String.t(), Ecto.UUID.t()}]) ::
          [RoleBinding.t()]
  def bind_from_template(%Environment{type: :ephemeral}, []), do: []

  def bind_from_template(
        %Environment{type: :ephemeral, template_id: template_id} = environment,
        entries
      )
      when is_binary(template_id) do
    # Only inside a decision, which took D-47's lock first: never a write of its own.
    true = Repo.in_transaction?()
    now = DateTime.utc_now(:second)

    rows =
      for {person_id, role, set_by_id} <- entries do
        %{
          id: Ecto.UUID.generate(),
          principal_id: person_id,
          role: role,
          application_id: environment.application_id,
          environment_id: environment.id,
          granted_by_id: set_by_id,
          from_template_id: environment.template_id,
          inserted_at: now
        }
      end

    {_count, bound} =
      Repo.insert_all(RoleBinding, rows,
        on_conflict: :nothing,
        conflict_target: [:principal_id, :role, :application_id, :environment_id],
        returning: true
      )

    # Ecto types what `returning:` gives as nil or any terms; with `true` it is the rows written.
    Enum.map(bound, fn %RoleBinding{} = binding -> binding end)
  end

  ## Unbinding

  @doc """
  Removes a binding, for someone who holds `ehos.role_binding.manage` over its scope.

  The last binding of `ehos.administrator` at the whole platform held by a person who is not
  disabled is kept: without it nobody could bind anything (D-37).
  """
  @spec unbind(Scope.t() | nil, String.t()) ::
          {:ok, RoleBinding.t()} | {:error, :forbidden | :not_found | :last_administrator}
  def unbind(scope, binding_id) do
    # D-46: an id that is not a UUID names no binding, and is not kept. It is refused `not_found`.
    details = if uuid?(binding_id), do: %{"binding_id" => binding_id}, else: %{}
    entry = [capability: @manage, details: details]

    Audit.decide(scope, "role_binding.unbind", entry, fn -> unbind_given(scope, binding_id) end)
  end

  # Asked before the id is looked up, so someone who manages no binding learns nothing of which
  # ids name one; the binding's own scope is asked once it is found.
  defp unbind_given(scope, binding_id) do
    with true <- manages_anywhere?(scope) || :forbidden,
         true <- uuid?(binding_id) || :not_found,
         %RoleBinding{} = binding <- Repo.get(RoleBinding, binding_id) || :not_found do
      unbind_found(scope && scope.person, binding)
    else
      reason -> {:error, reason}
    end
  end

  # Whatever is decided about it, the row says which binding it was.
  defp unbind_found(binder, binding) do
    about = [
      scope: scope_of(binding),
      subject_id: binding.principal_id,
      details: %{"binding_id" => binding.id, "role" => binding.role}
    ]

    case unbind_decided(binder, binding) do
      {:ok, binding} -> {:ok, binding, about}
      {:error, reason} -> {:error, reason, about}
    end
  end

  defp unbind_decided(binder, binding) do
    # D-47: before the binder's own bindings are read, as for a binding.
    :ok = Authority.lock_bindings()

    with :ok <- manages(binder, scope_of(binding)) do
      if binding.role == @administrator and is_nil(binding.application_id) and
           Accounts.last_platform_administrator?(%Principal{id: binding.principal_id}) do
        {:error, :last_administrator}
      else
        # Another removal may have got here first; either way it is gone.
        {_count, _} = Repo.delete_all(from b in RoleBinding, where: b.id == ^binding.id)
        {:ok, binding}
      end
    end
  end

  @doc "The scope `binding` holds at."
  @spec scope_of(RoleBinding.t()) :: Authority.scope()
  def scope_of(%RoleBinding{application_id: nil}), do: :platform

  def scope_of(%RoleBinding{application_id: application_id, environment_id: nil}),
    do: {:application, application_id}

  def scope_of(%RoleBinding{application_id: application_id, environment_id: environment_id}),
    do: {:application, application_id, environment_id}

  ## Listing

  @doc """
  `:ok` when `scope` holds `ehos.role_binding.manage` anywhere, which the Bindings page checks in
  `EhosWeb.Authorize` before it lists anything; otherwise the refusal is recorded as a refused
  `role_binding.read`, and `{:error, :forbidden}`. EHOS's API asks it before `list_bindings/1`,
  which records nothing: the page lists again after each change, also one that took the binder's
  own last binding, and is then sent away rather than refused.
  """
  @spec may_read(Scope.t() | nil) :: :ok | {:error, :forbidden}
  def may_read(scope) do
    if manages_anywhere?(scope) do
      :ok
    else
      _ = Audit.refused(scope, "role_binding.read", :missing_capability, capability: @manage)
      {:error, :forbidden}
    end
  end

  @doc """
  The bindings inside every scope where the caller holds `ehos.role_binding.manage`, ordered by
  role and then by when they were made, each marked when its role is gone.
  """
  @spec list_bindings(Scope.t() | nil) :: {:ok, [listed()]} | {:error, :forbidden}
  def list_bindings(scope) do
    case managed_within(scope) do
      nil -> {:error, :forbidden}
      within -> {:ok, list(from b in RoleBinding, where: ^within)}
    end
  end

  @doc """
  `list_bindings/1` for one principal only, read in the query (#703): their bindings inside every
  scope where the caller manages bindings.
  """
  @spec list_bindings(Scope.t() | nil, Ecto.UUID.t()) :: {:ok, [listed()]} | {:error, :forbidden}
  def list_bindings(scope, principal_id) do
    case managed_within(scope) do
      nil ->
        {:error, :forbidden}

      within ->
        {:ok, list(from b in RoleBinding, where: b.principal_id == ^principal_id, where: ^within)}
    end
  end

  @doc """
  Which roles the principal `principal_id` holds where, inside every scope where the caller manages
  bindings: only the scope and the role, for a form that shows them as bound (#715). A role
  binding past its end holds nothing, so it is left out (D-203).
  """
  @spec held_roles(Scope.t() | nil, Ecto.UUID.t()) :: [{Authority.scope(), String.t()}]
  def held_roles(scope, principal_id) do
    case managed_within(scope) do
      nil ->
        []

      within ->
        Repo.all(
          from b in RoleBinding,
            where: b.principal_id == ^principal_id,
            where: ^within,
            where: ^Authority.unended(),
            select: {b.application_id, b.environment_id, b.role}
        )
        |> Enum.map(fn {application_id, environment_id, role} ->
          {scope_of(%RoleBinding{application_id: application_id, environment_id: environment_id}),
           role}
        end)
    end
  end

  @doc """
  Where each of `principal_ids` holds a role, inside every scope where the caller manages
  bindings, in one query for the whole list: by principal, each place once, as the name of its
  application and of its environment, `nil` where the binding has none. A role binding past its
  end holds nothing, so it is left out (D-203). A principal who holds no role there has no key;
  a caller who manages bindings nowhere gets an empty map.
  """
  @spec places_held(Scope.t() | nil, [Ecto.UUID.t()]) :: %{
          Ecto.UUID.t() => [{String.t() | nil, String.t() | nil}]
        }
  def places_held(scope, principal_ids) do
    case managed_within(scope) do
      nil ->
        %{}

      within ->
        Repo.all(
          from b in RoleBinding,
            left_join: a in assoc(b, :application),
            left_join: e in assoc(b, :environment),
            where: b.principal_id in ^principal_ids,
            where: ^within,
            where: ^Authority.unended(),
            distinct: true,
            select: {b.principal_id, a.name, e.name}
        )
        |> Enum.group_by(&elem(&1, 0), &Tuple.delete_at(&1, 0))
        |> Map.new(fn {id, places} -> {id, Enum.sort(places)} end)
    end
  end

  @doc """
  The binding among `held`, as `{scope, role}` for one principal, whose platform role already
  grants all that `role` grants at `place`: a role that includes `role` (`Ehos.Authority.included_roles/1`),
  held at `place` or at a scope that contains it, or `role` itself held at a scope that contains
  `place`. A binding of `role` at `place` then adds nothing. A role that reads or writes data,
  bound at an environment, is included by none: production counts no wider binding for it
  (D-149), nor another role bound there, and its own role binding there ends (D-203). This
  function does not know which environments are production, so it says so of every environment.
  The nearest place wins, then the first role by name; nil when none, as for every role of an
  application.
  """
  @spec included_by(Enumerable.t({Authority.scope(), String.t()}), Authority.scope(), String.t()) ::
          {Authority.scope(), String.t()} | nil
  def included_by(held, place, role) do
    held
    |> Enum.filter(fn {outer, other} ->
      {outer, other} != {place, role} and
        (other == role or role in Authority.included_roles(other)) and
        Authority.contains?(outer, place) and
        not by_name?(role, place)
    end)
    |> Enum.min_by(fn {outer, other} -> {-depth(outer), other} end, fn -> nil end)
  end

  # D-149, D-203: a role that reads or writes data, bound at an environment, holds in production
  # only from its own role binding there, until it ends. Which environment is production is not
  # known here, so no other role binding makes it redundant in any environment.
  defp by_name?(role, {:application, _application_id, _environment_id}),
    do:
      Enum.any?(
        Authority.by_name_in_production(),
        &(&1 in Map.get(Authority.roles(), role, []))
      )

  defp by_name?(_role, _place), do: false

  defp depth(:platform), do: 0
  defp depth({:application, _application_id}), do: 1
  defp depth({:application, _application_id, _environment_id}), do: 2

  # The bindings inside every scope where the caller manages bindings, as a condition on them; nil
  # where they manage none. The listings of bindings and of roles held share it.
  defp managed_within(scope) do
    case Authority.scopes(scope && scope.person, @manage) do
      [] -> nil
      managed -> Enum.reduce(managed, dynamic(false), &dynamic([b], ^&2 or ^inside(&1)))
    end
  end

  @doc """
  The signed-in person's own bindings and their agents', each marked when its role is gone.
  """
  @spec list_own_bindings(Scope.t() | nil) :: [listed()]
  def list_own_bindings(%Scope{person: %Person{id: person_id}}) do
    agents = from a in Agent, where: a.owner_id == ^person_id, select: a.id

    list(
      from b in RoleBinding,
        where: b.principal_id == ^person_id or b.principal_id in subquery(agents)
    )
  end

  def list_own_bindings(_scope), do: []

  defp inside(:platform), do: dynamic(true)

  defp inside({:application, application_id}),
    do: dynamic([b], b.application_id == ^application_id)

  defp inside({:application, application_id, environment_id}),
    do:
      dynamic(
        [b],
        b.application_id == ^application_id and b.environment_id == ^environment_id
      )

  defp list(query) do
    bindings =
      Repo.all(
        from b in query,
          order_by: [b.role, b.inserted_at],
          preload: [:application, :environment, :from_template]
      )

    labels =
      bindings
      |> Enum.flat_map(&[&1.principal_id, &1.granted_by_id])
      |> Enum.reject(&is_nil/1)
      # Only people and agents are bound, and only a person grants (D-31).
      |> then(&Map.merge(Accounts.labels(&1), Agents.labels(&1)))

    in_force = in_force_for(bindings)

    owners =
      Repo.all(
        from a in Agent,
          where: a.id in ^Enum.map(bindings, & &1.principal_id),
          select: {a.id, a.owner_id}
      )
      |> Map.new()

    held = owners_roles(bindings, owners)
    including = including(bindings)

    for binding <- bindings do
      %{kind: kind, label: label} = Map.fetch!(labels, binding.principal_id)

      %{
        binding: binding,
        principal: label,
        kind: kind,
        gone?: gone?(binding, in_force),
        beyond_owner?: beyond_owner?(binding, owners[binding.principal_id], in_force, held),
        included_by: Map.get(including, binding.id),
        granted_by: get_in(labels, [binding.granted_by_id, :label]),
        grant: grant(binding),
        from_template: Templates.origin(binding.from_template)
      }
    end
  end

  # For each binding that adds nothing, the binding of the same principal that includes it.
  defp including(bindings) do
    bindings
    |> Enum.group_by(& &1.principal_id)
    |> Enum.flat_map(fn {_principal_id, theirs} ->
      by_place = Map.new(theirs, &{{scope_of(&1), &1.role}, &1})
      held = Map.keys(by_place)

      for binding <- theirs,
          found = included_by(held, scope_of(binding), binding.role),
          do: {binding.id, Map.fetch!(by_place, found)}
    end)
    |> Map.new()
  end

  # D-112: the workload is the binding's own application's, so it is named by that application.
  defp grant(%RoleBinding{granted_under: nil}), do: nil

  defp grant(%RoleBinding{granted_under: rule} = binding),
    do: %{rule: rule, through: binding.application.name}

  # The roles in force for each application × environment the bindings are in, in two queries for
  # all of them (#329); none in force is no roles, as `in_force/2` says it.
  defp in_force_for(bindings) do
    bindings
    |> Enum.filter(& &1.environment_id)
    |> Enum.map(&{&1.application_id, &1.environment_id})
    |> Enum.uniq()
    |> then(fn pairs ->
      in_force = Applications.roles_in_force(pairs)
      Map.new(pairs, &{&1, Map.get(in_force, &1, %{})})
    end)
  end

  # The application's roles each agent's owner holds where the agent holds one, in one query for all
  # of them (#329), as `application_roles/3` reads them: a disabled owner holds none.
  defp owners_roles(bindings, owners) do
    held =
      for %RoleBinding{role: role, environment_id: environment_id} = binding <- bindings,
          environment_id,
          not String.starts_with?(role, "ehos."),
          owner_id = owners[binding.principal_id],
          uniq: true,
          do: {owner_id, binding.application_id}

    if held == [] do
      %{}
    else
      {owner_ids, application_ids} = held |> Enum.unzip()

      Repo.all(
        from b in held_application_roles(Enum.uniq(owner_ids)),
          where: b.application_id in ^Enum.uniq(application_ids),
          select: {{b.principal_id, b.application_id, b.environment_id}, b.role}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    end
  end

  defp beyond_owner?(_binding, nil, _in_force, _held), do: false

  defp beyond_owner?(%RoleBinding{role: "ehos." <> _} = binding, owner_id, in_force, _held) do
    owner = %Person{id: owner_id}
    scope = scope_of(binding)
    binding |> granted(in_force) |> Enum.any?(&(not Authority.allowed?(owner, &1, scope)))
  end

  # The owner's capabilities there, from their roles and the roles in force already loaded.
  defp beyond_owner?(binding, owner_id, in_force, held) do
    %RoleBinding{application_id: application_id, environment_id: environment_id} = binding
    roles = in_force[{application_id, environment_id}]

    owners = held |> Map.get({owner_id, application_id, environment_id}, []) |> granted_by(roles)

    binding |> granted(in_force) |> Enum.any?(&(not MapSet.member?(owners, &1)))
  end

  defp granted(%RoleBinding{role: "ehos." <> _ = role}, _in_force),
    do: Map.get(Authority.roles(), role, [])

  defp granted(%RoleBinding{} = binding, in_force),
    do: Map.get(in_force[{binding.application_id, binding.environment_id}], binding.role, [])

  defp gone?(%RoleBinding{role: "ehos." <> _ = role}, _in_force),
    do: not Map.has_key?(Authority.roles(), role)

  defp gone?(%RoleBinding{} = binding, in_force),
    do: not Map.has_key?(in_force[{binding.application_id, binding.environment_id}], binding.role)

  ## Choices for the console

  @typedoc """
  A principal a binding may name, as the Bindings page shows it: a person who is not disabled, by
  email, or an agent whose owner is not disabled, by its name and its owner's email.
  """
  @type principal ::
          %{id: Ecto.UUID.t(), kind: :person, email: String.t()}
          | %{id: Ecto.UUID.t(), kind: :agent, name: String.t(), owner: String.t()}

  @doc """
  The principals a binder may bind, as the Bindings page offers them: every person who is not
  disabled, by email, then every agent whose owner is not, by its owner's email and its name.
  Someone who holds `ehos.role_binding.manage` nowhere is refused, recorded as a refused
  `role_binding.read`.
  """
  @spec principals(Scope.t() | nil) :: {:ok, [principal()]} | {:error, :forbidden}
  def principals(scope) do
    with :ok <- may_read(scope), do: {:ok, list_principals()}
  end

  @doc """
  `principals/1` as the Bindings page's choices, each with a label, and none for someone who holds
  `ehos.role_binding.manage` nowhere, whom the page has refused already.
  """
  @spec principal_options(Scope.t() | nil) :: [{String.t(), Ecto.UUID.t()}]
  def principal_options(scope) do
    if manages_anywhere?(scope),
      do: Enum.map(list_principals(), &{principal_label(&1), &1.id}),
      else: []
  end

  @doc """
  The people among `principal_options/1`, without the agents: what an environment template's role
  entry may name (D-161, rule 1).
  """
  @spec person_options(Scope.t() | nil) :: [{String.t(), Ecto.UUID.t()}]
  def person_options(scope) do
    if manages_anywhere?(scope),
      do: Repo.all(from p in people_offered(), select: {p.email, p.id}),
      else: []
  end

  @doc """
  The principal `id` as `principal_options/1` would offer it, with its kind and label, or nil: a
  person not disabled, or an agent whose owner is not (#703, #726).
  """
  @spec principal_option(Scope.t() | nil, Ecto.UUID.t()) ::
          %{id: Ecto.UUID.t(), kind: :person | :agent, label: String.t()} | nil
  def principal_option(scope, id) do
    if manages_anywhere?(scope) do
      case list_principals(id) do
        [principal] ->
          %{id: principal.id, kind: principal.kind, label: principal_label(principal)}

        [] ->
          nil
      end
    end
  end

  defp principal_label(%{kind: :person, email: email}), do: email

  defp principal_label(%{kind: :agent, name: name, owner: owner}),
    do: "#{name} (agent of #{owner})"

  # The people a binder is offered: those not disabled (#714), in the order of their address.
  defp people_offered, do: from(p in Person, where: is_nil(p.disabled_at), order_by: p.email)

  defp list_principals(id \\ nil) do
    people =
      Repo.all(
        from p in people_offered(),
          where: ^if(id, do: dynamic([p], p.id == ^id), else: true),
          select: %{id: p.id, kind: :person, email: p.email}
      )

    agents =
      Repo.all(
        from a in Agent,
          join: o in assoc(a, :owner),
          where: is_nil(o.disabled_at),
          where: ^if(id, do: dynamic([a], a.id == ^id), else: true),
          order_by: [o.email, a.name],
          select: %{id: a.id, kind: :agent, name: a.name, owner: o.email}
      )

    people ++ agents
  end

  @doc """
  The scopes a binder may bind at, each with a label: every scope inside one where they hold
  `ehos.role_binding.manage`, down to each application × environment, but for an application in
  another application's ephemeral environment (D-98, #647).
  """
  @spec scope_options(Scope.t() | nil) :: [{String.t(), Authority.scope()}]
  def scope_options(scope) do
    managed = Authority.scopes(scope && scope.person, @manage)
    applications = Repo.all(from a in Application, order_by: a.name)
    environments = Environments.list_environments()

    candidates =
      [{"the whole platform", :platform}] ++
        for application <- applications,
            option <- [
              {application.name, {:application, application.id}}
              | for(
                  environment <- environments,
                  Environments.of_application?(environment, application.id),
                  do:
                    {"#{application.name} in #{environment.name}",
                     {:application, application.id, environment.id}}
                )
            ],
            do: option

    Enum.filter(candidates, fn {_label, candidate} ->
      Enum.any?(managed, &Authority.contains?(&1, candidate))
    end)
  end
end
