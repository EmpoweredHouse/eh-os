defmodule EhosWeb.TemplateEntryController do
  @moduledoc """
  What an environment template holds for one application about who may use an ephemeral
  environment made from it (D-161), through EHOS's API, for a caller `EhosWeb.Plugs.APIAuth` has
  authenticated, by the functions of `Ehos.TemplateEntries`:

  - `GET …/role-entries` lists the role entries: each person, role, and who set it;
  - `POST …/role-entries` with `{"person": "<principal id>", "role": "<application>.<role>"}` sets
    one;
  - `DELETE …/role-entries/:id` removes one;
  - `GET …/people` says whether the template holds a standing people agreement, and who set it;
  - `POST …/people` sets it, and `DELETE …/people` withdraws it.

  `…` is `/api/v1/applications/:name/templates/:template`, as a template's secret defaults are.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Environments.{TemplatePeopleAgreement, TemplateRoleEntry}
  alias Ehos.TemplateEntries

  @doc false
  def index(conn, %{"name" => application, "template" => template}) do
    case TemplateEntries.role_entries(conn.assigns.current_scope, application, template) do
      {:ok, entries} ->
        json(conn, %{
          application: application,
          template: template,
          role_entries: Enum.map(entries, &listed/1)
        })

      {:error, reason} ->
        refused(conn, reason, application, template)
    end
  end

  @doc false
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
        refused(conn, reason, application, template)
    end
  end

  @doc false
  def delete(conn, %{"name" => application, "template" => template, "id" => id}) do
    case TemplateEntries.remove_role_entry(conn.assigns.current_scope, application, template, id) do
      {:ok, entry} -> json(conn, %{role_entry: entry(entry)})
      {:error, reason} -> refused(conn, reason, application, template)
    end
  end

  @doc false
  def people(conn, %{"name" => application, "template" => template}) do
    case TemplateEntries.people_agreement(conn.assigns.current_scope, application, template) do
      {:ok, nil} ->
        json(conn, %{application: application, template: template, people_agreement: nil})

      {:ok, %{agreement: agreement, agreed_by: agreed_by}} ->
        json(conn, %{
          application: application,
          template: template,
          people_agreement: Map.put(agreement(agreement), :agreed_by, agreed_by)
        })

      {:error, reason} ->
        refused(conn, reason, application, template)
    end
  end

  @doc false
  def people_agree(conn, %{"name" => application, "template" => template}) do
    case TemplateEntries.agree_people(conn.assigns.current_scope, application, template) do
      {:ok, agreement} -> json(conn, %{people_agreement: agreement(agreement)})
      {:error, reason} -> refused(conn, reason, application, template)
    end
  end

  @doc false
  def people_withdraw(conn, %{"name" => application, "template" => template}) do
    case TemplateEntries.withdraw_people(conn.assigns.current_scope, application, template) do
      {:ok, agreement} -> json(conn, %{people_agreement: agreement(agreement)})
      {:error, reason} -> refused(conn, reason, application, template)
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

  defp agreement(%TemplatePeopleAgreement{} = agreement),
    do: %{agreed_by_id: agreement.agreed_by_id, agreed_at: agreement.inserted_at}

  defp refused(conn, reason, application, template),
    do: refuse(conn, status(reason), code(reason), message(reason, application, template))

  # `unknown_principal` is a credential's code in docs/refusals.md, which a terminal answers by
  # signing in again; an entry naming nobody is `not_found`, as a role binding's is.
  defp code(:unknown_principal), do: :not_found
  defp code(reason), do: reason

  @doc """
  The sentence a refusal of `Ehos.TemplateEntries` is said with, for the application and the
  environment template it was about.
  """
  @spec message(atom(), String.t(), String.t()) :: String.t()
  def message(:forbidden, application, template),
    do:
      "You cannot change what the environment template #{template} holds for #{application}. " <>
        "A role entry needs ehos.role_binding.manage over the application, and a people " <>
        "agreement needs ehos.people.manage on the whole platform. Ask a person who manages " <>
        "role bindings for such a role."

  def message(:not_found, application, template),
    do:
      "EHOS has no application #{application}, no environment template #{template}, or no such " <>
        "entry on it. Check the names."

  def message(:unknown_principal, _application, _template),
    do: "No enabled person has that id. A role entry names a person, not an agent."

  def message(:platform_role, _application, _template),
    do:
      "A role entry takes only a role of the application. Bind a platform role in each " <>
        "environment instead."

  def message(:wrong_application, application, _template),
    do: "The role is not a role of #{application}. Its name starts with #{application}."

  def message(:unknown_role, application, _template),
    do: "That is not a role name. A role of #{application} is written #{application}.<role>."

  def message(:already_set, _application, _template),
    do: "The environment template already holds this role entry."

  def message(:too_many_entries, application, template),
    do:
      "The environment template #{template} holds #{TemplateEntries.max_role_entries()} role " <>
        "entries for #{application}, the most it can hold. Remove one first."

  # docs/refusals.md's kinds, as statuses.
  defp status(:forbidden), do: :forbidden
  defp status(:not_found), do: :not_found
  defp status(:unknown_principal), do: :not_found

  defp status(reason) when reason in [:platform_role, :wrong_application, :unknown_role],
    do: :unprocessable_entity

  defp status(_reason), do: :conflict
end
