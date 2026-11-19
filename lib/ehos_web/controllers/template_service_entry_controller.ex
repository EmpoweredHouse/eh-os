defmodule EhosWeb.TemplateServiceEntryController do
  @moduledoc """
  Reads and changes the service entries an environment template holds for one application
  (D-188): the utility services its ephemeral environments get a copy of, each from a production
  environment. Through EHOS's API, for a caller `EhosWeb.Plugs.APIAuth` has authenticated, by the
  functions of `Ehos.TemplateEntries`:

  - `GET …/service-entries` lists them: each service, its source, the hosts outside the service's
    version in force there names, and each side;
  - `POST …/service-entries` with `{"service": "<utility service>", "source": "<production
    environment>"}` sets one, for a person who may deploy the service;
  - `DELETE …/service-entries/:service` removes one;
  - `PUT …/service-entries/:service/application` with `{"hosts": ["<host>:<port>", …]}`, the
    hosts the person was shown, gives the application's side, for a person who may approve the
    application's releases; `DELETE` withdraws it.

  `…` is `/api/v1/applications/:name/templates/:template`, as a template's role entries are.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Environments.TemplateServiceEntry
  alias Ehos.TemplateEntries

  @doc """
  `GET /api/v1/applications/:name/templates/:template/service-entries`: the template's service
  entries for the application.
  """
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, %{"name" => application, "template" => template}) do
    case TemplateEntries.service_entries(conn.assigns.current_scope, application, template) do
      {:ok, entries} ->
        json(conn, %{
          application: application,
          template: template,
          service_entries: Enum.map(entries, &listed/1)
        })

      {:error, reason} ->
        refused(conn, reason, application, template)
    end
  end

  @doc "`POST /api/v1/applications/:name/templates/:template/service-entries`: sets an entry."
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, %{"name" => application, "template" => template} = params) do
    scope = conn.assigns.current_scope

    case TemplateEntries.set_service_entry(
           scope,
           application,
           template,
           text(params["service"]),
           text(params["source"])
         ) do
      {:ok, entry} -> json(conn, %{service_entry: listed(entry)})
      {:error, reason} -> refused(conn, reason, application, template)
    end
  end

  @doc """
  `DELETE /api/v1/applications/:name/templates/:template/service-entries/:service`: removes an
  entry.
  """
  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"name" => application, "template" => template, "service" => service}) do
    scope = conn.assigns.current_scope

    case TemplateEntries.remove_service_entry(scope, application, template, service) do
      {:ok, %TemplateServiceEntry{}} ->
        json(conn, %{application: application, template: template, service: service})

      {:error, reason} ->
        refused(conn, reason, application, template)
    end
  end

  @doc """
  `PUT /api/v1/applications/:name/templates/:template/service-entries/:service/application`:
  gives the application's side for the hosts shown.
  """
  @spec agree(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def agree(
        conn,
        %{"name" => application, "template" => template, "service" => service} = params
      ) do
    scope = conn.assigns.current_scope

    case TemplateEntries.agree_service_entry(
           scope,
           application,
           template,
           service,
           params["hosts"]
         ) do
      {:ok, entry} -> json(conn, %{service_entry: listed(entry)})
      {:error, reason} -> refused(conn, reason, application, template)
    end
  end

  @doc """
  `DELETE /api/v1/applications/:name/templates/:template/service-entries/:service/application`:
  withdraws the application's side.
  """
  @spec withdraw(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def withdraw(conn, %{"name" => application, "template" => template, "service" => service}) do
    scope = conn.assigns.current_scope

    case TemplateEntries.withdraw_service_entry(scope, application, template, service) do
      {:ok, entry} -> json(conn, %{service_entry: listed(entry)})
      {:error, reason} -> refused(conn, reason, application, template)
    end
  end

  defp text(value) when is_binary(value), do: value
  defp text(_value), do: ""

  defp listed(listed) do
    %{
      service: listed.service,
      source: listed.source,
      set_by: listed.set_by,
      set_at: listed.entry.updated_at,
      hosts: listed.hosts,
      application_side: listed.application_side,
      application_agreed_by: listed.application_agreed_by,
      application_agreed_at: listed.entry.application_agreed_at,
      application_hosts: listed.entry.application_hosts
    }
  end

  defp refused(conn, :forbidden, application, template),
    do:
      refuse(
        conn,
        :forbidden,
        :forbidden,
        "You cannot see or change this service entry of #{application} on the environment " <>
          "template #{template}. The service's side needs ehos.application.deploy over the " <>
          "utility service, and the application's side needs ehos.release.approve over " <>
          "#{application}. Ask a person who manages role bindings for a role that grants it."
      )

  defp refused(conn, reason, application, template),
    do: refuse(conn, status(reason), reason, message(reason, application, template))

  @doc """
  The sentence a refusal of a service entry is said with, for the application and the environment
  template it was about.
  """
  @spec message(atom(), String.t(), String.t()) :: String.t()
  def message(:not_found, application, template),
    do:
      "EHOS has no application #{application}, no environment template #{template}, no such " <>
        "utility service, or no such service entry. Check the names."

  def message(:not_a_person, _application, _template),
    do:
      "Only a person sets a service entry or agrees to its hosts, not an agent. EHOS checks " <>
        "that person's authority again when a preview takes it."

  def message(:not_a_service, _application, _template),
    do: "That application is not a utility service. A service entry names a utility service."

  def message(:not_a_caller, application, _template),
    do:
      "#{application} is a utility service. A service entry is for an application that calls " <>
        "one."

  def message(:not_production, _application, _template),
    do:
      "The source is not a production environment. A preview copies the service from the " <>
        "version in force in a production environment. Name one."

  def message(:no_hosts, _application, _template),
    do:
      "The service names no host outside the installation in its source, so the service's side " <>
        "alone is enough."

  def message(:hosts_changed, _application, _template),
    do:
      "The hosts sent are not the hosts the service names now in its source. Read the service " <>
        "entry again, and agree to the hosts it shows."

  # docs/refusals.md's kinds, as statuses.
  defp status(:not_found), do: :not_found
  defp status(:not_a_person), do: :forbidden

  defp status(reason) when reason in [:not_a_service, :not_a_caller, :not_production],
    do: :unprocessable_entity

  defp status(_reason), do: :conflict
end
