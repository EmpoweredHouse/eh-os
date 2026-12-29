defmodule Ehos.Grants do
  @moduledoc """
  Lets a person grant, through their application, a role of it that their own role's rule names,
  and take it away again (D-112).

  The caller's scope is a person's credential a workload presented (`Ehos.Accounts.Scope.presented/2`,
  `Ehos.SignIn.PersonExchange`): the person decides, and the workload carried it. The application
  and environment are the workload's. Each decision is taken under the role bindings' lock (D-47),
  so the rule the person relies on cannot go while it is relied on, and is recorded as
  `role_binding.grant` or `role_binding.revoke`, naming the person as the actor, the workload, the
  rule (the person's role whose `may_grant` names the role) and the person granted as the subject.

  **Granting** `role` to the person an email names:

  - the role is one of the version in force there (`:unknown_role`), and a role bound to the
    granting person there by hand has a rule naming it (`:beyond_rule`): a role binding made from
    an environment template's role entry is no rule to grant by;
  - the installation sends mail (`:mail_required`), since a sign-in link must never reach an
    application;
  - the person named is not disabled (`:person_disabled`);
  - a new email registers a person, with the name given, at most 100 a day from one workload
    (`:too_many_invitations` past it); a person who has not joined is mailed a new invitation link,
    which takes them to this application environment once they set a password, at most three an
    hour from one workload, past which the role is still bound and no link is made, ending their
    earlier ones; one who has joined is sent nothing, and signs in as before;
  - the role is bound there, `granted_by` the granting person, or, bound already, not bound again.

  The link is mailed once the decision has committed, naming the person who granted; a relay that
  refuses answers `:not_mailed` and keeps the binding, so asking again sends a new link.

  Both of these limits are counted on each node.

  **Revoking** `role` from a person, named by id: the same rule, and the binding there, whoever made
  it (`:not_found` without one).

  **At most 100 roles a day** are bound and taken away by one person through one application in one
  environment (`:too_many_role_changes` past it), counted from the audit record, for all nodes
  together (D-267). Granting a role that is bound already changes none. `many_changes/3` says
  where so many changed that the platform's administrators must know.

  Scope values on a grant are not carried yet: the application narrows the role.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Environments,
      Ehos.Mailer,
      Ehos.RateLimit,
      Ehos.Repo,
      Ehos.RoleBindings,
      Ehos.Workloads
    ]

  import Ecto.Query, only: [dynamic: 2, from: 2, subquery: 1]

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, PersonNotifier, Scope}
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding
  alias Ehos.Environments.Environment
  alias Ehos.Repo
  alias Ehos.RoleBindings
  alias Ehos.Workloads.Workload

  # D-112: what an application may send through grants, counted on each node.
  @new_people_a_day 100
  @invitations_an_hour 3
  @day_ms 86_400_000
  @hour_ms 3_600_000

  # D-267: what a person changes through one application in one environment in 24 hours, and how many
  # changes there are told.
  @changes_a_day 100
  @many_changes 30

  @type refusal ::
          :forbidden
          | :not_found
          | :unknown_role
          | :beyond_rule
          | :mail_required
          | :person_disabled
          | :not_mailed
          | :invalid_email
          | :invalid_name
          | :already_bound
          | :too_many_invitations
          | :too_many_role_changes

  @typedoc "What a grant did: the person, the binding, whether it was made now, and what was sent."
  @type granted :: %{
          person: Person.t(),
          binding: RoleBinding.t(),
          bound: :now | :before,
          delivery: :mailed | :none | :held
        }

  ## Granting

  @doc """
  Grants `params["role"]` to the person `params["email"]` names, with `params["name"]` for a new
  one, for `scope`, a person's credential a workload presented. `magic_link_url_fun` turns an
  invitation token into the link that is mailed (D-163).
  """
  @spec grant(Scope.t() | nil, map(), (String.t() -> String.t())) ::
          {:ok, granted()} | {:error, refusal()}
  def grant(%Scope{person: %Person{}, workload: %Workload{} = workload} = scope, params, url_fun)
      when is_map(params) and is_function(url_fun, 1) do
    role = params["role"]
    email = params["email"]

    entry = [
      scope: {:application, workload.application_id, workload.environment_id},
      details: %{"role" => Audit.given(role), "email" => Audit.given(email)}
    ]

    decided =
      Audit.decide(scope, "role_binding.grant", entry, fn ->
        # D-47: before the rule the grant rests on is read.
        :ok = Authority.lock_bindings()

        with {:ok, granter} <- granting(scope),
             {:ok, application, environment} <- target(workload),
             {:ok, rule} <- rule_for(granter, application, environment, role),
             :ok <- mail_sent(),
             {:ok, person, how} <- person_for(email, granter, workload),
             {:ok, person} <- named(person, how, params["name"]),
             {:ok, binding, bound} <-
               bound(person, role, {application, environment}, {granter, rule, workload}),
             ended = links_ended(person, bound),
             {:ok, person, token} <- link(person, workload) do
          {:ok, {person, binding, bound, token, application.name},
           subject_id: person.id,
           details:
             with_links_ended(
               %{
                 "role" => role,
                 "rule" => rule,
                 "email" => person.email,
                 "bound" => Atom.to_string(bound),
                 "delivery" => delivered(person, token)
               },
               ended
             )}
        end
      end)

    # Mailed once the grant has committed, so a relay that refuses cannot undo it.
    case decided do
      {:ok, {person, binding, bound, token, _application}} when token in [nil, :held] ->
        delivery = if token == :held, do: :held, else: :none
        {:ok, %{person: person, binding: binding, bound: bound, delivery: delivery}}

      {:ok, {person, binding, bound, token, application}} ->
        mailed({person, binding, bound}, url_fun.(token), scope.person, application)

      {:error, _reason} = refused ->
        refused
    end
  end

  def grant(scope, _params, _url_fun), do: refused_outright(scope, "role_binding.grant")

  defp mailed({person, binding, bound}, url, granter, application) do
    with {:ok, person} <- mail(person, url, granter, application),
         do: {:ok, %{person: person, binding: binding, bound: bound, delivery: :mailed}}
  end

  @doc """
  Who last granted `person` a role in the application and environment named through an application
  (D-112), as recorded when it was granted, leaving out granters disabled since: the latest of the
  others, or `nil` when there is none. The binding itself may be gone: whoever took it back did so
  through the same rule, so the person who granted it is still whom to ask (#830).
  """
  @spec last_granted_by(Person.t(), Ecto.UUID.t(), Ecto.UUID.t()) :: Person.t() | nil
  def last_granted_by(%Person{id: person_id}, application_id, environment_id) do
    Repo.one(
      from e in Audit.Event,
        join: granter in Person,
        on: granter.id == e.actor_id,
        where:
          e.action == "role_binding.grant" and e.outcome == :allowed and
            e.subject_id == ^person_id and e.application_id == ^application_id and
            e.environment_id == ^environment_id and is_nil(granter.disabled_at),
        order_by: [desc: e.occurred_at],
        limit: 1,
        select: granter
    )
  end

  @typedoc "The role changes of one application in one environment, as `many_changes/3` counts them."
  @type changed :: %{
          application_id: Ecto.UUID.t(),
          environment_id: Ecto.UUID.t(),
          application: String.t(),
          environment: String.t(),
          changes: non_neg_integer(),
          people: non_neg_integer(),
          stopped?: boolean()
        }

  @doc "How many roles a person binds and takes away through an application there in 24 hours."
  @spec changes_a_day() :: pos_integer()
  def changes_a_day, do: @changes_a_day

  @doc """
  The applications, by environment, through which at least 30 roles changed after `from` and until
  `to`, or where a person was `stopped?`, refused for the limit of a day (D-267): the most changes
  first, with for how many people. `place` asks for one application and environment, by their ids.
  """
  @spec many_changes(DateTime.t(), DateTime.t(), {Ecto.UUID.t(), Ecto.UUID.t()} | nil) ::
          [changed()]
  def many_changes(from, to, place \\ nil) do
    counted =
      from e in changes(),
        or_where:
          e.action in ["role_binding.grant", "role_binding.revoke"] and e.outcome == :refused and
            e.reason == "too_many_role_changes"

    each =
      from e in counted,
        where: e.occurred_at > ^from and e.occurred_at <= ^to,
        where: ^at(place),
        group_by: [e.application_id, e.environment_id],
        select: %{
          application_id: e.application_id,
          environment_id: e.environment_id,
          changes: filter(count(), e.outcome == :allowed),
          people: filter(count(e.actor_id, :distinct), e.outcome == :allowed),
          stopped: filter(count(), e.outcome == :refused)
        }

    Repo.all(
      from c in subquery(each),
        join: a in Application,
        on: a.id == c.application_id,
        join: n in Environment,
        on: n.id == c.environment_id,
        where: c.stopped > 0 or c.changes >= @many_changes,
        order_by: [desc: c.changes, asc: a.name, asc: n.name],
        select: %{
          application_id: a.id,
          environment_id: n.id,
          application: a.name,
          environment: n.name,
          changes: c.changes,
          people: c.people,
          stopped?: c.stopped > 0
        }
    )
  end

  defp at(nil), do: true

  defp at({application_id, environment_id}),
    do: dynamic([e], e.application_id == ^application_id and e.environment_id == ^environment_id)

  # The decisions that changed a role binding: a grant of a role bound before did not. The
  # condition is that of the index `audit_events_role_changes_index`, word for word.
  defp changes do
    from e in Audit.Event,
      where:
        e.outcome == :allowed and
          (e.action == "role_binding.revoke" or
             (e.action == "role_binding.grant" and fragment("?->>'bound' = 'now'", e.details)))
  end

  # Under the role bindings' lock, so two changes at once are both counted.
  defp change_left(granter, workload) do
    changed =
      Repo.aggregate(
        from(e in changes(),
          where:
            e.actor_id == ^granter.id and e.application_id == ^workload.application_id and
              e.environment_id == ^workload.environment_id and e.occurred_at > ago(1, "day")
        ),
        :count
      )

    if changed < @changes_a_day, do: :ok, else: {:error, :too_many_role_changes}
  end

  ## Revoking

  @doc """
  Takes `role` from the person `person_id` names, in the workload's application and environment,
  for `scope`, a person's credential a workload presented, whose rule names the role.
  """
  @spec revoke(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, RoleBinding.t()} | {:error, refusal()}
  def revoke(%Scope{person: %Person{}, workload: %Workload{} = workload} = scope, person_id, role)
      when is_binary(person_id) and is_binary(role) do
    entry = [
      scope: {:application, workload.application_id, workload.environment_id},
      subject_id: if(uuid?(person_id), do: person_id),
      details: %{"role" => Audit.given(role)}
    ]

    Audit.decide(scope, "role_binding.revoke", entry, fn ->
      :ok = Authority.lock_bindings()

      with {:ok, granter} <- granting(scope),
           {:ok, application, environment} <- target(workload),
           {:ok, rule} <- rule_for(granter, application, environment, role),
           %RoleBinding{} = binding <- binding(person_id, role, application, environment),
           :ok <- change_left(granter, workload) do
        {_count, _} = Repo.delete_all(from b in RoleBinding, where: b.id == ^binding.id)

        {:ok, binding, details: %{"role" => role, "rule" => rule, "binding_id" => binding.id}}
      else
        nil -> {:error, :not_found}
        refused -> refused
      end
    end)
  end

  def revoke(scope, _person_id, _role), do: refused_outright(scope, "role_binding.revoke")

  ## The decision

  # Read again under the lock: a person disabled since the exchange grants nothing.
  defp granting(%Scope{person: %Person{id: id}}) do
    case Repo.get(Person, id) do
      %Person{disabled_at: nil} = person -> {:ok, person}
      _disabled_or_gone -> {:error, :forbidden}
    end
  end

  defp target(%Workload{application_id: application_id, environment_id: environment_id}) do
    with %Application{} = application <- Repo.get(Application, application_id),
         %Environment{removed_at: nil} = environment <- Repo.get(Environment, environment_id) do
      {:ok, application, environment}
    else
      _gone -> {:error, :not_found}
    end
  end

  # The role, of the version in force there, and the first of the granting person's roles there,
  # by name, whose rule names it: the rule the grant is made under.
  defp rule_for(granter, application, environment, role) when is_binary(role) do
    roles =
      case Applications.in_force_authority(application.id, environment.id) do
        %{"roles" => roles} -> roles
        nil -> []
      end

    # D-161, rule 5: a role binding from an environment template is no rule to grant by.
    held = RoleBindings.rule_roles(granter, application.id, environment.id)

    cond do
      not Enum.any?(roles, &(&1["name"] == role)) ->
        {:error, :unknown_role}

      rule =
          roles
          |> Enum.filter(&(&1["name"] in held and role in Map.get(&1, "may_grant", [])))
          |> Enum.min_by(& &1["name"], fn -> nil end) ->
        {:ok, rule["name"]}

      true ->
        {:error, :beyond_rule}
    end
  end

  defp rule_for(_granter, _application, _environment, _role), do: {:error, :unknown_role}

  # D-112: a sign-in link goes only by mail, never through an application.
  defp mail_sent, do: if(Ehos.Mailer.enabled?(), do: :ok, else: {:error, :mail_required})

  # The person the email names, or a new one: at most `@new_people_a_day` new people a day from one
  # workload, so an application cannot fill the installation with people and its relay with mail.
  defp person_for(email, granter, workload) when is_binary(email) do
    case Accounts.get_person_by_email(email) do
      %Person{disabled_at: nil} = person ->
        {:ok, person, :existing}

      %Person{} = person ->
        {:error, :person_disabled, subject_id: person.id}

      nil ->
        new_person(email, granter, workload)
    end
  end

  defp person_for(_email, _granter, _workload), do: {:error, :invalid_email}

  # D-267: a new person's role is a change, so the limit of a day answers before the count of new
  # people takes one, which a refusal does not give back.
  defp new_person(email, granter, workload) do
    with true <- Person.email_changeset(%Person{}, %{email: email}).valid? || :invalid_email,
         :ok <- change_left(granter, workload),
         :ok <- within("grants:new_people:#{workload.id}", @day_ms, @new_people_a_day) do
      registered(email)
    else
      :invalid_email -> {:error, :invalid_email}
      refused -> refused
    end
  end

  # The address was checked before anything is written: a failed insert ends the decision's
  # transaction. Another invitation registering the same address takes the same lock.
  defp registered(email) do
    case Accounts.register_person(%{email: email}) do
      {:ok, person} -> {:ok, person, :new}
      {:error, %Ecto.Changeset{}} -> {:error, :invalid_email}
    end
  end

  # A name given is only that of a person this grant registers: a grant does not name someone
  # another invitation brought, or who signs in as themselves.
  defp named(person, :new, name) when is_binary(name) do
    if String.trim(name) == "" do
      {:ok, person}
    else
      case Repo.update(Person.name_changeset(person, %{name: name})) do
        {:ok, person} -> {:ok, person}
        {:error, %Ecto.Changeset{}} -> {:error, :invalid_name}
      end
    end
  end

  defp named(person, _how, _name), do: {:ok, person}

  defp bound(person, role, {application, environment}, {granter, rule, workload}) do
    case binding(person.id, role, application, environment) do
      %RoleBinding{} = binding ->
        {:ok, binding, :before}

      nil ->
        bound_now(person, role, {application, environment}, {granter, rule, workload})
    end
  end

  defp bound_now(person, role, place, {granter, _rule, workload} = under) do
    with :ok <- change_left(granter, workload), do: new_binding(person, role, place, under)
  end

  defp new_binding(person, role, {application, environment}, {granter, rule, workload}) do
    %RoleBinding{
      principal_id: person.id,
      role: role,
      application_id: application.id,
      environment_id: environment.id,
      granted_by_id: granter.id,
      granted_under: rule,
      granted_through_id: workload.id
    }
    |> Ecto.Changeset.change()
    # As `Ehos.RoleBindings` matches it: PostgreSQL cut the index's name to 63 characters.
    |> Ecto.Changeset.unique_constraint(:role,
      name: :role_bindings_principal_id_role_application_id_environment_id,
      match: :prefix
    )
    |> Repo.insert()
    |> case do
      {:ok, binding} -> {:ok, binding, :now}
      {:error, %Ecto.Changeset{}} -> {:error, :already_bound}
    end
  end

  # D-47, #1319: a role bound now ends the sign-in links of a person who has not joined, as a role
  # binding made in the console does, also when no new link is made past the hourly limit.
  defp links_ended(person, :now), do: Accounts.end_pending_sign_in_links(person.id)
  defp links_ended(_person, :before), do: 0

  # As `Ehos.RoleBindings` records it: the key only when a link was ended.
  defp with_links_ended(details, 0), do: details
  defp with_links_ended(details, ended), do: Map.put(details, "sign_in_links_expired", ended)

  # A person's binding only: a grant names people, and an agent's role is its owner's to give.
  defp binding(person_id, role, application, environment) do
    if uuid?(person_id) do
      Repo.one(
        from b in RoleBinding,
          join: p in Person,
          on: p.id == b.principal_id,
          where:
            b.principal_id == ^person_id and b.role == ^role and
              b.application_id == ^application.id and b.environment_id == ^environment.id
      )
    end
  end

  # A person who has joined signs in as before; one who has not is given a new link, which ends
  # their earlier ones (#446), so a link given out before the role was bound reaches nothing (D-47).
  defp link(%Person{confirmed_at: %DateTime{}} = person, _workload), do: {:ok, person, nil}

  # At most `@invitations_an_hour` links an hour from one workload to one person, so granting again
  # in a loop cannot fill their inbox or keep ending the link they were sent. Past it the role is
  # still bound and no link is made: the one sent last still signs them in.
  defp link(%Person{id: id, email: email} = person, workload) do
    case within("grants:invitations:#{workload.id}:#{id}", @hour_ms, @invitations_an_hour) do
      :ok -> invited(email, workload)
      {:error, :too_many_invitations} -> {:ok, person, :held}
    end
  end

  defp delivered(%Person{}, nil), do: "none"
  defp delivered(%Person{}, :held), do: "held"
  defp delivered(%Person{}, _token), do: "mail"

  # D-163: the invitation link, mailed, takes the person to this application environment.
  defp invited(email, workload) do
    case Accounts.invite_person_by_mail(email, {workload.application_id, workload.environment_id}) do
      {:ok, person, token} -> {:ok, person, token}
      {:error, :disabled} -> {:error, :person_disabled}
      {:error, %Ecto.Changeset{}} -> {:error, :invalid_email}
    end
  end

  # D-163: the invitation names the application that brings the person in.
  defp mail(person, url, granter, application) do
    case PersonNotifier.deliver_invitation(person, url, granter, application) do
      {:ok, _email} -> {:ok, person}
      {:error, _reason} -> {:error, :not_mailed}
    end
  end

  # Anything but a person's credential a workload presented: no route admits one, but a caller
  # that reached here otherwise is refused, and recorded.
  defp refused_outright(scope, action) do
    _ = Audit.refused(scope, action, :forbidden)
    {:error, :forbidden}
  end

  defp within(key, window_ms, limit) do
    case Ehos.RateLimit.current().hit(key, window_ms, limit, 1) do
      {:allow, _count} -> :ok
      {:deny, _retry_after_ms} -> {:error, :too_many_invitations}
    end
  end

  defp uuid?(id), do: is_binary(id) and match?({:ok, _}, Ecto.UUID.dump(id))
end
