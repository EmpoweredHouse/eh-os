defmodule Ehos.ClusterTelemetryStores do
  @moduledoc """
  The two log stores in the test cluster, reached through a port forward past their proxy (D-232,
  D-233): what a store keeps of a tenant, lines written to it as the proxy would forward them, and
  its lines flushed to its files.

  test/cluster/telemetry_flood_test.exs and telemetry_eviction_test.exs share it. Nothing here
  prints the stores' key, and nothing prints a store's own log, which could carry it in a request's
  address.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterCase, only: [kubectl: 1, kubectl!: 1, last_line: 1, namespace: 0]
  import ExUnit.Assertions, only: [assert: 1, flunk: 1]

  @doc "The applications' store."
  @spec applications_store() :: String.t()
  def applications_store, do: "ehos-telemetry-store"

  @doc "EHOS's own store."
  @spec platform_store() :: String.t()
  def platform_store, do: "ehos-telemetry-platform-store"

  @doc "How many lines holding `text` as a phrase `store` keeps in `tenant`, over the last 30 days."
  @spec count(String.t(), String.t(), String.t()) :: non_neg_integer()
  def count(store, tenant, text) do
    with_store(store, fn port ->
      %Req.Response{status: 200, body: body} =
        Req.get!("http://127.0.0.1:#{port}/select/logsql/query",
          params: [query: ~s[_time:30d "#{text}" | stats count() hits]],
          headers: [{"accountid", tenant}, {"projectid", "0"}],
          decode_body: false,
          retry: false
        )

      # One row, `{"hits":"0"}` when nothing matches; an empty answer is read as none too.
      case String.split(body, "\n", trim: true) do
        [json] -> json |> Jason.decode!() |> Map.fetch!("hits") |> String.to_integer()
        [] -> 0
      end
    end)
  end

  @doc """
  Waits up to `seconds` until `fun` holds for the count of `text` in `tenant` of `store`. Fails
  with `what`, the last count, the stores' pods, the conditions of their Deployments, pods and
  volumes, and the tail of the collector's log.
  """
  @spec await_count(
          String.t(),
          pos_integer(),
          {String.t(), String.t(), String.t()},
          (non_neg_integer() ->
             boolean())
        ) ::
          non_neg_integer()
  def await_count(what, seconds, {store, tenant, text}, fun) do
    Enum.reduce_while(1..seconds, nil, fn attempt, _last ->
      if attempt > 1, do: Process.sleep(1_000)
      n = count(store, tenant, text)
      if fun.(n), do: {:halt, {:ok, n}}, else: {:cont, n}
    end)
    |> case do
      {:ok, n} -> n
      last -> flunk("#{what} within #{seconds} s: #{store} kept #{last}\n" <> state())
    end
  end

  @doc "`lines`, each a JSON line, written to `tenant` of `store` itself, past its proxy."
  @spec insert!(String.t(), String.t(), [String.t()]) :: :ok
  def insert!(store, tenant, lines) do
    with_store(store, fn port ->
      assert %Req.Response{status: 200} =
               Req.post!("http://127.0.0.1:#{port}/insert/jsonline",
                 body: Enum.map_join(lines, "", &(&1 <> "\n")),
                 headers: [
                   {"content-type", "application/stream+json"},
                   {"accountid", tenant},
                   {"projectid", "0"}
                 ],
                 retry: false
               )
    end)

    :ok
  end

  @doc "`store`'s lines written to its files, which its limit counts, with the key only the stores hold."
  @spec flush!(String.t()) :: :ok
  def flush!(store) do
    with_store(store, fn port ->
      assert %Req.Response{status: 200} =
               Req.post!("http://127.0.0.1:#{port}/internal/force_flush",
                 params: [authKey: admin_key()],
                 retry: false
               )
    end)

    :ok
  end

  defp with_store(store, fun),
    do: Ehos.ClusterCase.with_port_forward(namespace(), "service/#{store}", 9428, fun)

  defp admin_key do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "secret",
      applications_store(),
      "-o",
      "jsonpath={.data.admin-key}"
    ])
    |> last_line()
    |> Base.decode64!()
  end

  @doc """
  What a cluster test prints when a line does not arrive: the stores' and the collectors' pods,
  their objects' conditions, and the last lines of both collectors' logs.
  """
  @spec state() :: String.t()
  def state do
    selector =
      "app.kubernetes.io/component in " <>
        "(telemetry-store,telemetry-platform-store,telemetry-security-store," <>
        "telemetry-collector,telemetry-platform-collector)"

    {pods, _status} = kubectl(["-n", namespace(), "get", "pods", "-l", selector, "-o", "wide"])

    # Each object's conditions, or a volume's phase, and nothing else of it: no Secret, no argument.
    {conditions, _status} =
      kubectl([
        "-n",
        namespace(),
        "get",
        "deployments,pods,persistentvolumeclaims",
        "-l",
        selector,
        "-o",
        ~s(jsonpath={range .items[*]}{.kind}/{.metadata.name} {.status.phase} ) <>
          ~s({range .status.conditions[*]}{.type}={.status} {.reason} {.message}; {end}{"\n"}{end})
      ])

    # D-246: the applications' collector sends the applications' tenant, EHOS's collector EHOS's.
    collectors =
      for collector <- ["ehos-telemetry-collector", "ehos-telemetry-platform-collector"] do
        {log, _status} =
          kubectl(["-n", namespace(), "logs", "daemonset/#{collector}", "--tail=40"])

        "The log of #{collector}:\n#{log}"
      end

    "The stores' pods:\n#{pods}\nTheir objects' conditions:\n#{conditions}\n" <>
      Enum.join(collectors, "\n")
  end
end
