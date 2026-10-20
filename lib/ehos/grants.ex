defmodule Ehos.Grants do
  @moduledoc """
  A person granting, through their application, a role of it that their own role's rule names, and
  taking it away again (D-112).

  The caller's scope is a person's credential a workload presented (`Ehos.Accounts.Scope.presented/2`,
  `Ehos.SignIn.PersonExchange`): the person decides, and the workload carried it. The application
  and environment are the workload's. Each decision is taken under D-47's lock, so the rule the
  person relies on cannot go while it is relied on, and is recorded as `role_binding.grant` or
  `role_binding.revoke`, naming the person as the actor, the workload, the rule (the person's role
  whose `may_grant` names the role) and the person granted as the subject.

  **Granting** `role` to the person an email names:

  - the role is one of the version in force there (`:unknown_role`), and a role bound to the
    granting person there has a rule naming it (`:beyond_rule`);
  - the installation sends mail (`:mail_required`), since a sign-in link must never reach an
    application;
  - the person named is not disabled (`:person_disabled`);
  - a new email registers a person, with the name given, which a person not joined and with no
    name is given too; a person who has not joined is sent a new sign-in link, ending their earlier ones (#446); one who
    has joined is sent nothing, and signs in as before;
  - the role is bound there, `granted_by` the granting person, or, bound already, not bound again.

  The link is mailed once the decision has committed, naming the person who granted (D-122); a relay
  that refuses answers `:not_mailed` and keeps the binding, so asking again sends a new link.

  **Revoking** `role` from a person, named by id: the same rule, and the binding there, whoever made
  it (`:not_found` without one).

  Scope values on a grant (D-40) are not carried yet: the application narrows the role.
  """

  import Ecto.Query, only: [from: 2]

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

  @type refusal ::
          :forbidden
          | :not_found
          | :unknown_role
          | :beyond_rule
          | :mail_required
          | :person_disabled
          | :not_mailed
          | :invalid_email

  @typedoc "What a grant did: the person, the binding, whether it was made now, and what was sent."
  @type granted :: %{
          person: Person.t(),
          binding: RoleBinding.t(),
          bound: :now | :before,
          delivery: :mailed | :none
        }

  ## Granting

  @doc """
  Grants `params["role"]` to the person `params["email"]` names, with `params["name"]` for a new
  one, for `scope`, a person's credential a workload presented. `magic_link_url_fun` turns a
  sign-in token into the link that is mailed.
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
             {:ok, person} <- person_for(email),
             {:ok, person} <- named(person, params["name"]),
             {:ok, binding, bound} <- bound(person, role, application, environment, granter),
             {:ok, person, token} <- link(person) do
          {:ok, {person, binding, bound, token},
           subject_id: person.id,
           details: %{
             "role" => role,
             "rule" => rule,
             "email" => person.email,
             "bound" => Atom.to_string(bound),
             "delivery" => if(token, do: "mail", else: "none")
           }}
        end
      end)

    # Mailed once the grant has committed, so a relay that refuses cannot undo it.
    case decided do
      {:ok, {person, binding, bound, nil}} ->
        {:ok, %{person: person, binding: binding, bound: bound, delivery: :none}}

      {:ok, {person, binding, bound, token}} ->
        with {:ok, person} <- mail(person, url_fun.(token), scope.person),
             do: {:ok, %{person: person, binding: binding, bound: bound, delivery: :mailed}}

      {:error, _reason} = refused ->
        refused
    end
  end

  def grant(scope, _params, _url_fun), do: refused_outright(scope, "role_binding.grant")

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
           %RoleBinding{} = binding <- binding(person_id, role, application, environment) do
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

    held = RoleBindings.application_roles(granter, application.id, environment.id)

    cond do
      not Enum.any?(roles, &(&1["name"] == role)) ->
        {:error, :unknown_role}

      rule = Enum.find(roles, &(&1["name"] in held and role in Map.get(&1, "may_grant", []))) ->
        {:ok, rule["name"]}

      true ->
        {:error, :beyond_rule}
    end
  end

  defp rule_for(_granter, _application, _environment, _role), do: {:error, :unknown_role}

  # D-112: a sign-in link goes only by mail, never through an application.
  defp mail_sent, do: if(Ehos.Mailer.enabled?(), do: :ok, else: {:error, :mail_required})

  defp person_for(email) when is_binary(email) do
    case Accounts.get_person_by_email(email) do
      %Person{disabled_at: nil} = person ->
        {:ok, person}

      %Person{} = person ->
        {:error, :person_disabled, subject_id: person.id}

      nil ->
        case Accounts.register_person(%{email: email}) do
          {:ok, person} -> {:ok, person}
          {:error, %Ecto.Changeset{}} -> {:error, :invalid_email}
        end
    end
  end

  defp person_for(_email), do: {:error, :invalid_email}

  # A name given is a person's only while they have none and have not joined: a grant does not name
  # someone who signs in as themselves.
  defp named(%Person{name: nil, confirmed_at: nil} = person, name) when is_binary(name) do
    if String.trim(name) == "",
      do: {:ok, person},
      else: Repo.update(Person.name_changeset(person, %{name: name}))
  end

  defp named(person, _name), do: {:ok, person}

  defp bound(person, role, application, environment, granter) do
    case binding(person.id, role, application, environment) do
      %RoleBinding{} = binding ->
        {:ok, binding, :before}

      nil ->
        binding =
          Repo.insert!(%RoleBinding{
            principal_id: person.id,
            role: role,
            application_id: application.id,
            environment_id: environment.id,
            granted_by_id: granter.id
          })

        {:ok, binding, :now}
    end
  end

  defp binding(person_id, role, application, environment) do
    if uuid?(person_id) do
      Repo.one(
        from b in RoleBinding,
          where:
            b.principal_id == ^person_id and b.role == ^role and
              b.application_id == ^application.id and b.environment_id == ^environment.id
      )
    end
  end

  # A person who has joined signs in as before; one who has not is given a new link, which ends
  # their earlier ones (#446), so a link given out before the role was bound reaches nothing (D-47).
  defp link(%Person{confirmed_at: %DateTime{}} = person), do: {:ok, person, nil}

  defp link(%Person{email: email}) do
    case Accounts.invite_person(email) do
      {:ok, person, token} -> {:ok, person, token}
      {:error, :disabled} -> {:error, :person_disabled}
      {:error, %Ecto.Changeset{}} -> {:error, :invalid_email}
    end
  end

  defp mail(person, url, granter) do
    case PersonNotifier.deliver_invitation(person, url, granter) do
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

  defp uuid?(id), do: is_binary(id) and match?({:ok, _}, Ecto.UUID.dump(id))
end
