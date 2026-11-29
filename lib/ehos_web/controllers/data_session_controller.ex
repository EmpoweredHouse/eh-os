defmodule EhosWeb.DataSessionController do
  @moduledoc """
  Opens, lists and ends a person's data sessions through EHOS's API (D-116, D-171), for a caller
  `EhosWeb.Plugs.APIAuth` has authenticated, by the functions the console will use
  (`Ehos.DataAccess`):

  - `POST /api/v1/applications/:name/environments/:environment/sessions` with `{"level":
    "read" | "write", "verifier": "SCRAM-SHA-256$…", "publicKey": "…", "ttl": <seconds>}` opens
    one, and answers once its database role is applied, 201 with the session;
  - `GET` on the same path lists the open ones there;
  - `GET /api/v1/sessions` lists the caller's own open sessions;
  - `GET /api/v1/sessions/:id` reads one, `opening` until its role is applied (D-177);
  - `DELETE /api/v1/sessions/:id` ends one;
  - `GET /api/v1/data-ca` answers the data CA and the gateway CA a client keeps from its first
    login (D-179, D-181).

  Opening one and reading one also answer how to reach it (D-179): the data gateway's URL for its
  tunnels, the instance's host, port and database with the role as its user and the schema of
  the application's binding, for the client's `search_path`, and the data CA.

  No request or answer carries a password: the body carries the verifier of a password the
  person's client made, and no answer carries even that.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4, refuse: 5]

  alias Ehos.DataAccess
  alias Ehos.DataAccess.Session

  @doc "`POST …/sessions`: opens a data session, answered once its role is applied."
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, %{"name" => application, "environment" => environment}) do
    case DataAccess.open(conn.assigns.current_scope, application, environment, conn.body_params) do
      {:ok, session} ->
        conn
        |> put_status(:created)
        |> put_resp_header("cache-control", "no-store")
        |> json(%{session: connected(session, application, environment)})

      {:error, reason} ->
        refused(conn, written(reason, conn.body_params), application, environment)
    end
  end

  # A write refused names the role that grants writing.
  defp written(:forbidden, %{"level" => "write"}), do: :forbidden_write
  defp written(reason, _body), do: reason

  @doc "`GET …/sessions`: the open data sessions on an application in an environment."
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, %{"name" => application, "environment" => environment}) do
    case DataAccess.list(conn.assigns.current_scope, application, environment) do
      {:ok, sessions} ->
        json(conn, %{sessions: Enum.map(sessions, &shown(&1, application, environment))})

      {:error, reason} ->
        refused(conn, reason, application, environment)
    end
  end

  @doc "`GET /api/v1/sessions`: the caller's own open data sessions."
  @spec mine(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def mine(conn, _params) do
    sessions =
      for session <- DataAccess.mine(conn.assigns.current_scope),
          do: shown(session, session.application.name, session.environment.name)

    json(conn, %{sessions: sessions})
  end

  @doc "`GET /api/v1/sessions/:id`: one data session."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"id" => id}) do
    case DataAccess.get(conn.assigns.current_scope, id) do
      {:ok, session} ->
        json(conn, %{
          session: connected(session, session.application.name, session.environment.name)
        })

      {:error, reason} ->
        refused(conn, reason, nil, nil)
    end
  end

  @doc "`DELETE /api/v1/sessions/:id`: ends a data session now."
  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"id" => id}) do
    case DataAccess.end_session(conn.assigns.current_scope, id) do
      {:ok, session} -> json(conn, %{session: %{id: session.id, state: :ended}})
      {:error, reason} -> refused(conn, reason, nil, nil)
    end
  end

  @doc "`GET /api/v1/data-ca`: the data CA's and the gateway CA's certificates and keys' SHA-256."
  @spec data_ca(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def data_ca(conn, _params) do
    with {:ok, data} <- DataAccess.data_ca(),
         {:ok, gateway} <- DataAccess.gateway_ca() do
      json(conn, %{dataCa: shown_ca(data), gatewayCa: shown_ca(gateway)})
    else
      {:error, :missing} -> refuse(conn, :not_found, :not_found, message(:no_data_ca, nil, nil))
    end
  end

  defp connected(%Session{} = session, application, environment) do
    connection = DataAccess.connection(session)

    session
    |> shown(application, environment)
    |> Map.merge(%{
      tunnel: connection.tunnel,
      database: connection.database,
      dataCa: shown_ca(DataAccess.data_ca()),
      gatewayCa: shown_ca(DataAccess.gateway_ca())
    })
  end

  defp shown_ca({:ok, ca}), do: shown_ca(ca)
  defp shown_ca({:error, :missing}), do: nil
  defp shown_ca(ca), do: %{certificate: ca.certificate, keySha256: ca.key_sha256}

  defp shown(%Session{} = session, application, environment) do
    %{
      id: session.id,
      application: application,
      environment: environment,
      level: session.level,
      role: session.role,
      state: Session.state(session),
      opened_at: session.opened_at,
      expires_at: session.expires_at,
      ends_with_role_binding: session.ends_with_role_binding,
      ended_at: session.ended_at,
      end_reason: session.end_reason
    }
  end

  @doc "The sentence for each reason `Ehos.DataAccess` refuses a call with (`docs/refusals.md`)."
  @spec message(
          DataAccess.refusal() | :forbidden_write | :no_data_ca,
          String.t() | nil,
          String.t() | nil
        ) ::
          String.t()
  def message(:forbidden, nil, nil),
    do:
      "You cannot see or end this data session. Only its person and a person who manages " <>
        "role bindings there can."

  def message(:forbidden, application, environment),
    do:
      "You cannot open a data session on #{application} in #{environment}. Ask a person who " <>
        "manages role bindings for ehos.data_reader there. In production, only ehos.data_reader " <>
        "or ehos.data_writer bound in that environment opens it, until that role binding ends."

  def message(:forbidden_write, application, environment),
    do:
      "You cannot open a data session that writes on #{application} in #{environment}. Ask " <>
        "a person who may bind ehos.data_writer there, such as the installation's administrator."

  def message(:not_found, nil, nil), do: "EHOS has no data session with that id."

  def message(:not_found, application, environment),
    do:
      "EHOS has no application #{application} or no environment #{environment}. Check the names."

  def message(:not_a_person, _application, _environment),
    do: "Only a person can open a data session. An agent cannot."

  def message({:invalid, field, rule}, _application, _environment),
    do: "The field #{field} must be #{rule}."

  def message(:already_open, application, environment),
    do:
      "You already have an open data session on #{application} in #{environment}. Use it, " <>
        "or end it first."

  def message(:already_ended, _application, _environment), do: "The data session already ended."

  def message(:too_many_sessions, _application, _environment),
    do: "You opened #{DataAccess.per_hour()} data sessions in the last hour. Try again later."

  def message(:instance_full, _application, _environment),
    do:
      "The database instance has no room for another data session. Try again when a " <>
        "session there ends."

  def message(:no_database, application, environment),
    do:
      "#{application} has no database in #{environment}. A data session needs a deployment " <>
        "that uses one."

  def message(:outside_installation, application, environment),
    do:
      "The database of #{application} in #{environment} is outside the installation, and " <>
        "EHOS opens no data session there. Ask the administrator of that database to make a " <>
        "role of your own a member of #{group(application, environment, "read")} to read, or " <>
        "of #{group(application, environment, "write")} to write, through its provider."

  def message(:not_listed, application, environment),
    do:
      "The chart no longer lists the database instance of #{application} in " <>
        "#{environment}, so EHOS opens no data session there. Ask the installation " <>
        "administrator to list it again under dataResources in the chart's values and " <>
        "upgrade EHOS."

  def message(:not_applied, _application, _environment),
    do:
      "The database did not make the role of the session in time. EHOS ended the session. " <>
        "Try again."

  def message({:session_refused, said}, _application, _environment),
    do: "The operator ended the session before it opened: #{said}"

  def message({:binding_ends, binding_end}, _application, _environment),
    do:
      "Your role binding there ends at #{DateTime.to_iso8601(binding_end)}, in less than a " <>
        "minute, so EHOS opens no data session. Ask a person who manages role bindings there " <>
        "to extend it."

  def message(:cluster_refused, _application, _environment),
    do: "The cluster did not take the data session. Try again later."

  def message(:no_data_ca, _application, _environment),
    do:
      "This installation gives no data CA or gateway CA, so no data session can be reached through it."

  def message(:ehos_unavailable, _application, _environment),
    do: "EHOS cannot open a data session now. Try again later."

  defp refused(conn, {:invalid, field, rule} = reason, application, environment),
    do:
      refuse(conn, :unprocessable_entity, :invalid, message(reason, application, environment), %{
        fields: %{field => [rule]}
      })

  defp refused(conn, {:session_refused, _said} = reason, application, environment),
    do: refuse(conn, :conflict, :session_refused, message(reason, application, environment))

  defp refused(conn, {:binding_ends, _end} = reason, application, environment),
    do: refuse(conn, :conflict, :binding_ends, message(reason, application, environment))

  defp refused(conn, :forbidden_write, application, environment),
    do: refuse(conn, :forbidden, :forbidden, message(:forbidden_write, application, environment))

  defp refused(conn, reason, application, environment),
    do: refuse(conn, status(reason), reason, message(reason, application, environment))

  # docs/refusals.md's kinds, as statuses.
  defp status(reason) when reason in [:forbidden, :not_a_person], do: :forbidden
  defp status(:not_found), do: :not_found

  defp status(reason) when reason in [:already_open, :already_ended, :no_database],
    do: :conflict

  defp status(reason) when reason in [:outside_installation, :not_listed, :too_many_sessions],
    do: :conflict

  defp status(reason)
       when reason in [:instance_full, :not_applied, :cluster_refused, :ehos_unavailable],
       do: :service_unavailable

  # D-170: the schema's two groups, which the administrator of a database outside grants.
  defp group(application, environment, kind),
    do: Ehos.Resources.schema_name(application, environment) <> "_" <> kind
end
