defmodule Ehos.TemplateEntries.Given do
  @moduledoc """
  What an ephemeral environment gets from its environment template's role entries for its
  application, once its first version is in force there (D-161, rules 3, 4 and 7).

  First a read without a lock, which only decides to do nothing: an environment that is not
  ephemeral, has no template, was made without its template's entries or got them already never
  takes D-47's exclusive lock, which every sign-in and every deployment waits for. So it is taken
  at an environment's first deployment, by each deployment that reaches it before the mark is set:
  one, or a few that race. Only the environment's own application is deployed there. None of these can turn back once read: the
  mark is only ever set, and the choice is fixed when the environment is made. The mark is set even
  where the template holds no entry, so an entry set later reaches no environment already in use.

  Then one transaction, which calls nothing outside the database:

  1. D-47's lock, before anything the role bindings rest on is read, so an unbinding of a setter's
     authority either committed first and is seen, or waits until this commits.
  2. The environment's row, `FOR UPDATE`, and its mark (`template_role_bindings_at`), so it happens
     once.
  3. One read each, for all entries: the roles of the version in force, the setters who still hold
     `ehos.role_binding.manage` over the application or the whole platform, and the people's state.
  4. One statement that writes the role bindings, each with its entry's setter as `granted_by_id`
     and the template as its origin.
  5. One row of the audit record, naming the template, each role binding with its setter, and each
     entry skipped with why.

  The roles are those of the version in force when the transaction runs: where a second deployment
  committed before the first one's role bindings were made, they are its version's.
  """

  import Ecto.Query, warn: false

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, TemplateRoleEntry}
  alias Ehos.Repo
  alias Ehos.RoleBindings

  @bind "ehos.role_binding.manage"

  @typedoc """
  Why an entry was not made a role binding: the version in force does not declare its role, its
  setter no longer holds the authority that set it, its person is disabled, has not joined or is
  no person, or the person holds that role there already.
  """
  @type skip ::
          :not_in_force
          | :setter_lost_authority
          | :disabled
          | :not_joined
          | :not_a_person
          | :already_bound

  @doc """
  Makes the role entries the template of the environment `environment_id` holds for the
  environment's application into role bindings there, as the template stands now, and records it
  as a decision of `scope`, who put the version in force.

  Nothing is given, and nothing marked, to an environment that is removed, is production or has
  no template, that was made without its template's entries, that got them already, or where no
  version is in force.
  Returns the role bindings made.
  """
  @spec role_bindings(Scope.t() | nil, Ecto.UUID.t()) :: {:ok, [RoleBinding.t()]}
  def role_bindings(scope, environment_id) do
    if wanted?(environment_id), do: given(scope, environment_id), else: {:ok, []}
  end

  @doc """
  The environments that `role_bindings/2` would still give to, each with its application: those
  where no version was in force yet, and those whose deployment could not give them.
  """
  @spec awaiting() :: [{Ecto.UUID.t(), Ecto.UUID.t()}]
  def awaiting,
    do: Repo.all(from e in awaiting_query(), order_by: e.id, select: {e.id, e.application_id})

  defp wanted?(environment_id),
    do: Repo.exists?(from e in awaiting_query(), where: e.id == ^environment_id)

  defp awaiting_query do
    from e in Environment,
      where:
        e.type == :ephemeral and is_nil(e.removed_at) and not is_nil(e.application_id) and
          not is_nil(e.template_id) and e.template_entries and
          is_nil(e.template_role_bindings_at)
  end

  defp given(scope, environment_id) do
    Repo.transact(fn ->
      # D-47's lock is held while the environment's row is waited for, so that wait, or the lock's
      # own, is a few seconds at most: every sign-in waits behind it. A give that times out is the
      # caller's to tell, and the poller gives it again later.
      _ = Repo.query!("SET LOCAL lock_timeout = '5s'")
      :ok = Authority.lock_bindings()

      environment_id
      |> Environments.lock_current(:update)
      |> taking(scope)
    end)
  end

  # An ephemeral environment made before D-98 has neither an application nor a template.
  defp taking(
         %Environment{
           type: :ephemeral,
           application_id: application_id,
           template_id: template_id,
           template_entries: true,
           template_role_bindings_at: nil
         } = environment,
         scope
       )
       when is_binary(application_id) and is_binary(template_id),
       do: in_force(scope, environment, roles_in_force(environment))

  defp taking(_environment, _scope), do: {:ok, []}

  defp roles_in_force(environment),
    do: Applications.roles_in_force(environment.application_id, environment.id)

  defp in_force(_scope, _environment, nil), do: {:ok, []}

  defp in_force(scope, environment, roles) do
    environment
    |> Ecto.Changeset.change(template_role_bindings_at: DateTime.utc_now(:second))
    |> Repo.update!()

    entries(scope, environment, roles, entries(environment))
  end

  defp entries(environment),
    do:
      Repo.all(
        from e in TemplateRoleEntry,
          where:
            e.template_id == ^environment.template_id and
              e.application_id == ^environment.application_id,
          order_by: [e.role, e.inserted_at, e.id]
      )

  defp entries(_scope, _environment, _roles, []), do: {:ok, []}

  defp entries(scope, environment, roles, entries) do
    setters = setters(environment.application_id)
    people = people(entries)

    {taken, skipped} =
      entries
      |> Enum.map(&{&1, skip(&1, roles, setters, people)})
      |> Enum.split_with(fn {_entry, skip} -> is_nil(skip) end)

    bound = bind(environment, Enum.map(taken, &elem(&1, 0)))
    already = for {entry, nil} <- taken, not made?(bound, entry), do: {entry, :already_bound}

    _ = recorded(scope, environment, bound, skipped ++ already)
    {:ok, bound}
  end

  # D-161, rule 4: the setter's authority is the one that set the entry, over the application or
  # the whole platform; held by a person who is not disabled.
  defp setters(application_id) do
    for {person, _scopes} <- Accounts.people_holding(@bind, {:application, application_id}),
        into: MapSet.new(),
        do: person.id
  end

  defp people(entries), do: entries |> Enum.map(& &1.person_id) |> Accounts.states()

  defp skip(entry, roles, setters, people) do
    cond do
      not Map.has_key?(roles, entry.role) -> :not_in_force
      not MapSet.member?(setters, entry.set_by_id) -> :setter_lost_authority
      true -> person_skip(Map.get(people, entry.person_id))
    end
  end

  defp person_skip(:joined), do: nil
  defp person_skip(:disabled), do: :disabled
  defp person_skip(:invited), do: :not_joined
  # An entry names a person when it is set, and its principal is never removed; never reached.
  defp person_skip(nil), do: :not_a_person

  defp bind(environment, entries),
    do:
      RoleBindings.bind_from_template(
        environment,
        for(entry <- entries, do: {entry.person_id, entry.role, entry.set_by_id})
      )

  defp made?(bound, entry),
    do: Enum.any?(bound, &(&1.principal_id == entry.person_id and &1.role == entry.role))

  defp recorded(scope, environment, bound, skipped) do
    %{application: application, template: template} =
      Repo.preload(environment, [:application, :template])

    Audit.allowed!(scope, "role_binding.bind_from_template",
      scope: {:application, environment.application_id, environment.id},
      details: %{
        "application" => application.name,
        "environment" => environment.name,
        "template" => template.name,
        "template_id" => template.id,
        "bound" =>
          for(
            b <- bound,
            do: %{"person" => b.principal_id, "role" => b.role, "set_by" => b.granted_by_id}
          ),
        "skipped" =>
          for(
            {entry, why} <- skipped,
            do: %{
              "person" => entry.person_id,
              "role" => entry.role,
              "set_by" => entry.set_by_id,
              "reason" => Atom.to_string(why)
            }
          )
      }
    )
  end
end
