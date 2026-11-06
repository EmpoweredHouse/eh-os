defmodule Ehos.Authority do
  @moduledoc """
  Who may do what on the platform itself (D-31).

  EHOS governs itself the way an application is governed: a catalogue of capabilities under
  `ehos.`, platform roles made of them, and role bindings that give a role to a principal in a
  scope. The catalogue and the roles are code, versioned with EHOS. Every console and API action
  asks `allowed?/3` before it acts.

  A scope is the whole platform, one application, or one application in one environment:

      :platform
      {:application, application_id}
      {:application, application_id, environment_id}

  A binding at a scope holds at every scope inside it.
  """

  use Boundary,
    deps: [Ehos.Repo],
    exports: [Principal, RoleBinding],
    dirty_xrefs: [
      Ehos.Accounts.Person,
      Ehos.Agents.Agent,
      Ehos.DeploymentIdentities.DeploymentIdentity,
      Ehos.Environments.Environment,
      Ehos.Environments.Template
    ]

  import Ecto.Query, warn: false

  alias Ehos.Accounts.Person
  alias Ehos.Agents.Agent
  alias Ehos.Authority.Principal
  alias Ehos.Authority.RoleBinding
  alias Ehos.DeploymentIdentities.DeploymentIdentity
  alias Ehos.Environments.Environment
  alias Ehos.Repo

  @type capability :: String.t()
  @type role :: String.t()
  @type principal :: Person.t() | Agent.t() | Principal.t() | DeploymentIdentity.t()
  @type scope ::
          :platform
          | {:application, Ecto.UUID.t()}
          | {:application, Ecto.UUID.t(), Ecto.UUID.t()}

  # D-31's first catalogue. `stage` is the roadmap stage whose action the capability allows first:
  # a capability can be bound before its action exists, and the console says when it arrives.
  @catalogue [
    %{
      name: "ehos.people.manage",
      description: "Invite people, disable them and enable them again.",
      stage: 4
    },
    %{
      name: "ehos.role_binding.manage",
      description: "Bind roles to people and agents, and remove role bindings.",
      stage: 4
    },
    %{
      name: "ehos.application.register",
      description: "Register a version of an application manifest.",
      stage: 4
    },
    %{name: "ehos.audit.read", description: "Read the audit record.", stage: 4},
    %{
      name: "ehos.application.deploy",
      description:
        "Deploy an application to an environment that is not production. Make and remove its " <>
          "ephemeral environments, and ask for a promotion to production.",
      stage: 5
    },
    %{
      name: "ehos.environment.manage",
      description: "Create environments, and remove environments that are not production.",
      stage: 5
    },
    # D-100: removing production is harder than making it.
    %{
      name: "ehos.environment.remove_production",
      description: "Remove a production environment.",
      stage: 8
    },
    %{
      name: "ehos.resource.manage",
      description: "Set the class of a resource, and make resource bindings.",
      stage: 5
    },
    %{
      name: "ehos.release.approve",
      description: "Approve or refuse a promotion to production.",
      stage: 8
    },
    %{
      name: "ehos.people.read",
      description: "See the people of the installation.",
      stage: 11
    },
    # D-103: an application's secrets, apart from deploying it; a value is never read back (D-99).
    %{
      name: "ehos.secret.manage",
      description: "Set, rotate and delete the secrets of an application. EHOS shows no value.",
      stage: 8
    },
    # D-93, D-102: an application's logs within scope, and nothing of EHOS's own.
    %{
      name: "ehos.telemetry.read",
      description:
        "Read the logs of an application. They can contain the data of its users and the " <>
          "state of a process that crashed.",
      stage: 15
    },
    # D-102: EHOS's own logs, which hold no application's data, at the whole platform.
    %{
      name: "ehos.platform_telemetry.read",
      description: "Read the logs of EHOS itself.",
      stage: 15
    },
    # D-140: how far an application may send mail through EHOS, per environment. Mail to any
    # address is a way out for whatever the application holds, so only the administrator holds it.
    # The plan that builds it runs beside the stages, after Stage 16.
    %{
      name: "ehos.mail.manage",
      description: "Make, change and withdraw the mail agreement of an application.",
      stage: 16
    },
    # D-131: the console itself, which a person a process brought in through an application never
    # opens. Every other capability implies it.
    %{
      name: "ehos.console.use",
      description: "Open the console and the API of EHOS as yourself.",
      stage: 16
    }
  ]

  @capability_names Enum.map(@catalogue, & &1.name)

  @console "ehos.console.use"

  # D-80: whoever can invite and disable people can see them. D-131: whoever holds any capability
  # of EHOS opens its console.
  @implied %{
    "ehos.people.read" => ["ehos.people.manage"],
    @console => @capability_names -- [@console]
  }

  @declared_roles %{
    "ehos.administrator" => @capability_names,
    "ehos.application_administrator" => [
      "ehos.role_binding.manage",
      "ehos.application.register",
      "ehos.application.deploy",
      "ehos.audit.read",
      "ehos.telemetry.read",
      "ehos.secret.manage"
    ],
    # D-102: running the platform reads EHOS's own logs, never an application's.
    "ehos.platform_operator" => [
      "ehos.environment.manage",
      "ehos.resource.manage",
      "ehos.application.deploy",
      "ehos.audit.read",
      "ehos.platform_telemetry.read"
    ],
    # D-102: reading an application's logs, bound on purpose, per application or environment.
    "ehos.log_reader" => ["ehos.telemetry.read"],
    # D-105: approving a promotion to production, bound per application or per application in one
    # production environment. No other role but the administrator's holds it, so an application's
    # administrators cannot bind it (D-31's escalation rule): whoever deploys does not approve.
    "ehos.process_owner" => ["ehos.release.approve"],
    # D-119: registering an application's authority without administering it, for a process owner
    # who approves a promotion that puts another authority in force. It holds no
    # `ehos.role_binding.manage`, so with `ehos.process_owner` it still cannot hand the approval to
    # someone who deploys.
    "ehos.registrar" => ["ehos.application.register"],
    # D-80: reading the directory without managing it. It holds only at the whole platform.
    "ehos.people_reader" => ["ehos.people.read"],
    # D-131: opening the console, and nothing more: what an invitation binds.
    "ehos.member" => [@console]
  }

  # What each role is for, in one or two sentences a person who chooses it reads first; what it
  # grants, capability by capability, is the catalogue's.
  @role_descriptions %{
    "ehos.administrator" =>
      "Grants every platform capability, so it includes every other platform role. " <>
        "Bind it at the whole platform to the people who run the installation.",
    "ehos.application_administrator" =>
      "Runs an application: deploys it, manages its secrets and role bindings, and reads its " <>
        "logs. It cannot approve a promotion to production.",
    "ehos.platform_operator" =>
      "Runs the platform: environments, resources and deployments. " <>
        "It reads the logs of EHOS, not the logs of an application.",
    "ehos.log_reader" =>
      "Reads the logs of an application. The logs can contain the data of its users.",
    "ehos.process_owner" =>
      "Approves or refuses a promotion to production. Bind it at the whole platform, at an " <>
        "application or in a production environment.",
    "ehos.registrar" =>
      "Registers a version of an application manifest, without deploying it. A process owner " <>
        "needs it to approve a promotion that changes the roles of the application.",
    "ehos.people_reader" =>
      "Sees the people of the installation. It applies only at the whole platform.",
    "ehos.member" =>
      "Opens the console and the API of EHOS. EHOS binds it to each person who is invited."
  }

  # Each role with what it implies, so every reader of roles/0 sees what allowed?/3 answers.
  @roles Map.new(@declared_roles, fn {role, caps} ->
           implied =
             for {capability, by} <- @implied, Enum.any?(by, &(&1 in caps)), do: capability

           {role, Enum.uniq(caps ++ implied)}
         end)

  # D-82: what registers, deploys and runs the platform. Holding one of them anywhere opens the
  # platform's environments and resources; the others do not.
  @platform_capabilities [
    "ehos.application.register",
    "ehos.application.deploy",
    "ehos.release.approve",
    "ehos.environment.manage",
    "ehos.environment.remove_production",
    "ehos.resource.manage"
  ]

  # D-80: the roles that hold only at the whole platform, refused anywhere else.
  @platform_only_roles ["ehos.people_reader", "ehos.member"]

  # D-105: the roles that approve only in production, refused in one environment that is not
  # production, where they would approve nothing (#554).
  @production_only_roles ["ehos.process_owner"]

  # The roles that grant each capability, for allowed?/3.
  @roles_granting Map.new(@capability_names, fn capability ->
                    {capability, for({role, caps} <- @roles, capability in caps, do: role)}
                  end)

  @administrator "ehos.administrator"
  @member "ehos.member"
  # D-110: all a deployment identity may ever be allowed.
  @identity_capabilities ["ehos.application.deploy", "ehos.application.register"]

  defguardp is_principal(principal)
            when is_struct(principal, Person) or is_struct(principal, Agent) or
                   is_struct(principal, Principal)

  # An arbitrary key for PostgreSQL's advisory lock: "EHOS" in ASCII. Every change to role
  # bindings, and to who administers the platform, takes it (D-47).
  @bindings_lock 0x45484F53

  @doc """
  The platform's capabilities, each with its `name`, a `description` and the roadmap `stage` whose
  action it allows first.
  """
  @spec catalogue() :: [%{name: capability(), description: String.t(), stage: pos_integer()}]
  def catalogue, do: @catalogue

  @doc """
  The platform roles and the capabilities each grants, what a capability it grants implies
  included: `ehos.people.manage` implies `ehos.people.read` (D-80).
  """
  @spec roles() :: %{role() => [capability()]}
  def roles, do: @roles

  if Map.keys(@role_descriptions) |> Enum.sort() != Map.keys(@declared_roles) |> Enum.sort() do
    raise CompileError, description: "each platform role needs exactly one description"
  end

  # Each role with the other roles whose every capability it grants: holding it, they add nothing.
  # Never `ehos.member`, which every role grants but which an invitation binds to outlast them: a
  # person told to remove it would lose the console with their last other role (D-131).
  @included Map.new(@roles, fn {role, caps} ->
              {role,
               for(
                 {other, other_caps} <- Enum.sort(@roles),
                 other not in [role, @member],
                 Enum.all?(other_caps, &(&1 in caps)),
                 do: other
               )}
            end)

  # Two roles with the same capabilities would each include the other, and a person told that
  # both add nothing could remove both.
  for {role, caps} <- @roles, {other, other_caps} <- @roles, role < other do
    if Enum.sort(caps) == Enum.sort(other_caps) do
      raise CompileError, description: "#{role} and #{other} grant the same capabilities"
    end
  end

  @doc """
  The other platform roles that `role` includes: it grants every capability each of them grants,
  so where it holds, binding one of them adds nothing. `ehos.administrator` includes every other
  role but `ehos.member`, which is never among them: it keeps the console open once every other
  role is gone.
  """
  @spec included_roles(role()) :: [role()]
  def included_roles(role), do: Map.get(@included, role, [])

  @doc """
  What the platform role `role` is for, as a person who chooses it reads it first: who holds it,
  and for which work. What it grants is in `roles/0` and `catalogue/0`.
  """
  @spec role_description(role()) :: String.t()
  def role_description(role), do: Map.fetch!(@role_descriptions, role)

  @doc """
  The capabilities that register, deploy and run the platform (D-82): holding any of them, at any
  scope, opens the platform's environments and resources.
  """
  @spec platform_capabilities() :: [capability()]
  def platform_capabilities, do: @platform_capabilities

  @doc """
  Whether `principal` holds any of `capabilities` at any scope (D-82). For a person it is one
  query; an agent's are asked one by one, each within what its owner holds (D-47).
  """
  @spec holds_any?(principal() | nil, [capability()]) :: boolean()
  def holds_any?(nil, capabilities) do
    _ = Enum.each(capabilities, &capability!/1)
    false
  end

  def holds_any?(%Person{id: person_id}, capabilities),
    do: Repo.exists?(granting(person_id, capabilities))

  def holds_any?(principal, capabilities) when is_principal(principal),
    do: Enum.any?(capabilities, &(scopes(principal, &1) != []))

  def holds_any?(%DeploymentIdentity{} = identity, capabilities),
    do: Enum.any?(capabilities, &(scopes(identity, &1) != []))

  @doc """
  Whether `principal` may open the console and EHOS's API as themselves (D-131): whether they hold
  `ehos.console.use`, which `ehos.member` and every other EHOS capability give, at any scope.
  """
  @spec console?(principal() | nil) :: boolean()
  def console?(principal), do: holds_any?(principal, [@console])

  @doc "The role an invitation into the installation binds (D-131)."
  @spec member_role() :: role()
  def member_role, do: @member

  @doc """
  Binds `ehos.member` to `person` at the whole platform, unless they hold it (D-131): what an
  invitation into the installation does, in the invitation's own decision. The caller holds the
  bindings' lock (`lock_bindings/0`) in its transaction.
  """
  @spec bind_member(Person.t()) :: {:bound, RoleBinding.t()} | :held
  def bind_member(%Person{id: person_id}) do
    if Repo.exists?(
         from b in RoleBinding,
           where: b.principal_id == ^person_id and b.role == @member and is_nil(b.application_id)
       ) do
      :held
    else
      {:bound, Repo.insert!(%RoleBinding{principal_id: person_id, role: @member})}
    end
  end

  @doc "Whether `role` may be bound only at the whole platform (D-80)."
  @spec platform_only?(role()) :: boolean()
  def platform_only?(role), do: role in @platform_only_roles

  @doc """
  Whether `role` may be bound in one environment only when it is a production one (D-105): at
  the platform or at an application it holds in each of its production environments.
  """
  @spec production_only?(role()) :: boolean()
  def production_only?(role), do: role in @production_only_roles

  @doc """
  Returns `capability` when it is in the catalogue, and raises otherwise, so an action cannot name
  a capability that does not exist.
  """
  @spec capability!(capability()) :: capability()
  def capability!(capability) when capability in @capability_names, do: capability

  def capability!(capability) do
    raise ArgumentError, "#{inspect(capability)} is not in the platform catalogue"
  end

  @doc """
  Whether `principal` holds `capability` at `scope`: whether a role bound to them at that scope, or
  at a scope that contains it, grants it.

  A person is passed as themselves: their id is their principal's (D-37). Nobody, `nil`, holds
  nothing, and neither does a disabled person: their bindings stay, and hold again once they are
  re-enabled. An agent holds a capability only where its owner holds it too, at the moment of
  asking (FM-18, D-47), so an agent of a disabled owner holds nothing.
  """
  @spec allowed?(principal() | nil, capability(), scope()) :: boolean()
  def allowed?(nil, capability, _scope) do
    _ = capability!(capability)
    false
  end

  # D-110: a deployment identity holds no role. It is allowed deploying, and registering the
  # authority a first deployment puts in force (D-52), on its own application, and in an
  # environment only an ephemeral one of it; never anything else, anywhere else; and only while the
  # person it acts for holds the same there.
  def allowed?(%DeploymentIdentity{} = identity, capability, scope) do
    capability!(capability) in @identity_capabilities and
      identity_reaches?(identity, capability, scope) and
      allowed?(identity.on_behalf_of, capability, scope)
  end

  def allowed?(%{id: principal_id} = principal, capability, scope) when is_principal(principal) do
    Repo.exists?(from b in granting(principal_id, capability), where: ^containing(scope)) and
      within_owner?(principal, capability, scope)
  end

  @doc """
  The person who owns `principal`, when it is an agent, or `nil` for a person (D-37). Only the
  person's id is set: ask `allowed?/3` about them, which reads whether they are disabled.
  """
  @spec owner(principal() | nil) :: Person.t() | nil
  def owner(%Agent{owner_id: owner_id}), do: %Person{id: owner_id}
  def owner(%Person{}), do: nil
  def owner(nil), do: nil

  def owner(%{id: principal_id}) do
    case Repo.one(from a in Agent, where: a.id == ^principal_id, select: a.owner_id) do
      nil -> nil
      owner_id -> %Person{id: owner_id}
    end
  end

  # Deploying at its application, to make an ephemeral environment of it (D-98); deploying and
  # registering in an environment only when it is an ephemeral one of its application, not removed.
  defp identity_reaches?(
         %DeploymentIdentity{application_id: app},
         "ehos.application.deploy",
         {:application, app}
       ),
       do: true

  defp identity_reaches?(
         %DeploymentIdentity{application_id: app} = identity,
         _capability,
         {:application, app, env}
       ) do
    Repo.exists?(
      from e in Environment,
        where:
          e.id == ^env and e.type == :ephemeral and e.application_id == ^app and
            is_nil(e.removed_at),
        where: ^pinned_to(identity)
    )
  end

  defp identity_reaches?(_identity, _capability, _scope), do: false

  # D-121: a pull request's credential reaches its own preview alone, by name.
  defp pinned_to(%DeploymentIdentity{reaches: nil}), do: dynamic(true)
  defp pinned_to(%DeploymentIdentity{reaches: name}), do: dynamic([e], e.name == ^name)

  defp within_owner?(principal, capability, scope) do
    case owner(principal) do
      nil -> true
      owner -> allowed?(owner, capability, scope)
    end
  end

  @doc """
  The scopes at which `principal` holds `capability`: one for each binding that grants it. They
  are what the principal may act on, for a page that lists or filters by scope. An agent's are
  narrowed to where its owner holds it too (D-47): a binding of the agent's at a scope its owner
  holds it at stays, and one at a wider scope gives way to the owner's scopes inside it.
  """
  @spec scopes(principal() | nil, capability()) :: [scope()]
  def scopes(nil, capability) do
    _ = capability!(capability)
    []
  end

  # D-110: the ephemeral environments of its application where the person it acts for holds the
  # capability, each as its own scope, so no scope it holds contains production or another
  # application; read in one query.
  def scopes(%DeploymentIdentity{application_id: app} = identity, capability) do
    if capability!(capability) in @identity_capabilities do
      held = scopes(identity.on_behalf_of, capability)

      Repo.all(
        from e in Environment,
          where: e.application_id == ^app and e.type == :ephemeral and is_nil(e.removed_at),
          where: ^pinned_to(identity),
          select: e.id
      )
      |> Enum.map(&{:application, app, &1})
      |> Enum.filter(fn scope -> Enum.any?(held, &contains?(&1, scope)) end)
    else
      []
    end
  end

  def scopes(%{id: principal_id} = principal, capability) when is_principal(principal) do
    Repo.all(
      from b in granting(principal_id, capability),
        distinct: true,
        select: {b.application_id, b.environment_id}
    )
    |> Enum.map(fn {application_id, environment_id} ->
      scope_of(application_id, environment_id)
    end)
    |> within_owner(principal, capability)
  end

  @doc """
  The people who hold `capability` at `scope`, each with the scopes they hold it at that contain
  `scope`, the nearest first: a binding on the whole platform, on the application or on the
  environment itself. Neither agents nor disabled people: who may be asked to act there, as a
  promotion's mail asks (D-151).
  """
  @spec people_holding(capability(), scope()) :: [{Person.t(), [scope()]}]
  def people_holding(capability, scope) do
    roles = Map.fetch!(@roles_granting, capability!(capability))

    from(b in RoleBinding,
      join: p in Person,
      on: p.id == b.principal_id,
      where: b.role in ^roles and is_nil(p.disabled_at),
      where: ^containing(scope),
      distinct: true,
      select: {p, b.application_id, b.environment_id}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), fn {_person, application_id, environment_id} ->
      scope_of(application_id, environment_id)
    end)
    |> Enum.map(fn {person, scopes} -> {person, Enum.sort_by(scopes, &nearness/1, :desc)} end)
  end

  defp scope_of(nil, nil), do: :platform
  defp scope_of(application_id, nil), do: {:application, application_id}

  defp scope_of(application_id, environment_id),
    do: {:application, application_id, environment_id}

  defp nearness(:platform), do: 0
  defp nearness({:application, _application_id}), do: 1
  defp nearness({:application, _application_id, _environment_id}), do: 2

  defp within_owner(scopes, principal, capability) do
    case owner(principal) do
      nil -> scopes
      owner -> narrowed(scopes, owner, capability)
    end
  end

  # A scope the owner holds `capability` at stays; a wider one gives way to the owner's inside it.
  defp narrowed(scopes, owner, capability) do
    owners = scopes(owner, capability)

    scopes
    |> Enum.flat_map(&owner_scopes_within(&1, owners))
    |> Enum.uniq()
  end

  # In memory: the owner holds `capability` at `scope` exactly when one of their scopes contains it.
  defp owner_scopes_within(scope, owners) do
    if Enum.any?(owners, &contains?(&1, scope)),
      do: [scope],
      else: Enum.filter(owners, &contains?(scope, &1))
  end

  @doc """
  Whether the scope `outer` contains `inner`: the platform contains everything, an application
  contains itself and its environments, and an environment contains only itself.
  """
  @spec contains?(scope(), scope()) :: boolean()
  def contains?(:platform, _inner), do: true
  def contains?({:application, a}, {:application, a}), do: true
  def contains?({:application, a}, {:application, a, _e}), do: true
  def contains?({:application, a, e}, {:application, a, e}), do: true
  def contains?(_outer, _inner), do: false

  # The principal's bindings of a role that grants `capability`, or any of a list of them. A
  # disabled person's are left out; an agent has no row in people, so theirs are kept.
  defp granting(principal_id, capabilities) when is_list(capabilities) do
    roles =
      capabilities |> Enum.flat_map(&Map.fetch!(@roles_granting, capability!(&1))) |> Enum.uniq()

    granting_roles(principal_id, roles)
  end

  defp granting(principal_id, capability),
    do: granting_roles(principal_id, Map.fetch!(@roles_granting, capability!(capability)))

  defp granting_roles(principal_id, roles) do
    from b in RoleBinding,
      left_join: p in Person,
      on: p.id == b.principal_id,
      where: b.principal_id == ^principal_id and b.role in ^roles,
      where: is_nil(p.disabled_at)
  end

  # The bindings whose scope contains `scope`: the whole platform always; the application for the
  # application and its environments; the environment for itself.
  defp containing(:platform), do: dynamic([b], is_nil(b.application_id))

  defp containing({:application, application_id}) when is_binary(application_id) do
    dynamic(
      [b],
      is_nil(b.application_id) or
        (b.application_id == ^application_id and is_nil(b.environment_id))
    )
  end

  defp containing({:application, application_id, environment_id})
       when is_binary(application_id) and is_binary(environment_id) do
    dynamic(
      [b],
      is_nil(b.application_id) or
        (b.application_id == ^application_id and
           (is_nil(b.environment_id) or b.environment_id == ^environment_id))
    )
  end

  defp containing(scope), do: raise(ArgumentError, "not a scope: #{inspect(scope)}")

  @doc """
  Makes `person` administrator of the whole platform, when nobody is (D-37).

  This is how the first person of a new installation gets the right to do everything. Once
  someone holds `ehos.administrator` of the platform, it does nothing: from then on, roles are
  bound in the console. The check and the binding hold an advisory lock, so two concurrent calls
  make one administrator.
  """
  @spec bind_first_administrator(Person.t()) :: {:ok, :bound | :administrator_exists}
  def bind_first_administrator(%Person{id: person_id}) do
    Repo.transact(fn ->
      :ok = lock_bindings()

      # Only an administrator of the whole platform counts: one bound at an application does not
      # administer the platform.
      if Repo.exists?(
           from b in RoleBinding, where: b.role == @administrator and is_nil(b.application_id)
         ) do
        {:ok, :administrator_exists}
      else
        Repo.insert!(%RoleBinding{principal_id: person_id, role: @administrator})
        {:ok, :bound}
      end
    end)
  end

  @doc """
  Takes the transaction-scoped lock that every change to role bindings, and to who administers the
  platform, holds (D-47): binding and removing a role, the first administrator's binding,
  disabling and re-enabling a person, and every invitation. What such a change checks, the
  bindings of whoever makes it included, cannot then change until it commits.

  Call it inside a transaction, before reading anything the decision rests on.

  A decision that only reads bindings, as a sign-in does, takes it `:shared`: it waits for every
  change, and changes wait for it, but such decisions do not wait for each other: among them
  sign-in, renewal, terminals, a deployment identity's exchange, requesting, approving, refusing
  and withdrawing a promotion, deploying, setting and deleting a secret and issuing a credential in
  the console (#553). Each takes it first in its transaction, before any other lock, as a change
  does, so neither waits for the other while holding something it needs.
  """
  @spec lock_bindings(:exclusive | :shared) :: :ok
  def lock_bindings(mode \\ :exclusive)

  # One lock for the installation. The test suite's sandbox keeps each test in a transaction of its
  # own until it ends, which no other test sees, so there it is one lock per connection
  # (`config/test.exs`): one lock would order tests that cannot affect each other, and deadlock two
  # that each decide and then bind. A test outside the sandbox (`Ehos.Unboxed`) sets it back to the
  # installation's one lock (#553). Only a build compiled so can switch it: a release whose
  # run-time configuration sets it refuses to boot, and one set after boot is never read, so
  # nothing at run time turns D-47 off.
  if Elixir.Application.compile_env(:ehos, [__MODULE__, :bindings_lock]) == :per_connection do
    def lock_bindings(:exclusive) do
      _ =
        if per_connection?(),
          do: Repo.query!("SELECT pg_advisory_xact_lock($1, pg_backend_pid())", [@bindings_lock]),
          else: Repo.query!("SELECT pg_advisory_xact_lock($1)", [@bindings_lock])

      :ok
    end

    def lock_bindings(:shared) do
      _ =
        if per_connection?(),
          do:
            Repo.query!("SELECT pg_advisory_xact_lock_shared($1, pg_backend_pid())", [
              @bindings_lock
            ]),
          else: Repo.query!("SELECT pg_advisory_xact_lock_shared($1)", [@bindings_lock])

      :ok
    end

    defp per_connection?,
      do: Elixir.Application.get_env(:ehos, __MODULE__, [])[:bindings_lock] == :per_connection
  else
    def lock_bindings(:exclusive) do
      _ = Repo.query!("SELECT pg_advisory_xact_lock($1)", [@bindings_lock])
      :ok
    end

    def lock_bindings(:shared) do
      _ = Repo.query!("SELECT pg_advisory_xact_lock_shared($1)", [@bindings_lock])
      :ok
    end
  end

  @doc """
  Whether `principal` administers the whole platform and no other person who is not disabled
  does. Removing that from them would leave nobody who can bind anything (D-37), so it is refused.

  Take `lock_bindings/0` first, or the answer can be stale by the time it is acted on.
  """
  @spec last_platform_administrator?(principal()) :: boolean()
  def last_platform_administrator?(%{id: principal_id}) do
    platform_administrators =
      from b in RoleBinding, where: b.role == @administrator and is_nil(b.application_id)

    Repo.exists?(from b in platform_administrators, where: b.principal_id == ^principal_id) and
      not Repo.exists?(
        from b in platform_administrators,
          join: p in Person,
          on: p.id == b.principal_id,
          where: b.principal_id != ^principal_id and is_nil(p.disabled_at)
      )
  end
end
