defmodule Ehos.TemplateEntries do
  @moduledoc """
  Sets what an environment template holds, per application, about who may use an ephemeral
  environment made from it (D-161): role entries and a standing people agreement. Each is set by
  whoever could give what it stands for, and each change is a decision, recorded allowed, or
  refused up to D-169's bound on a person's refusals.

  - **A role entry** names a person and a role of the application, in its namespace
    (`<application>.…`). A person who holds `ehos.role_binding.manage` over the application or the
    whole platform sets and removes one; `ehos.environment.manage`, which manages the rest of a
    template, is not enough. A platform role (`ehos.…`) is refused, and so is any principal that is
    not an enabled person. A template holds at most 200 role entries for one application.
  - **A standing people agreement** says how far the application may read the people directory in an
    environment made from the template, in the two parts of a people agreement
    (`Ehos.People.Parts`). A person who holds `ehos.people.manage` at the whole
    platform sets and withdraws it, as a people agreement is given.

  - **A service entry** (D-188) names a utility service an application's ephemeral environments
    are to get a copy of, from a production environment, set by whoever may deploy the service,
    with the application's side agreeing to its hosts outside (`Ehos.TemplateEntries.ServiceEntries`).
    The application's deployment there makes the copy (`Ehos.Deployments`).

  An ephemeral environment made with `template_entries` true gets the role entries for its
  application as role bindings when its first version is in force there (`give_role_bindings/2`).
  A template that holds any of these is not removed (`Ehos.Secrets.remove_template/2`).

  Each function takes the application and the template by their names, as EHOS's API names them.
  A name that names nothing is told apart from a refusal only to someone who holds the capability
  over what would contain it, as `Ehos.Secrets` tells it for a template's secret defaults.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Environments,
      Ehos.People,
      Ehos.Principals,
      Ehos.Repo,
      Ehos.RoleBindings,
      Ehos.Workloads
    ]

  import Ecto.Query, warn: false
  import Ehos.TemplateEntries.Decision

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Applications.{Application, Manifest}
  alias Ehos.Authority
  alias Ehos.Authority.Principal

  alias Ehos.Environments.{
    Template,
    TemplatePeopleAgreement,
    TemplateRoleEntry,
    Templates,
    TemplateServiceEntry
  }

  alias Ehos.People.Parts
  alias Ehos.Principals
  alias Ehos.Repo
  alias Ehos.RoleBindings
  alias Ehos.TemplateEntries.{Given, GivenAgreement, ServiceEntries}

  @bind "ehos.role_binding.manage"
  @people "ehos.people.manage"
  @deploy "ehos.application.deploy"
  @approve "ehos.release.approve"
  @max_role_entries 200

  @typedoc "Why a change or a read was refused; recorded up to D-169's bound."
  @type refusal ::
          :forbidden
          | :not_found
          | :platform_role
          | :wrong_application
          | :unknown_role
          | :unknown_principal
          | :already_set
          | :too_many_entries
          | :not_a_person
          | :invalid

  @typedoc "A role entry as it is listed: the entry, its person's address, and who set it."
  @type listed :: %{entry: TemplateRoleEntry.t(), person: String.t(), set_by: String.t() | nil}

  @typedoc "A standing people agreement as it is read: the agreement and who set it."
  @type agreement :: %{agreement: TemplatePeopleAgreement.t(), agreed_by: String.t() | nil}

  @doc """
  Gives the environment `environment_id` the role entries its template holds for its application,
  as role bindings, once its first version is in force there, recorded as a decision of `scope`,
  who put that version in force (`Ehos.TemplateEntries.Given`). Call it after that decision has
  committed, outside any transaction: it takes D-47's lock first in a transaction of its own.
  """
  @spec give_role_bindings(Scope.t() | nil, Ecto.UUID.t()) :: {:ok, [Authority.RoleBinding.t()]}
  defdelegate give_role_bindings(scope, environment_id), to: Given, as: :role_bindings

  @doc """
  The ephemeral environments, each with its application, that `give_role_bindings/2` would still
  give to: no version was in force there yet, or the deployment that put one in force could not
  give them.
  """
  @spec awaiting_role_bindings() :: [{Ecto.UUID.t(), Ecto.UUID.t()}]
  defdelegate awaiting_role_bindings, to: Given, as: :awaiting

  @doc """
  Gives the environment of `deployment` its template's standing people agreement for its
  application, when a person, not a deployment identity, put in force there a version that asks to
  read the people, recorded as a decision of `scope` (`Ehos.TemplateEntries.GivenAgreement`). Call
  it after that decision has committed, outside any transaction: it takes D-47's lock first in a
  transaction of its own.
  """
  @spec give_people_agreement(Scope.t() | nil, GivenAgreement.deployment()) ::
          {:ok, Ehos.People.Agreement.t() | nil}
  defdelegate give_people_agreement(scope, deployment), to: GivenAgreement, as: :people_agreement

  @doc "The service entries `template` holds for `application` (D-188, `Ehos.TemplateEntries.ServiceEntries.list/3`)."
  @spec service_entries(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, [ServiceEntries.listed()]} | {:error, :forbidden | :not_found}
  defdelegate service_entries(scope, application, template), to: ServiceEntries, as: :list

  @doc "Sets a service entry (D-188, `Ehos.TemplateEntries.ServiceEntries.set/5`)."
  @spec set_service_entry(Scope.t() | nil, String.t(), String.t(), String.t(), String.t()) ::
          {:ok, ServiceEntries.listed()} | {:error, ServiceEntries.refusal()}
  defdelegate set_service_entry(scope, application, template, service, source),
    to: ServiceEntries,
    as: :set

  @doc "Whether the console shows service entries on an application's page (`ServiceEntries.readable?/2`)."
  @spec service_entries_readable?(Scope.t() | nil, Application.t()) :: boolean()
  defdelegate service_entries_readable?(scope, application), to: ServiceEntries, as: :readable?

  @doc "For the console, an application's service entries per template (`ServiceEntries.on_application/2`)."
  @spec service_entries_on_application(Scope.t() | nil, Application.t()) ::
          [ServiceEntries.placed()] | nil
  defdelegate service_entries_on_application(scope, application),
    to: ServiceEntries,
    as: :on_application

  @doc "For the console, the service entries that name a utility service (`ServiceEntries.of_service/2`)."
  @spec service_entries_of_service(Scope.t() | nil, Application.t()) ::
          [ServiceEntries.placed()] | nil
  defdelegate service_entries_of_service(scope, service), to: ServiceEntries, as: :of_service

  @doc "For the console, the service entries an approver agrees to (`ServiceEntries.for_approver/1`)."
  @spec service_entries_for_approver(Scope.t() | nil) :: [ServiceEntries.placed()]
  defdelegate service_entries_for_approver(scope), to: ServiceEntries, as: :for_approver

  @doc "The service entries a deployment copies (D-188, `Ehos.TemplateEntries.ServiceEntries.for_copies/2`)."
  @spec service_entries_for_copies(Ecto.UUID.t(), Ecto.UUID.t()) :: [TemplateServiceEntry.t()]
  defdelegate service_entries_for_copies(template_id, application_id),
    to: ServiceEntries,
    as: :for_copies

  @doc "Removes a service entry, for either side (D-188, D-190, `Ehos.TemplateEntries.ServiceEntries.remove/4`)."
  @spec remove_service_entry(Scope.t() | nil, String.t(), String.t(), String.t()) ::
          {:ok, TemplateServiceEntry.t()} | {:error, ServiceEntries.refusal()}
  defdelegate remove_service_entry(scope, application, template, service),
    to: ServiceEntries,
    as: :remove

  @doc """
  Gives a service entry's application's side, for the hosts shown (D-188,
  `Ehos.TemplateEntries.ServiceEntries.agree/5`).
  """
  @spec agree_service_entry(Scope.t() | nil, String.t(), String.t(), String.t(), term()) ::
          {:ok, ServiceEntries.listed()} | {:error, ServiceEntries.refusal()}
  defdelegate agree_service_entry(scope, application, template, service, shown),
    to: ServiceEntries,
    as: :agree

  @doc """
  Withdraws a service entry's application's side (D-188,
  `Ehos.TemplateEntries.ServiceEntries.withdraw/4`).
  """
  @spec withdraw_service_entry(Scope.t() | nil, String.t(), String.t(), String.t()) ::
          {:ok, ServiceEntries.listed()} | {:error, ServiceEntries.refusal()}
  defdelegate withdraw_service_entry(scope, application, template, service),
    to: ServiceEntries,
    as: :withdraw

  @typedoc """
  What an application's page shows of one environment template: its role entries, or nil for a
  reader who may not see them, and its standing people agreement, or nil when it holds none or the
  reader may not see it.
  """
  @type on_application_template :: %{
          template: Template.t(),
          role_entries: [listed()] | nil,
          agreement: agreement() | nil
        }

  @typedoc """
  What `on_application/2` gives: whether the reader may set role entries (`entries?`) and the
  standing people agreement (`people?`), and each environment template, in the order of its name.
  """
  @type on_application :: %{
          entries?: boolean(),
          people?: boolean(),
          templates: [on_application_template()]
        }

  @typedoc """
  The applications for which `template` holds role entries or a standing people agreement, as its
  page lists them: those holding something the reader may set, by name, each with how many role
  entries it holds there and whether it holds the agreement, each nil where the reader may not set
  it; and how many others.
  """
  @type on_template :: %{
          listed: [
            %{
              application: Application.t(),
              role_entries: non_neg_integer() | nil,
              agreement?: boolean() | nil,
              service_entries: non_neg_integer() | nil
            }
          ],
          others: non_neg_integer()
        }

  @doc """
  Whether `scope` may set role entries or a standing people agreement for `application`: what
  opens its page's environment templates' tab without reading them.
  """
  @spec settable?(Scope.t() | nil, Application.t()) :: boolean()
  def settable?(scope, %Application{} = app) do
    %{entries?: entries?, people?: people?} = settable(scope, app)
    entries? or people?
  end

  @doc """
  What each environment template holds for `application`, for the console: the role entries for a
  reader who holds `ehos.role_binding.manage` over the application, and the standing people
  agreement for one who holds `ehos.people.manage` at the whole platform. Nil for a reader who holds
  neither. The same few queries however many templates there are.
  """
  @spec on_application(Scope.t() | nil, Application.t()) :: on_application() | nil
  def on_application(scope, %Application{} = app) do
    case settable(scope, app) do
      %{entries?: false, people?: false} -> nil
      may -> on_application_as(may, app)
    end
  end

  defp on_application_as(%{entries?: entries?, people?: people?}, app) do
    entries =
      if entries?,
        do: app |> list_role_entries(nil) |> Enum.group_by(& &1.entry.template_id),
        else: %{}

    agreements = if people?, do: agreements_of(app), else: %{}

    %{
      entries?: entries?,
      people?: people?,
      templates:
        for template <- Templates.list_templates() do
          %{
            template: template,
            role_entries: if(entries?, do: Map.get(entries, template.id, [])),
            agreement: Map.get(agreements, template.id)
          }
        end
    }
  end

  defp settable(scope, app) do
    %{
      entries?: Authority.allowed?(principal(scope), @bind, {:application, app.id}),
      people?: Authority.allowed?(principal(scope), @people, :platform)
    }
  end

  @doc """
  The applications for which `template` holds role entries, a standing people agreement or service
  entries, in the order of their name: each one for which `scope` may see something it holds, with
  what of it they may set or read, and how many others, which are not named (D-82). A count of role
  entries is shown only to whoever may set them for the application, and the agreement only to a
  people manager, as the application's page shows them. A count of service entries is shown to a
  reader of every entry the application holds, counting each, and to a person who may deploy a
  utility service, counting those that name the services they may deploy (D-188). An application
  is listed only for what the reader may see.
  """
  @spec on_template(Scope.t() | nil, Template.t()) :: on_template()
  def on_template(scope, %Template{id: id}) do
    entries =
      Repo.all(
        from e in TemplateRoleEntry,
          join: a in assoc(e, :application),
          where: e.template_id == ^id,
          group_by: a.id,
          select: {a, count(e.id)}
      )

    agreed =
      Repo.all(
        from g in TemplatePeopleAgreement,
          join: a in assoc(g, :application),
          where: g.template_id == ^id,
          select: a
      )

    services =
      Repo.all(
        from e in TemplateServiceEntry,
          join: a in assoc(e, :application),
          where: e.template_id == ^id,
          select: {a, e.service_id}
      )

    counts = Map.new(entries, fn {app, count} -> {app.id, count} end)
    agreed_ids = MapSet.new(agreed, & &1.id)
    service_ids = Enum.group_by(services, &elem(&1, 0).id, &elem(&1, 1))

    holding =
      (Enum.map(entries, &elem(&1, 0)) ++ agreed ++ Enum.map(services, &elem(&1, 0)))
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(& &1.name)

    shown = shown_to(scope, holding)

    # Listed only for what the reader may see that the template holds: a row for whatever else
    # would tell them what is hidden from them.
    {listed, others} =
      holding
      |> Enum.map(fn app ->
        %{entries?: entries?, people?: people?, services: services?} = shown.(app)

        %{
          application: app,
          role_entries: if(entries?, do: Map.get(counts, app.id, 0)),
          agreement?: if(people?, do: MapSet.member?(agreed_ids, app.id)),
          service_entries:
            case Enum.count(Map.get(service_ids, app.id, []), services?) do
              0 -> nil
              count -> count
            end
        }
      end)
      |> Enum.split_with(
        &(&1.role_entries not in [nil, 0] or &1.agreement? == true or
            &1.service_entries != nil)
      )

    %{listed: listed, others: length(others)}
  end

  # What the reader may set for each application: their grants read once, and not at all when the
  # template holds nothing, as most do not.
  defp shown_to(_scope, []),
    do: fn _app -> %{entries?: false, people?: false, services: fn _service_id -> false end} end

  defp shown_to(scope, _holding) do
    person = principal(scope)
    people? = Authority.allowed?(person, @people, :platform)
    held = Authority.scopes(person, @bind)
    deploys = Authority.scopes(person, @deploy)
    approves = Authority.scopes(person, @approve)
    over? = fn held, id -> Enum.any?(held, &Authority.contains?(&1, {:application, id})) end

    fn app ->
      reader? = over?.(deploys, app.id) or over?.(approves, app.id)

      %{
        entries?: over?.(held, app.id),
        people?: people?,
        # D-188: every entry for a reader of the application's, else those of the services the
        # reader deploys.
        services: fn service_id -> reader? or over?.(deploys, service_id) end
      }
    end
  end

  @doc """
  The people a role entry may name, for a reader who holds `ehos.role_binding.manage` somewhere:
  each enabled person's address and id, in the order of the address (D-161, rule 1).
  """
  @spec person_options(Scope.t() | nil) :: [{String.t(), Ecto.UUID.t()}]
  def person_options(scope), do: RoleBindings.person_options(scope)

  @doc "The most role entries a template holds for one application."
  @spec max_role_entries() :: pos_integer()
  def max_role_entries, do: @max_role_entries

  @doc """
  The role entries `template` holds for `application`, in the order of the role and then of when
  each was set, for `scope`, who needs `ehos.role_binding.manage` over the application.
  """
  @spec role_entries(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, [listed()]} | {:error, :forbidden | :not_found}
  def role_entries(scope, application, template) do
    given = given(%{"application" => application, "template" => template})
    action = "environment_template.read_entries"

    with {:ok, app, template} <- found(scope, application, template, @bind, action, given),
         :ok <- may(scope, @bind, {:application, app.id}, action, given) do
      {:ok, list_role_entries(app, template)}
    end
  end

  @doc """
  Sets a role entry on `template` for `application`: `person_id`, a person's principal id, and
  `role`, a role in the application's namespace, as a decision of `scope`, who needs
  `ehos.role_binding.manage` over the application.

  Refused, and recorded up to D-169's bound: `:platform_role` for a role of EHOS's own;
  `:wrong_application` for a role of another application; `:unknown_role` for anything that is no
  role name; `:unknown_principal` for an id that names no enabled person; `:already_set` when the
  template holds that entry; `:too_many_entries` when it holds #{@max_role_entries} for the
  application.
  """
  @spec set_role_entry(Scope.t() | nil, String.t(), String.t(), term(), term()) ::
          {:ok, TemplateRoleEntry.t()} | {:error, refusal()}
  def set_role_entry(scope, application, template, person_id, role) do
    action = "environment_template.set_role_entry"

    given =
      given(%{
        "application" => application,
        "template" => template,
        "person" => person_id,
        "role" => role
      })

    with {:ok, app, template} <- found(scope, application, template, @bind, action, given),
         entry = [capability: @bind, scope: {:application, app.id}, details: given],
         :ok <- may_decide(scope, @bind, {:application, app.id}, action, entry) do
      decide(scope, action, entry, fn -> set_decided(scope, app, template, person_id, role) end)
    end
  end

  defp set_decided(scope, app, template, person_id, role) do
    with {:ok, setter} <- allowed(scope, @bind, {:application, app.id}),
         :ok <- application_role(role, app),
         {:ok, person} <- enabled_person(person_id),
         {:ok, locked} <- lock_template(template),
         :ok <- below_limit(locked, app),
         {:ok, entry} <- insert_entry(locked, app, person, role, setter) do
      {:ok, entry,
       subject_id: person.id,
       details: Map.merge(details(app, locked), %{"person" => person.id, "role" => role})}
    end
  end

  @doc """
  Removes the role entry `entry_id` from `template` for `application`, as a decision of `scope`,
  who needs `ehos.role_binding.manage` over the application. An environment that already has the
  role binding keeps it (D-161, rule 7). Refused, and recorded up to D-169's bound, as
  `:not_found` when the template holds no such entry for the application.
  """
  @spec remove_role_entry(Scope.t() | nil, String.t(), String.t(), term()) ::
          {:ok, TemplateRoleEntry.t()} | {:error, refusal()}
  def remove_role_entry(scope, application, template, entry_id) do
    action = "environment_template.remove_role_entry"

    given =
      given(%{"application" => application, "template" => template, "entry" => entry_id})

    with {:ok, app, template} <- found(scope, application, template, @bind, action, given),
         entry = [capability: @bind, scope: {:application, app.id}, details: given],
         :ok <- may_decide(scope, @bind, {:application, app.id}, action, entry) do
      decide(scope, action, entry, fn -> remove_decided(scope, app, template, entry_id) end)
    end
  end

  defp remove_decided(scope, app, template, entry_id) do
    with {:ok, _setter} <- allowed(scope, @bind, {:application, app.id}),
         {:ok, locked} <- lock_template(template),
         {:ok, entry} <- held_entry(locked, app, entry_id) do
      {:ok, Repo.delete!(entry),
       subject_id: entry.person_id,
       details:
         Map.merge(details(app, locked), %{"person" => entry.person_id, "role" => entry.role})}
    end
  end

  @doc """
  The standing people agreement `template` holds for `application`, or nil when it holds none, for
  `scope`, who needs `ehos.people.manage` at the whole platform.
  """
  @spec people_agreement(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, agreement() | nil} | {:error, :forbidden | :not_found}
  def people_agreement(scope, application, template) do
    given = given(%{"application" => application, "template" => template})
    action = "environment_template.read_entries"

    with {:ok, app, template} <- found(scope, application, template, @people, action, given),
         :ok <- may(scope, @people, :platform, action, given) do
      {:ok, agreement_of(template, app)}
    end
  end

  @doc """
  Sets `template`'s standing people agreement for `application`, as a decision of `scope`, who
  needs `ehos.people.manage` at the whole platform. `named` holds its parts, as
  `Ehos.People.Parts.named/1` reads them. Setting them again changes both, and makes `scope` who
  set it. Nothing asks on a template, so nothing bounds them: each environment is held to what its
  deployment asks.

  A request that names no part, as an `ehosctl` older than the parts sends it, leaves one already
  set as it is, and sets a new one for the whole company with no check. Anything that is not the
  two parts is refused as `:invalid`. Each is recorded.
  """
  @spec agree_people(Scope.t() | nil, String.t(), String.t(), map()) ::
          {:ok, agreement()} | {:error, refusal()}
  def agree_people(scope, application, template, named \\ %{}) do
    action = "environment_template.agree_people"
    given = given(%{"application" => application, "template" => template})
    named = Parts.named(named)

    # What a refusal records: the parts asked for, when they are parts.
    asked = with({:ok, parts} <- named, do: Parts.details(parts), else: (_invalid -> %{}))

    with {:ok, app, template} <- found(scope, application, template, @people, action, given),
         entry = [
           capability: @people,
           scope: {:application, app.id},
           details: Map.merge(given, asked)
         ],
         :ok <- may_decide(scope, @people, :platform, action, entry) do
      decide(scope, action, entry, fn -> agree_decided(scope, app, template, named) end)
    end
  end

  defp agree_decided(scope, app, template, named) do
    with {:ok, setter} <- allowed(scope, @people, :platform),
         {:ok, parts} <- named,
         {:ok, locked} <- lock_template(template) do
      agreement = agreed(agreement(locked, app), locked, app, setter, parts)
      {:ok, labelled(agreement), details: agreement_details(app, locked, agreement)}
    end
  end

  defp agreement_details(app, template, agreement),
    do: Map.merge(details(app, template), Parts.details(Parts.of(agreement)))

  @doc """
  Withdraws `template`'s standing people agreement for `application`, as a decision of `scope`, who
  needs `ehos.people.manage` at the whole platform. An environment that already has the agreement
  keeps it until a people manager withdraws it there (D-161, rule 7). Refused, and recorded up to
  D-169's bound, as `:not_found` when the template holds none for the application.
  """
  @spec withdraw_people(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, agreement()} | {:error, refusal()}
  def withdraw_people(scope, application, template) do
    action = "environment_template.withdraw_people"
    given = given(%{"application" => application, "template" => template})

    with {:ok, app, template} <- found(scope, application, template, @people, action, given),
         entry = [capability: @people, scope: {:application, app.id}, details: given],
         :ok <- may_decide(scope, @people, :platform, action, entry) do
      decide(scope, action, entry, fn -> withdraw_decided(scope, app, template) end)
    end
  end

  defp withdraw_decided(scope, app, template) do
    with {:ok, _setter} <- allowed(scope, @people, :platform),
         {:ok, locked} <- lock_template(template),
         %TemplatePeopleAgreement{} = agreement <- agreement(locked, app) || {:error, :not_found} do
      {:ok, agreement |> Repo.delete!() |> labelled(),
       details: agreement_details(app, locked, agreement)}
    end
  end

  defp agreement(template, app),
    do: Repo.get_by(TemplatePeopleAgreement, template_id: template.id, application_id: app.id)

  # Of one template, or of every template when it is nil.
  defp list_role_entries(app, template) do
    entries =
      Repo.all(
        from e in TemplateRoleEntry,
          where: e.application_id == ^app.id,
          where: ^if(template, do: dynamic([e], e.template_id == ^template.id), else: true),
          order_by: [e.role, e.inserted_at, e.id]
      )

    labels =
      entries
      |> Enum.flat_map(&[&1.person_id, &1.set_by_id])
      |> Principals.labels()

    for entry <- entries do
      %{
        entry: entry,
        person: get_in(labels, [entry.person_id, :label]),
        set_by: get_in(labels, [entry.set_by_id, :label])
      }
    end
  end

  defp agreements_of(app) do
    agreements = Repo.all(from g in TemplatePeopleAgreement, where: g.application_id == ^app.id)
    labels = agreements |> Enum.map(& &1.agreed_by_id) |> Principals.labels()

    Map.new(agreements, fn agreement ->
      {agreement.template_id,
       %{agreement: agreement, agreed_by: get_in(labels, [agreement.agreed_by_id, :label])}}
    end)
  end

  defp agreement_of(template, app) do
    case agreement(template, app) do
      nil -> nil
      agreement -> labelled(agreement)
    end
  end

  defp labelled(agreement) do
    labels = Principals.labels([agreement.agreed_by_id])
    %{agreement: agreement, agreed_by: get_in(labels, [agreement.agreed_by_id, :label])}
  end

  # D-161, rule 1: a role of the application's own, never EHOS's, in the form a manifest may declare
  # one. Whether a version declares it is asked when a version is in force, since a later one may
  # add it.
  defp application_role("ehos." <> _role, _app), do: {:error, :platform_role}

  defp application_role(role, %Application{name: name}) when is_binary(role) do
    cond do
      Manifest.role_name?(role, name) -> :ok
      String.starts_with?(role, name <> ".") -> {:error, :unknown_role}
      String.contains?(role, ".") -> {:error, :wrong_application}
      true -> {:error, :unknown_role}
    end
  end

  defp application_role(_role, _app), do: {:error, :unknown_role}

  # D-161, rule 1: a person, not an agent; #714: a disabled person is bound nothing.
  defp enabled_person(id) do
    with true <- uuid?(id),
         %Principal{kind: :person} = principal <- Repo.get(Principal, id),
         %Person{} = person <- Repo.get(Person, id),
         false <- Person.disabled?(person) do
      {:ok, principal}
    else
      _ -> {:error, :unknown_principal}
    end
  end

  defp below_limit(template, app) do
    held =
      Repo.aggregate(
        from(e in TemplateRoleEntry,
          where: e.template_id == ^template.id and e.application_id == ^app.id
        ),
        :count
      )

    if held < @max_role_entries,
      do: :ok,
      else: {:error, :too_many_entries, details: %{"limit" => @max_role_entries}}
  end

  defp insert_entry(template, app, person, role, setter) do
    %TemplateRoleEntry{
      template_id: template.id,
      application_id: app.id,
      person_id: person.id,
      role: role,
      set_by_id: setter.id
    }
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.unique_constraint(:role, name: :environment_template_role_entries_once)
    |> Repo.insert()
    |> case do
      {:ok, entry} -> {:ok, entry}
      {:error, %Ecto.Changeset{}} -> {:error, :already_set}
    end
  end

  defp held_entry(template, app, entry_id) do
    with true <- uuid?(entry_id),
         %TemplateRoleEntry{} = entry <-
           Repo.get_by(TemplateRoleEntry,
             id: entry_id,
             template_id: template.id,
             application_id: app.id
           ) do
      {:ok, entry}
    else
      _ -> {:error, :not_found}
    end
  end

  # The agreement after the decision, from the one that stood, under the template's lock.
  defp agreed(%TemplatePeopleAgreement{} = standing, _template, _app, _setter, nil), do: standing

  defp agreed(%TemplatePeopleAgreement{} = standing, _template, _app, setter, %Parts{} = parts) do
    standing
    |> Ecto.Changeset.change(
      list: parts.list,
      checks_capabilities: parts.checks_capabilities,
      agreed_by_id: setter.id,
      inserted_at: DateTime.utc_now(:second)
    )
    |> Repo.update!()
  end

  defp agreed(nil, template, app, setter, parts) do
    parts = parts || Parts.company()

    Repo.insert!(%TemplatePeopleAgreement{
      template_id: template.id,
      application_id: app.id,
      agreed_by_id: setter.id,
      list: parts.list,
      checks_capabilities: parts.checks_capabilities
    })
  end

  # The application and the template, looked up by name. A name that is none is told only to
  # someone who holds `capability` over what would contain it (D-82's way).
  defp found(scope, application, template, capability, action, given)
       when is_binary(application) and is_binary(template) do
    app = Applications.get_application_by_name(application)

    case {app, Repo.one(from t in Templates.current(), where: t.name == ^template)} do
      {%Application{} = app, %Template{} = template} -> {:ok, app, template}
      {app, _none} -> unknown(scope, app, capability, action, given)
    end
  end

  defp found(scope, _application, _template, capability, action, given),
    do: unknown(scope, nil, capability, action, given)

  defp unknown(scope, app, capability, action, given) do
    at = if app && capability == @bind, do: {:application, app.id}, else: :platform

    if Authority.allowed?(principal(scope), capability, at) do
      {:error, :not_found}
    else
      refused(scope, action, capability: capability, details: given)
    end
  end

  defp details(app, template),
    do: %{
      "application" => app.name,
      "template" => template.name,
      "template_id" => template.id
    }
end
