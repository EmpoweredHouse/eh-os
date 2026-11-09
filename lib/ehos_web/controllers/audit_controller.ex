defmodule EhosWeb.AuditController do
  @moduledoc """
  `GET /api/v1/audit`: answers the audit record through EHOS's API, for a caller
  `EhosWeb.Plugs.APIAuth` has authenticated, through the function the Audit page calls: the
  newest rows inside the scopes where they hold `ehos.audit.read`, a page at a time, the next one
  named in a `Link` header. `docs/audit-api.md` describes it.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Audit
  alias Ehos.Principals
  alias EhosWeb.AuditRows

  @doc "`GET /api/v1/audit`: a page of the audit record rows the caller may read."
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, params) do
    scope = conn.assigns.current_scope

    with {:ok, limit, before} <- AuditRows.page(params),
         :ok <- Audit.may_read(scope),
         {:ok, rows} <- Principals.list_audit_events(scope, limit: limit, before: before) do
      conn
      |> next_link(params, AuditRows.next(rows, limit))
      |> json(%{events: Enum.map(rows, &AuditRows.row/1)})
    else
      {:error, :forbidden} ->
        refuse(conn, :forbidden, :forbidden, "Reading the audit record needs ehos.audit.read.")

      {:error, detail} ->
        refuse(conn, :unprocessable_entity, :invalid, EhosWeb.APIRefusal.sentence(detail))
    end
  end

  defp next_link(conn, _params, nil), do: conn

  defp next_link(conn, params, cursor) do
    query = params |> Map.take(["limit"]) |> Map.put("after", cursor)
    put_resp_header(conn, "link", ~s(<#{url(~p"/api/v1/audit?#{query}")}>; rel="next"))
  end
end
