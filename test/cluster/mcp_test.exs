defmodule Ehos.Cluster.McpTest do
  # D-214, D-215, step 6 of assistants-through-mcp.md (#2095): an AI assistant signed in as
  # `mcp-inspector`, with PKCE, through EHOS's log-in and consent pages, reads what an application
  # made by `ehosctl init` opens, through the `mcp` role at `https://mcp.<host>/<environment>`.
  # The application is `events-a` (Ehos.Dev.EventsApps), whose entries contract gains a read model
  # and the listed query `events-a.entries_from`, since the template's contract has no query. It
  # runs as a candidate in its ephemeral environment, where `mcp-inspector` may sign in; production
  # refuses it.
  #
  # Each test signs in a person of its own and records what it reads, so the order ExUnit runs them
  # in does not matter; the test that hides the query deploys the document that opens it again
  # before the next test starts.
  #
  # D-183's full tier: it builds the three Events applications (`mix ehos.events.apps`), which CI
  # makes for this tier and the failover tier. Not async: it deploys the candidate other modules
  # of the tier do not meet, and counts against the installation's six ephemeral environments.
  use Ehos.ClusterCase, async: false, tier: :cluster_full

  import Ehos.ClusterEvents

  alias Ehos.ClusterMcp

  @moduletag timeout: :timer.minutes(30)

  @query "events-a.entries_from"
  @tools ["describe", "explain", "find", "query"]
  # The role uses a credential it exchanged until 5 seconds before its ten minutes end
  # (Ehos.Mcp.Access), and the hidden query must be refused while it still holds one.
  @credential_life :timer.minutes(10) - :timer.seconds(5)

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-mcp-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    on_exit(fn -> remove_environment(candidate_environment()) end)

    %{"events-a" => built} = load!(dir)
    %{"state" => "active"} = candidate!(built, built.assistant)

    # The role and the address answer once the chart's Deployment and Ingress are ready.
    await("#{ClusterMcp.host()} did not answer", 180, fn ->
      match?({:ok, %Req.Response{status: 200}}, ClusterMcp.metadata(candidate_environment()))
    end)

    %{built: built}
  end

  @tag evidence: "D-214"
  test "an assistant signed in as mcp-inspector finds, describes and queries what events-a opens" do
    environment = candidate_environment()
    amount = 900_000 + System.unique_integer([:positive, :monotonic])
    %{^environment => clerk} = credentials([environment])
    entry = record_entry!(clerk, environment, amount)

    token = signed_in(environment)

    assert {200, %{"result" => %{"tools" => tools}}} =
             ClusterMcp.rpc(token, environment, "tools/list", %{})

    assert tools |> Enum.map(& &1["name"]) |> Enum.sort() == @tools
    # D-215: the address names the environment, so no tool asks for one.
    for tool <- tools, do: refute(Map.has_key?(tool["inputSchema"]["properties"], "environment"))

    assert {:ok, found} = ClusterMcp.tool(token, environment, "find", %{"text" => "entries"})
    assert found =~ @query

    assert {:ok, described} =
             ClusterMcp.tool(token, environment, "describe", %{
               "application" => publisher(),
               "capability" => @query
             })

    assert described =~ "at_least"

    assert {:ok, answered} = query(token, environment, amount)
    rows = rows(Jason.decode!(answered))
    assert %{"entry_id" => entry, "amount" => amount} in rows
    assert Enum.all?(rows, &(&1["amount"] >= amount))
  end

  @tag evidence: "D-214"
  test "the role refuses a query the version in force hides, though it may hold a credential that carries it",
       %{built: built} do
    environment = candidate_environment()
    token = signed_in(environment)

    # The pod that answers exchanges the assistant token for a credential to events-a that carries
    # the query, and keeps it for its life. The refusal does not wait for it to end: each query
    # reads the person's view from EHOS again, and the view holds only what the version in force
    # opens. Which pod answers the next call is not fixed, so the test does not rely on it.
    exchanged = System.monotonic_time(:millisecond)
    assert {:ok, _rows} = query(token, environment, 1)

    on_exit(fn -> %{"state" => "active"} = candidate!(built, built.assistant) end)
    %{"state" => "active"} = candidate!(built, hidden(built.assistant, @query))

    assert {:error, refused} = query(token, environment, 1)

    assert refused ==
             "events-a has no capability #{@query} open to you. Use find to see what it opens."

    held = System.monotonic_time(:millisecond) - exchanged

    assert held < @credential_life,
           "the hidden version took #{div(held, 1000)} s to deploy: the credential had ended"

    # find reads the person's view from each pod's cache, which keeps it for a minute.
    await("find still gave the hidden query", 90, fn ->
      case ClusterMcp.tool(token, environment, "find", %{"text" => "entries"}) do
        {:ok, found} -> not String.contains?(found, @query)
        {:error, _text} -> false
      end
    end)
  end

  # #2111: Traefik limits each client address at mcp.<host> before the role checks a token.
  test "mcp.<host> refuses a client address that sends more than its limit, and answers it again" do
    environment = candidate_environment()

    statuses =
      1..80
      |> Task.async_stream(fn _n -> status(ClusterMcp.metadata(environment)) end,
        max_concurrency: 40,
        timeout: 30_000
      )
      |> Enum.map(fn {:ok, status} -> status end)

    assert 200 in statuses
    assert 429 in statuses

    await("#{ClusterMcp.host()} did not answer again after its limit", 30, fn ->
      status(ClusterMcp.metadata(environment)) == 200
    end)
  end

  # A person bound `events-a.clerk` in `environment`, signed in for it as `mcp-inspector`, with a
  # password made for this run: the assistant token.
  defp signed_in(environment) do
    email =
      "assistant-#{System.unique_integer([:positive])}-#{System.os_time(:millisecond)}@mcp.test"

    password = Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)
    %{"person_id" => _id} = reader!(email, password, environment)
    %{"access_token" => token} = ClusterMcp.sign_in!(email, password, environment)
    token
  end

  defp query(token, environment, at_least) do
    ClusterMcp.tool(token, environment, "query", %{
      "application" => publisher(),
      "capability" => @query,
      "arguments" => %{"at_least" => at_least}
    })
  end

  # The rows of the query's answer, however the application wraps them, with the fields this test
  # compares.
  defp rows(%{"entry_id" => _id} = row), do: [Map.take(row, ["entry_id", "amount"])]
  defp rows(answer) when is_map(answer), do: answer |> Map.values() |> Enum.flat_map(&rows/1)
  defp rows(answer) when is_list(answer), do: Enum.flat_map(answer, &rows/1)
  defp rows(_value), do: []

  # The assistant document `assistant` with `capability` hidden: a document holds only what it
  # does not hide (D-214).
  defp hidden(assistant, capability) do
    assistant
    |> Jason.decode!()
    |> Map.update!("capabilities", &Enum.reject(&1, fn c -> c["capability"] == capability end))
    |> Jason.encode!()
  end

  defp status({:ok, %Req.Response{status: status}}), do: status
  defp status({:error, exception}), do: Exception.message(exception)
end
