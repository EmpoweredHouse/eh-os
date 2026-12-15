defmodule EhosWeb.DomainController do
  @moduledoc """
  The domains of the company's own mapped to applications, through EHOS's API (D-155): the
  list, one mapping, a new mapping and a removal, from the functions the console's Domains pages
  call (`Ehos.Domains`). A refusal answers `{"error", "message"}`, with the console's sentence
  (`EhosWeb.DomainsLive.refusal/1`), except for an application or an environment that EHOS does
  not know: `not_found`, with a message that names it and the command that lists the names.

  A mapping is `name`, the domain; `application`, `environment` and `entry`, what it is mapped to;
  `state`; `mapped_by`, `mapped_at`; `record`, the DNS record the company makes, `{"name", "type",
  "value"}`; `check`, the last DNS check, `{"outcome", "reason", "found", "error"}`, `null` before
  the first; `checked_at` and `next_check_at`, ISO 8601; and `named_by`, the applications whose
  deployments there name this one in their `signIn`.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Audit
  alias Ehos.Domains
  alias EhosWeb.DomainsLive

  @doc """
  `GET /api/v1/domains`: the domains mapped to applications; with `?application=<name>`, only the
  domains of that application. An empty `?application=` lists them all.
  """
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, params) do
    case Domains.list(conn.assigns.current_scope, of_application(params)) do
      {:ok, mappings} -> json(conn, %{domains: Enum.map(mappings, &mapping/1)})
      {:error, reason} -> refused(conn, reason)
    end
  end

  defp of_application(%{"application" => name}) when is_binary(name) and name != "",
    do: [application: name]

  defp of_application(_params), do: []

  @doc "`GET /api/v1/domains/:name`: one domain, with what it maps to."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"name" => name}) do
    case Domains.get(conn.assigns.current_scope, name) do
      {:ok, mapping} -> json(conn, mapping(mapping))
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc "`POST /api/v1/domains`: maps a domain to an application; `201` with the mapping."
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    case Domains.map(conn.assigns.current_scope, params) do
      {:ok, mapping} -> conn |> put_status(:created) |> json(mapping(mapping))
      {:error, reason} -> refused(conn, reason, params)
    end
  end

  @doc "`DELETE /api/v1/domains/:name`: removes a domain's mapping."
  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"name" => name}) do
    case Domains.remove(conn.assigns.current_scope, name) do
      {:ok, mapping} -> json(conn, mapping(mapping))
      {:error, reason} -> refused(conn, reason)
    end
  end

  # A name that EHOS does not know is said with its value and the command that lists the names,
  # under the code `not_found` that a client of the API already matches on (ehos-tools#901).
  defp refused(conn, reason, params \\ %{})

  defp refused(conn, :unknown_application, %{"application" => name}),
    do: refuse(conn, :not_found, :not_found, unknown("application", name, "ehosctl apps"))

  defp refused(conn, :unknown_environment, %{"environment" => name}),
    do:
      refuse(
        conn,
        :not_found,
        :not_found,
        unknown("environment", name, "ehosctl env list")
      )

  defp refused(conn, reason, _params),
    do: refuse(conn, status(reason), reason, DomainsLive.refusal(reason))

  defp unknown(kind, name, command),
    do:
      "EHOS has no #{kind} named #{inspect(Audit.given(name))}. Run `#{command}` to see the names."

  defp status(:forbidden), do: :forbidden

  defp status(:not_found), do: :not_found

  defp status(reason) when reason in [:taken, :entry_taken], do: :conflict
  defp status(reason) when reason in [:not_public, :values_unknown], do: :conflict
  defp status(_reason), do: :unprocessable_entity

  defp mapping(mapping) do
    %{
      name: mapping.name,
      application: mapping.application,
      environment: mapping.environment,
      entry: mapping.entry,
      state: mapping.state,
      removing: mapping.removing,
      failure: mapping.failure,
      mapped_by: mapping.mapped_by,
      mapped_at: mapping.mapped_at,
      record: mapping.record,
      check: mapping.check,
      checked_at: mapping.checked_at,
      next_check_at: mapping.next_check_at,
      named_by: mapping.named_by
    }
  end
end
