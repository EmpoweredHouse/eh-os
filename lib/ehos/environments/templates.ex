defmodule Ehos.Environments.Templates do
  @moduledoc """
  The templates ephemeral environments are made from (D-98): the installation's, kept by whoever
  holds `ehos.environment.manage` on the whole platform, through the console, the API and
  `ehosctl`. Each change is a decision, recorded allowed or refused.

  A template names, for each kind of need, the resource an environment made from it binds by
  default, and only a resource serving non-production may be named (D-57): one serving production
  is refused when it is named, so no environment made from a template can reach production's
  data. It names the seed profile its environments' applications are seeded with, and at most one
  template is the installation's default. Removing a template keeps its row, which environments
  made from it name, and frees its name.

  Whoever may read the environments may read the templates.
  """

  import Ecto.Query, warn: false

  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Environments

  alias Ehos.Environments.{
    Template,
    TemplateBinding,
    TemplatePeopleAgreement,
    TemplateRoleEntry,
    TemplateServiceEntry
  }

  alias Ehos.Repo

  @manage Authority.capability!("ehos.environment.manage")

  @typedoc "Why a change to a template was refused."
  @type refusal ::
          :forbidden
          | :not_found
          | :not_classified
          | :not_listed
          | :gone
          | :across_the_line
          | :default_taken
          | :no_binding
          | :in_use
          | Ecto.Changeset.t()

  @typedoc """
  A resource a template may name: `Ehos.Resources.Resource`, which this context does not name.
  """
  @type resource :: %{
          :id => Ecto.UUID.t(),
          :name => String.t(),
          :kind => String.t(),
          optional(atom()) => term()
        }

  @doc "The templates that are not removed, as a query to build on."
  @spec current() :: Ecto.Query.t()
  def current, do: from(t in Template, where: is_nil(t.removed_at))

  @doc """
  Every template that is not removed, in the order of its name, with its bindings and their
  resources, for `scope`, as `Ehos.Environments.list/1` lets them read the environments.
  """
  @spec list(Scope.t() | nil) :: {:ok, [Template.t()]} | {:error, :forbidden}
  def list(scope) do
    with :ok <- Environments.may_read(scope, "environment.read"), do: {:ok, list_templates()}
  end

  @doc "The template named `name`, not removed, with its bindings, for `scope`, as `list/1`."
  @spec fetch(Scope.t() | nil, String.t()) ::
          {:ok, Template.t()} | {:error, :forbidden | :not_found}
  def fetch(scope, name) when is_binary(name) do
    with :ok <- Environments.may_read(scope, "environment.read") do
      template_found(name)
    end
  end

  defp template_found(name) do
    case get_template_by_name(name) do
      nil -> {:error, :not_found}
      template -> {:ok, template}
    end
  end

  @doc "Every template that is not removed, in the order of its name, with its bindings."
  @spec list_templates() :: [Template.t()]
  def list_templates do
    Repo.all(from t in current(), order_by: t.name, preload: ^bindings_preload())
  end

  @doc "The template named `name` with its bindings, or nil when there is none or it is removed."
  @spec get_template_by_name(String.t()) :: Template.t() | nil
  def get_template_by_name(name) when is_binary(name) do
    Repo.one(from t in current(), where: t.name == ^name, preload: ^bindings_preload())
  end

  @doc "The installation's default template, with its bindings, or nil when none is."
  @spec default_template() :: Template.t() | nil
  def default_template do
    Repo.one(from t in current(), where: t.default, preload: ^bindings_preload())
  end

  defp bindings_preload do
    [bindings: from(b in TemplateBinding, order_by: b.kind, preload: :resource)]
  end

  @doc "A changeset for the form that creates a template."
  @spec change_template(map()) :: Ecto.Changeset.t()
  def change_template(attrs \\ %{}), do: Template.create_changeset(%Template{}, attrs)

  @doc """
  Creates a template from its `name`, `seed_profile`, `default`, `quota` and `limits` (D-98, each
  held to the installation's ceiling, `:invalid` otherwise), as a decision of `scope`, who needs
  `ehos.environment.manage` on the whole platform. A template made the default takes that place
  from the one that had it.
  """
  @spec create(Scope.t() | nil, map()) :: {:ok, Template.t()} | {:error, refusal()}
  def create(scope, attrs) do
    changeset = Template.create_changeset(%Template{}, attrs)

    entry = [
      capability: @manage,
      # What was typed, as the record keeps it (D-46); a name accepted is shorter.
      details: given(attrs, ["name", "seed_profile", "default", "quota", "limits"])
    ]

    Audit.decide(scope, "environment_template.create", entry, fn ->
      with :ok <- permitted(scope),
           {:ok, taken_from} <- default_taken_from_others(changeset, nil),
           {:ok, template} <- changeset |> Repo.insert() |> default_race() do
        {:ok, %{template | bindings: []}, details: details(template, taken_from)}
      end
    end)
  end

  @doc """
  Changes `template`'s seed profile, whether it is the installation's default, and its quota and
  limits, as a decision of `scope`, who needs `ehos.environment.manage`. An environment made from
  it before keeps what it was made with (D-98).
  """
  @spec update(Scope.t() | nil, Template.t(), map()) :: {:ok, Template.t()} | {:error, refusal()}
  def update(scope, %Template{} = template, attrs) do
    entry = [
      capability: @manage,
      details:
        Map.merge(
          details(template),
          given(attrs, ["seed_profile", "default", "quota", "limits"])
        )
    ]

    Audit.decide(scope, "environment_template.update", entry, fn ->
      with :ok <- permitted(scope),
           %Template{} = locked <- lock_current(template.id),
           changeset = Template.update_changeset(locked, attrs),
           {:ok, taken_from} <- default_taken_from_others(changeset, locked.id),
           {:ok, updated} <- changeset |> Repo.update() |> default_race() do
        {:ok, with_bindings(updated), details: details(updated, taken_from)}
      else
        nil -> {:error, :not_found}
        refused -> refused
      end
    end)
  end

  @doc """
  Removes `template`, as a decision of `scope`, who needs `ehos.environment.manage`: its row is kept
  with `removed_at`, no longer the default, and its name is free again. Environments made from it
  keep what they were made with.

  Refused as `:in_use` while anything names it. `held_by` gives what of another context names a
  template's id, and is asked inside the removal, under the template's lock. The console, EHOS's
  API and every other caller remove through `Ehos.Secrets.remove_template/2`, which gives it.
  """
  @spec remove(Scope.t() | nil, Template.t(), (Ecto.UUID.t() -> [String.t()])) ::
          {:ok, Template.t()} | {:error, refusal()}
  def remove(scope, %Template{} = template, held_by) when is_function(held_by, 1) do
    entry = [capability: @manage, details: details(template)]

    Audit.decide(scope, "environment_template.remove", entry, fn ->
      with :ok <- permitted(scope),
           %Template{} = locked <- lock_current(template.id),
           :ok <- not_in_use(locked, held_by) do
        removed =
          locked
          |> Ecto.Changeset.change(removed_at: DateTime.utc_now(:second), default: false)
          |> Repo.update!()

        # A default removed leaves the installation with none, which the record says.
        {:ok, removed, details: %{"was_default" => locked.default}}
      else
        nil -> {:error, :not_found}
        refused -> refused
      end
    end)
  end

  # #503: its applications' defaults are deleted first, by their own decisions: a template of the
  # same name made later starts with none, and nobody else may delete them. D-161, rule 9: so are
  # its role entries and standing people agreements, by whoever may set them; D-188, rule 7: and its
  # service entries.
  defp not_in_use(%Template{id: id}, held_by) do
    named_by =
      held_by.(id) ++
        for {name, query} <- [
              {"role_entries", where(TemplateRoleEntry, template_id: ^id)},
              {"people_agreements", where(TemplatePeopleAgreement, template_id: ^id)},
              {"service_entries", where(TemplateServiceEntry, template_id: ^id)}
            ],
            Repo.exists?(query),
            do: name

    if named_by == [], do: :ok, else: {:error, :in_use, details: %{"named_by" => named_by}}
  end

  @doc """
  The ids of the templates that hold a role entry, a standing people agreement (D-161) or a
  service entry (D-188) for any application, which keep each from removal as `remove/3` refuses it, for the Templates
  page: one query each.
  """
  @spec holding_entries() :: MapSet.t(Ecto.UUID.t())
  def holding_entries do
    entries = Repo.all(from e in TemplateRoleEntry, distinct: true, select: e.template_id)
    agreed = Repo.all(from a in TemplatePeopleAgreement, distinct: true, select: a.template_id)
    services = Repo.all(from e in TemplateServiceEntry, distinct: true, select: e.template_id)
    MapSet.new(entries ++ agreed ++ services)
  end

  @doc "The names of the environment templates not removed, in their order, and nothing else."
  @spec names() :: [String.t()]
  def names, do: Repo.all(from t in current(), order_by: t.name, select: t.name)

  @doc "The `id` and `name` of each environment template not removed, in the order of names."
  @spec ids_and_names() :: [%{id: Ecto.UUID.t(), name: String.t()}]
  def ids_and_names,
    do: Repo.all(from t in current(), order_by: t.name, select: %{id: t.id, name: t.name})

  @doc """
  The environment templates of `ids`, removed ones included, for what names one as its origin.
  """
  @spec by_ids([Ecto.UUID.t()]) :: [Template.t()]
  def by_ids(ids), do: Repo.all(from t in Template, where: t.id in ^ids)

  @doc """
  How a role binding or a people agreement names the environment template it came from (D-161):
  its name, marked when it is removed, since a later template may take the name; nil for none.
  """
  @spec origin(Template.t() | nil) :: String.t() | nil
  def origin(nil), do: nil
  def origin(%Template{name: name, removed_at: nil}), do: name
  def origin(%Template{name: name}), do: "#{name} (removed)"

  @doc """
  Whether `template` holds a role entry or a standing people agreement (D-161), or a service entry
  (D-188).
  """
  @spec holds_entries?(Template.t()) :: boolean()
  def holds_entries?(%Template{id: id}),
    do:
      Repo.exists?(where(TemplateRoleEntry, template_id: ^id)) or
        Repo.exists?(where(TemplatePeopleAgreement, template_id: ^id)) or
        Repo.exists?(where(TemplateServiceEntry, template_id: ^id))

  @doc """
  Names `resource` as `template`'s default for its kind of need, in place of the one it named, as
  a decision of `scope`, who needs `ehos.environment.manage`.

  `checked` reads the resource again and refuses one the template may not name, and is asked
  inside the decision, under the template's lock. The console, EHOS's API and every other caller
  bind through `Ehos.Resources.bind_template/3`, which gives D-57's check: refused for a resource
  whose class is not set, and for one serving production.
  """
  @spec bind(
          Scope.t() | nil,
          Template.t(),
          resource(),
          (resource() -> {:ok, resource()} | {:error, refusal()})
        ) :: {:ok, TemplateBinding.t()} | {:error, refusal()}
  def bind(scope, %Template{} = template, %{id: _, name: _, kind: _} = resource, checked)
      when is_function(checked, 1) do
    entry = [
      capability: @manage,
      details:
        Map.merge(details(template), %{"resource" => resource.name, "kind" => resource.kind})
    ]

    Audit.decide(scope, "environment_template.bind", entry, fn ->
      with :ok <- permitted(scope),
           %Template{} = locked <- lock_current(template.id),
           {:ok, resource} <- checked.(resource) do
        put_binding(locked, resource)
      else
        nil -> {:error, :not_found}
        refused -> refused
      end
    end)
  end

  defp put_binding(template, resource) do
    existing =
      Repo.one(
        from b in TemplateBinding,
          where: b.template_id == ^template.id and b.kind == ^resource.kind
      )

    result =
      (existing || %TemplateBinding{template_id: template.id, kind: resource.kind})
      |> TemplateBinding.changeset(%{resource_id: resource.id})
      |> Repo.insert_or_update()

    with {:ok, binding} <- result do
      {:ok, %{binding | resource: resource},
       details: if(existing, do: %{"replaced" => existing.resource_id}, else: %{})}
    end
  end

  @doc """
  Removes `template`'s default for the kind of need `kind`, as a decision of `scope`, who needs
  `ehos.environment.manage`. An environment made from it later has no default of that kind until
  one is bound there. Refused as `:no_binding` when it names none of that kind, and as `:not_found`
  when the template is removed.
  """
  @spec unbind(Scope.t() | nil, Template.t(), String.t()) ::
          {:ok, TemplateBinding.t()} | {:error, refusal()}
  def unbind(scope, %Template{} = template, kind) when is_binary(kind) do
    entry = [
      capability: @manage,
      details: Map.put(details(template), "kind", Audit.given(kind))
    ]

    Audit.decide(scope, "environment_template.unbind", entry, fn ->
      with :ok <- permitted(scope),
           %Template{} = locked <- lock_current(template.id),
           %TemplateBinding{} = binding <-
             Repo.one(
               from b in TemplateBinding,
                 where: b.template_id == ^locked.id and b.kind == ^kind
             ) || {:error, :no_binding} do
        {:ok, Repo.delete!(binding), []}
      else
        nil -> {:error, :not_found}
        refused -> refused
      end
    end)
  end

  @doc """
  `:ok` when `scope` may change templates, asked before a template is looked up by a name the
  caller gave, as `Ehos.Environments.may_manage/3` asks it for environments; otherwise the refusal
  is recorded as `action`, and `{:error, :forbidden}`.
  """
  @spec may_manage(Scope.t() | nil, Audit.action(), map()) :: :ok | {:error, :forbidden}
  def may_manage(scope, action, details), do: Environments.may_manage(scope, action, details)

  defp permitted(%Scope{via: :release}), do: :ok

  defp permitted(scope) do
    if Environments.manage?(scope), do: :ok, else: {:error, :forbidden}
  end

  # Held until the decision commits: a removal, a binding and a change to one template wait for
  # each other, and one removed meanwhile is seen as gone.
  defp lock_current(id),
    do: Repo.one(from t in current(), where: t.id == ^id, lock: "FOR UPDATE")

  # The default's place is taken from whichever template had it, in the same transaction, and the
  # record names it; two decisions that both take it meet at the unique index (`default_race/1`).
  defp default_taken_from_others(changeset, id) do
    if Ecto.Changeset.get_change(changeset, :default) == true do
      others = from t in current(), where: t.default, select: t.name
      others = if id, do: where(others, [t], t.id != ^id), else: others

      {_count, names} =
        Repo.update_all(others, set: [default: false, updated_at: DateTime.utc_now(:second)])

      {:ok, names}
    else
      {:ok, []}
    end
  end

  # The unique index on the default is met only by another decision that took it meanwhile: a
  # conflict to try again, not a field the caller got wrong.
  defp default_race({:error, %Ecto.Changeset{errors: errors} = changeset}) do
    case errors[:default] do
      {_message, opts} -> if opts[:constraint] == :unique, do: {:error, :default_taken}
      nil -> nil
    end || {:error, changeset}
  end

  defp default_race(result), do: result

  defp with_bindings(template),
    do: Repo.preload(template, [bindings: bindings_preload()[:bindings]], force: true)

  defp details(%Template{} = template),
    do: %{"template_id" => template.id, "name" => template.name}

  # What a creation or a change left: the profile, whether it is the default, the quota and limits
  # (D-98), held to the ceiling and so bounded, and which template the default was taken from.
  defp details(%Template{} = template, taken_from) do
    template
    |> details()
    |> Map.merge(%{
      "seed_profile" => template.seed_profile,
      "default" => template.default,
      "quota" => template.quota,
      "limits" => template.limits
    })
    |> then(&if(taken_from == [], do: &1, else: Map.put(&1, "default_taken_from", taken_from)))
  end

  # What was given, as the record keeps it (D-46): text cut, and a default that means true or false
  # kept as one, as an allowed decision records it.
  defp given(attrs, keys) do
    attrs
    |> stringified()
    |> Map.take(keys)
    |> Map.new(fn
      {"default", value} when is_boolean(value) -> {"default", value}
      # A form's checkbox sends text.
      {"default", "true"} -> {"default", true}
      {"default", "false"} -> {"default", false}
      {key, value} -> {key, Audit.given(value)}
    end)
  end

  defp stringified(attrs), do: Map.new(attrs, fn {key, value} -> {to_string(key), value} end)
end
