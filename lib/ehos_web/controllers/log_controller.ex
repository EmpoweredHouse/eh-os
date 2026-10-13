defmodule EhosWeb.LogController do
  @moduledoc """
  The logs EHOS keeps, through its API (D-93, #464), for a caller `EhosWeb.Plugs.APIAuth` has
  authenticated, read by the same function as the console's Logs view (`Ehos.Telemetry.read/3`):

  - `GET /api/v1/applications/:name/environments/:environment/logs`, an application's in one
    environment, for whoever holds `ehos.telemetry.read` there;
  - `GET /api/v1/platform/logs`, EHOS's own, for whoever holds it at the whole platform.

  Both take `deployment` (an application's only), `since`, `grep`, `limit` and `after`, and answer
  the newest lines first, a page at a time, the next one named in a `Link` header.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Telemetry

  @doc false
  def index(conn, %{"name" => name, "environment" => environment} = params) do
    conn
    |> read({name, environment}, params)
    |> answer(conn, params, %{application: name, environment: environment})
  end

  @doc false
  def platform(conn, params) do
    conn
    |> read(:platform, params)
    |> answer(conn, params, %{application: "ehos"})
  end

  defp read(conn, target, params),
    do:
      Telemetry.read(
        conn.assigns.current_scope,
        target,
        Map.drop(params, ["name", "environment"])
      )

  defp answer({:ok, page}, conn, params, about) do
    conn
    |> next_link(params, page)
    |> json(Map.put(about, :lines, Enum.map(page.lines, &line/1)))
  end

  defp answer({:error, :forbidden}, conn, _params, about) do
    refuse(
      conn,
      :forbidden,
      :forbidden,
      "Reading #{whose(about)} needs ehos.telemetry.read#{where(about)}."
    )
  end

  defp answer({:error, :not_found}, conn, _params, about) do
    refuse(
      conn,
      :not_found,
      :not_found,
      "No application is named #{about.application}, or no environment #{about.environment}."
    )
  end

  defp answer({:error, {:invalid, reasons}}, conn, _params, _about) do
    refuse(conn, :unprocessable_entity, :invalid, Enum.map_join(reasons, " ", &(&1 <> ".")))
  end

  defp answer({:error, :too_large}, conn, _params, _about) do
    refuse(
      conn,
      :unprocessable_entity,
      :too_large,
      "The newest line asked for is larger than a reading takes, so none can be shown. " <>
        "Narrow the reading with grep or deployment."
    )
  end

  defp answer({:error, :unavailable}, conn, _params, _about) do
    refuse(
      conn,
      :service_unavailable,
      :logs_unavailable,
      "The logs cannot be read now: this installation keeps none, or its store did not answer. Try again."
    )
  end

  defp whose(%{environment: environment} = about),
    do: "#{about.application}'s logs in #{environment}"

  defp whose(_platform), do: "EHOS's own logs"

  defp where(%{environment: _environment}), do: " for it there"
  defp where(_platform), do: " at the whole platform"

  # A line as the store keeps it: its time, its message, and the attributes the collector set.
  defp line(fields) do
    {time, fields} = Map.pop(fields, "_time")
    {message, fields} = Map.pop(fields, "_msg", "")
    %{time: time, message: message, fields: fields}
  end

  defp next_link(conn, _params, %{next: nil}), do: conn

  # The next page reads the same range: from the time the first one read from, not again from a
  # duration, which would move with the clock.
  defp next_link(conn, params, page) do
    query =
      params
      |> Map.take(["deployment", "grep", "limit"])
      |> Map.merge(%{"since" => DateTime.to_iso8601(page.since), "after" => page.next})

    put_resp_header(
      conn,
      "link",
      ~s(<#{unverified_url(conn, conn.request_path, query)}>; rel="next")
    )
  end
end
