defmodule EhosWeb.Plugs.RateLimit do
  @moduledoc """
  Bounds how often one principal calls a part of EHOS's API (D-80), after
  `EhosWeb.Plugs.APIAuth` has named them: `limit` calls in each window of `window_ms`, counted
  under `name`. One more is answered 429 with `Retry-After`, in seconds, and reaches nothing.

  The limit comes from the application's environment, `:ehos, :rate_limits`, by `name`, so a test
  can set a small one; without one, `limit` and `window_ms` given here apply.
  """

  @behaviour Plug

  import Plug.Conn

  @impl true
  def init(opts), do: Map.new(opts)

  @impl true
  def call(%{assigns: %{current_scope: scope}} = conn, %{name: name} = opts) do
    id = counted(conn, scope)

    %{limit: limit, window_ms: window_ms} =
      Map.merge(
        opts,
        :ehos
        |> Application.get_env(:rate_limits, %{})
        |> Map.new()
        |> Map.get(name, %{})
        |> Map.new()
      )

    case Ehos.RateLimit.hit("#{name}:#{id}", window_ms, limit) do
      {:allow, _count} ->
        conn

      {:deny, retry_after_ms} ->
        seconds = div(retry_after_ms, 1000) + 1

        # In docs/refusals.md's words (#328).
        conn
        |> put_resp_header("retry-after", Integer.to_string(seconds))
        |> put_status(:too_many_requests)
        |> Phoenix.Controller.json(%{
          error: "too_many_calls",
          message: "Too many calls. Try again in #{seconds} seconds."
        })
        |> halt()
    end
  end

  # A person, or an application's workload (D-81), by its principal; a pipeline (D-110) by its
  # credential, since every job of a repository acts as one identity and twenty pull requests'
  # jobs would otherwise use up each other's allowance.
  defp counted(_conn, %{person: %{id: id}}), do: id
  defp counted(_conn, %{workload: %{id: id}}), do: id
  defp counted(conn, %{deployment_identity: %{}}), do: "credential:#{conn.assigns.credential_jti}"
end
