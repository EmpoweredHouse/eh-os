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
    %{limit: limit, window_ms: window_ms} =
      Map.merge(
        opts,
        :ehos
        |> Application.get_env(:rate_limits, %{})
        |> Map.new()
        |> Map.get(name, %{})
        |> Map.new()
      )

    case hits(name, counted(conn, scope), window_ms, limit) do
      :allow ->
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

  # Each count the call is under, and its limit: the first refused decides.
  defp hits(name, counts, window_ms, limit) do
    Enum.reduce_while(counts, :allow, fn {key, times}, :allow ->
      case Ehos.RateLimit.hit("#{name}:#{key}", window_ms, limit * times) do
        {:allow, _count} -> {:cont, :allow}
        {:deny, retry_after_ms} -> {:halt, {:deny, retry_after_ms}}
      end
    end)
  end

  # A person, or an application's workload (D-81), by its principal. A pipeline (D-110) by its
  # credential, since every job of a repository acts as one identity and twenty pull requests'
  # jobs would otherwise use up each other's allowance, and, at four times that, by its identity,
  # so fresh credentials from one repository do not multiply it without end.
  # D-112: a person's credential a workload presented counts apart from the person's own calls, by
  # the workload and the person, and, at four times that, by the workload, so a workload granting
  # for many people does not multiply its allowance without end.
  defp counted(_conn, %{person: %{id: person}, workload: %{id: workload}}),
    do: [{"presented:#{workload}:#{person}", 1}, {"presented:#{workload}", 4}]

  defp counted(_conn, %{person: %{id: id}}), do: [{id, 1}]
  defp counted(_conn, %{workload: %{id: id}}), do: [{id, 1}]

  defp counted(conn, %{deployment_identity: %{id: id}}),
    do: [{"credential:#{conn.assigns.credential_jti}", 1}, {"identity:#{id}", 4}]
end
