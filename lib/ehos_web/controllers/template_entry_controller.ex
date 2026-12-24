defmodule EhosWeb.TemplateEntryController do
  @moduledoc """
  Reads and changes what an environment template holds for one application about who may use an
  ephemeral environment made from it (D-161), through EHOS's API, for a caller
  `EhosWeb.Plugs.APIAuth` has authenticated, by the functions of `Ehos.TemplateEntries`:

  - `GET …/role-entries` lists the role entries: each person, role, and who set it;
  - `POST …/role-entries` with `{"person": "<principal id>", "role": "<application>.<role>"}` sets
    one;
  - `DELETE …/role-entries/:id` removes one;
  - `GET …/people` says whether the template holds a standing people agreement, its two parts, and
    who set it;
  - `POST …/people` with `{"list": "company" | "application", "capabilities": "check"}` sets it,
    `capabilities` left out for no check, and with neither leaves one already set as it is;
    `DELETE …/people` withdraws it.

  `…` is `/api/v1/applications/:name/templates/:template`, as a template's secret defaults are.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Environments.{TemplatePeopleAgreement, TemplateRoleEntry}
  alias Ehos.People.Parts
  alias Ehos.TemplateEntries
  alias EhosWeb.PeopleLive

  @doc """
  `GET /api/v1/applications/:name/templates/:template/role-entries`: the template's role entries
  for the application.
  """
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, %{"name" => application, "template" => template}) do
    case TemplateEntries.role_entries(conn.assigns.current_scope, application, template) do
      {:ok, entries} ->
        json(conn, %{
          application: application,
          template: template,
          role_entries: Enum.map(entries, &listed/1)
        })

      {:error, reason} ->
        refused(conn, :role_entries, reason, application, template)
    end
  end

  @doc "`POST /api/v1/applications/:name/templates/:template/role-entries`: adds a role entry."
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, %{"name" => application, "template" => template} = params) do
    scope = conn.assigns.current_scope

    case TemplateEntries.set_role_entry(
           scope,
           application,
           template,
           params["person"],
           params["role"]
         ) do
      {:ok, entry} ->
        conn |> put_status(:created) |> json(%{role_entry: entry(entry)})

      {:error, reason} ->
        refused(conn, :role_entries, reason, application, template)
    end
  end

  @doc """
  `DELETE /api/v1/applications/:name/templates/:template/role-entries/:id`: removes a role entry.
  """
  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"name" => application, "template" => template, "id" => id}) do
    case TemplateEntries.remove_role_entry(conn.assigns.current_scope, application, template, id) do
      {:ok, entry} -> json(conn, %{role_entry: entry(entry)})
      {:error, reason} -> refused(conn, :role_entries, reason, application, template)
    end
  end

  @doc """
  `GET /api/v1/applications/:name/templates/:template/people`: whether the application may read
  the people in the template's environments.
  """
  @spec people(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def people(conn, %{"name" => application, "template" => template}) do
    case TemplateEntries.people_agreement(conn.assigns.current_scope, application, template) do
      {:ok, nil} ->
        json(conn, agreed(application, template, nil))

      {:ok, %{agreement: agreement, agreed_by: agreed_by}} ->
        json(
          conn,
          agreed(application, template, shown(%{agreement: agreement, agreed_by: agreed_by}))
        )

      {:error, reason} ->
        refused(conn, :people, reason, application, template)
    end
  end

  @doc "`POST /api/v1/applications/:name/templates/:template/people`: agrees how far it may."
  @spec people_agree(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def people_agree(conn, %{"name" => application, "template" => template} = params) do
    scope = conn.assigns.current_scope
    # Everything the caller sent but the place, so a misspelt part is refused and not passed over.
    named = Map.drop(params, Map.keys(conn.path_params))

    case TemplateEntries.agree_people(scope, application, template, named) do
      {:ok, agreement} -> json(conn, agreed(application, template, shown(agreement)))
      {:error, reason} -> refused(conn, :people, reason, application, template)
    end
  end

  @doc """
  `DELETE /api/v1/applications/:name/templates/:template/people`: withdraws that agreement.
  """
  @spec people_withdraw(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def people_withdraw(conn, %{"name" => application, "template" => template}) do
    case TemplateEntries.withdraw_people(conn.assigns.current_scope, application, template) do
      {:ok, agreement} -> json(conn, agreed(application, template, shown(agreement)))
      {:error, reason} -> refused(conn, :people, reason, application, template)
    end
  end

  defp listed(%{entry: entry, person: person, set_by: set_by}),
    do: entry |> entry() |> Map.merge(%{person_email: person, set_by: set_by})

  defp entry(%TemplateRoleEntry{} = entry) do
    %{
      id: entry.id,
      person: entry.person_id,
      role: entry.role,
      set_at: entry.updated_at
    }
  end

  defp shown(%{agreement: %TemplatePeopleAgreement{} = agreement, agreed_by: agreed_by}),
    do:
      agreement
      |> Parts.of()
      |> Parts.to_map()
      |> Map.merge(%{
        agreed_by_id: agreement.agreed_by_id,
        agreed_by: agreed_by,
        agreed_at: agreement.inserted_at
      })

  # Each answer about the people agreement names the place it is about, as the reading does.
  defp agreed(application, template, agreement),
    do: %{application: application, template: template, people_agreement: agreement}

  defp refused(conn, kind, :forbidden, application, template),
    do: refuse(conn, :forbidden, :forbidden, forbidden(kind, application, template))

  defp refused(conn, _kind, reason, application, template),
    do: refuse(conn, status(reason), code(reason), message(reason, application, template))

  defp forbidden(:role_entries, application, template),
    do:
      "You cannot see or change the role entries of #{application} on the environment template " <>
        "#{template}. They need ehos.role_binding.manage over #{application}. Ask a person who " <>
        "manages role bindings for a role that grants it."

  defp forbidden(:people, application, template),
    do:
      "You cannot see or change the people agreement of #{application} on the environment " <>
        "template #{template}. It needs ehos.people.manage on the whole platform. Ask a person " <>
        "who manages role bindings on the whole platform for a role that grants it."

  # `unknown_principal` is a credential's code in docs/refusals.md, which a terminal answers by
  # signing in again; an entry naming nobody is `not_found`, as a role binding's is.
  defp code(:unknown_principal), do: :not_found
  defp code(reason), do: reason

  @doc """
  The sentence a refusal of `Ehos.TemplateEntries` is said with, for the application and the
  environment template it was about.
  """
  @spec message(atom(), String.t(), String.t()) :: String.t()
  def message(:not_found, application, template),
    do:
      "EHOS has no application #{application}, no environment template #{template}, or no such " <>
        "entry on it. Check the names."

  def message(:not_a_person, _application, _template),
    do:
      "Only a person sets or removes a role entry or a people agreement, not an agent. EHOS " <>
        "checks that person's authority again when an environment takes it."

  def message(:unknown_principal, _application, _template),
    do: "No enabled person has that id. A role entry names a person, not an agent."

  def message(:platform_role, _application, _template),
    do:
      "A role entry takes only a role of the application. Bind a platform role in each " <>
        "environment instead."

  def message(:wrong_application, application, _template),
    do:
      "The role is not a role of #{application}. A role of #{application} is written " <>
        "#{application}.<role>."

  def message(:unknown_role, application, _template),
    do:
      "That is not a role name. A role of #{application} is written #{application}.<role>, " <>
        "in lowercase letters, digits and underscores."

  def message(:already_set, _application, _template),
    do: "The environment template already holds this role entry."

  def message(:too_many_entries, application, template),
    do:
      "The environment template #{template} holds #{TemplateEntries.max_role_entries()} role " <>
        "entries for #{application}, the most it can hold. Remove one first."

  def message(:invalid, _application, _template), do: PeopleLive.reading_refusal(:invalid)

  # docs/refusals.md's kinds, as statuses.
  defp status(:not_found), do: :not_found
  defp status(:not_a_person), do: :forbidden
  defp status(:unknown_principal), do: :not_found

  defp status(reason)
       when reason in [:platform_role, :wrong_application, :unknown_role, :invalid],
       do: :unprocessable_entity

  defp status(_reason), do: :conflict
end
