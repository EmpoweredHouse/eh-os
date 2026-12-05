defmodule Ehos.Cluster.McpTest do
  # D-214, D-215, steps 6 and 7 of assistants-through-mcp.md (#2095, #2143): an AI assistant
  # signed in as `mcp-inspector`, with PKCE, through EHOS's log-in and consent pages, reads what an
  # application made by `ehosctl init` opens, and records an entry in it once the person confirms,
  # through the `mcp` role at `https://mcp.<host>/<environment>`.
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
  alias Ehos.ClusterPages
  alias Ehos.Dev.Cluster
  alias Ehos.Ehosctl

  @moduletag timeout: :timer.minutes(30)

  @query "events-a.entries_from"
  @tools ["describe", "explain", "find", "query"]
  # The client asks the person when a command asks for confirmation (MCP elicitation).
  @asks %{"elicitation" => %{}}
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

    # Signed in to write, so events-a's recording keeps it in the person's view once its only query
    # is hidden: the refusal names the capability, not an application left out for another reason.
    token = signed_in(environment, :write)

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

  @tag evidence: "D-214"
  test "an assistant with consent to write records an entry in events-a once the person confirms it" do
    environment = candidate_environment()
    amount = 950_000 + System.unique_integer([:positive, :monotonic])
    entry = Ecto.UUID.generate()
    token = signed_in(environment, :write)

    assert {200, %{"result" => %{"tools" => tools}}} =
             ClusterMcp.rpc(token, environment, "tools/list", %{})

    assert "command" in Enum.map(tools, & &1["name"])

    # The template's domain asks the person to confirm every command: the first call sends
    # nothing, and answers what the assistant asks them.
    record = %{
      "name" => "command",
      "arguments" => %{
        "application" => publisher(),
        "capability" => "#{publisher()}.record_entry",
        "arguments" => %{"entry_id" => entry, "amount" => amount},
        "idempotency_key" => "mcp-test-#{entry}"
      }
    }

    assert {200, %{"result" => %{"resultType" => "input_required", "requestState" => state}}} =
             ClusterMcp.rpc(token, environment, "tools/call", record, @asks)

    assert {:ok, nothing} = query(token, environment, amount)
    before = nothing |> Jason.decode!() |> rows()

    refute Enum.any?(before, &(&1["entry_id"] == entry)),
           "the entry was recorded before the person confirmed it: #{inspect(before)}"

    confirmed =
      Map.merge(record, %{
        "requestState" => state,
        "inputResponses" => %{
          "elicitation" => %{"action" => "accept", "content" => %{"confirmed" => true}}
        }
      })

    assert {200, %{"result" => %{"content" => [%{"text" => _decided}]} = result}} =
             ClusterMcp.rpc(token, environment, "tools/call", confirmed, @asks)

    refute result["isError"], "the command was refused: #{inspect(result)}"

    shown = fn ->
      case query(token, environment, amount) do
        {:ok, answered} ->
          found = rows(Jason.decode!(answered))
          Process.put(:last_answer, "#{length(found)} rows, none of them #{entry}")
          %{"entry_id" => entry, "amount" => amount} in found

        # A refusal names why before its first colon; what follows can hold the application's body.
        {:error, text} ->
          Process.put(
            :last_answer,
            "a refusal: " <>
              (text |> String.split(["\n", ":"], parts: 2) |> hd() |> String.slice(0, 200))
          )

          false
      end
    end

    try do
      await("the query did not show the entry the assistant recorded", 30, shown)
    rescue
      failed in ExUnit.AssertionError ->
        reraise %{
                  failed
                  | message:
                      "#{failed.message}; the query answered #{Process.get(:last_answer)}\n" <>
                        candidate_state()
                },
                __STACKTRACE__
    end
  end

  # Step 8 of assistants-through-mcp.md (#2158): events-a's record names the client of each call.
  # One clerk records an entry from events-a's own page, signed in through EHOS, and another with
  # `ehosctl call`; a clerk's credential from the function the console's Credentials page calls
  # records a third. Each command's row and the event it appended name the credential's client.
  # The assistant, the fourth client, joins with step 12.
  test "events-a's record names the client of each call: its own pages, ehosctl and the console" do
    environment = candidate_environment()
    host = "#{publisher()}.#{environment}.ehos.localhost"

    email =
      "clients-#{System.unique_integer([:positive])}-#{System.os_time(:millisecond)}@mcp.test"

    password = Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)
    %{"person_id" => _id} = reader!(email, password, environment)

    from_pages = Ecto.UUID.generate()
    jar = ClusterPages.signed_in!(host, email, password)

    try do
      :ok =
        ClusterPages.submit!(
          jar,
          host,
          "/entries/new",
          "record",
          [{"entry[amount]", "11"}, {"entry_id", from_pages}],
          "The entry is recorded."
        )
    rescue
      failed in ExUnit.AssertionError ->
        reraise %{failed | message: "#{failed.message}\n" <> candidate_state()}, __STACKTRACE__
    end

    from_ehosctl = Ecto.UUID.generate()
    terminal = ehosctl_terminal!()

    _signed_in =
      Ehosctl.login!(terminal, "https://#{Cluster.host()}", %{
        "email" => email,
        "password" => password
      })

    assert %{"command_id" => _id} =
             Ehosctl.json!(terminal, [
               "call",
               publisher(),
               "#{publisher()}.record_entry",
               "entry_id=#{from_ehosctl}",
               "amount:=12",
               "--env",
               environment
             ])

    %{^environment => clerk} = credentials([environment])
    from_console = record_entry!(clerk, environment, 13)

    try do
      assert clients(environment, [from_pages, from_ehosctl, from_console]) == %{
               from_pages => {"#{publisher()}/#{environment}", "#{publisher()}/#{environment}"},
               from_ehosctl => {"ehosctl", "ehosctl"},
               from_console => {"console", "console"}
             }
    rescue
      failed in ExUnit.AssertionError ->
        reraise %{failed | message: "#{failed.message}\n" <> candidate_state()}, __STACKTRACE__
    end
  end

  # #2111: Traefik limits each client address at mcp.<host> before the role checks a token. This
  # test floods from its own address, the one every request from the runner comes from, and while
  # that address is refused, calls from a pod of the role, which each Traefik pod sees as another
  # address. A limit shared by every address would refuse those calls, but for the few that come
  # as it refills.
  test "mcp.<host> refuses a client address that sends more than its limit, and still answers another" do
    environment = candidate_environment()
    flood = Task.async(fn -> flooded(environment, :timer.seconds(12)) end)
    Process.sleep(:timer.seconds(2))

    others = for traefik <- traefik_addresses(), do: from_role_pod(traefik, environment)
    answered = System.monotonic_time(:millisecond)
    {statuses, ended} = Task.await(flood, :timer.minutes(1))

    assert 429 in statuses
    assert answered < ended, "the calls from the role's pod outlasted the flood"
    assert others != [], "no pod of the ingress controller runs"
    assert Enum.all?(others, &(&1 == "200")), "another address was refused: #{inspect(others)}"

    await("#{ClusterMcp.host()} did not answer again after its limit", 30, fn ->
      status(ClusterMcp.metadata(environment)) == 200
    end)
  end

  # The client each entry's command names on its row in events-a's record, and the one the event it
  # appended names in its metadata, by entry. The candidate's schema is on the instance `trial`,
  # which the template `candidates` binds (D-108).
  defp clients(environment, entries) do
    schema = Ehos.Resources.schema_name(publisher(), environment)
    listed = Enum.map_join(entries, ", ", &sql_literal/1)

    query = """
    SELECT e.payload->>'entry_id' AS entry, c.client_id AS command, e.metadata->>'client_id' AS event
    FROM #{schema}.ehos_contract_events e
    JOIN #{schema}.ehos_contract_commands c ON c.id = e.command_id
    WHERE e.payload->>'entry_id' IN (#{listed})
    """

    "trial"
    |> Ehos.FirstDeployment.instance_rows(query)
    |> Map.new(&{&1["entry"], {&1["command"], &1["event"]}})
  end

  # A terminal of `ehosctl`, the release eh-os pins, in a directory of the test's own.
  defp ehosctl_terminal! do
    root = Path.expand("_build/cluster-tests/clients-#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)
    File.chmod!(root, 0o700)
    on_exit(fn -> File.rm_rf!(root) end)
    Ehosctl.terminal!(root, "clerk", Ehosctl.binary!())
  end

  # A person bound `events-a.clerk` in `environment`, signed in for it as `mcp-inspector`, with a
  # password made for this run and `consent` to read or to write: the assistant token.
  defp signed_in(environment, consent \\ :read) do
    email =
      "assistant-#{System.unique_integer([:positive])}-#{System.os_time(:millisecond)}@mcp.test"

    password = Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)
    %{"person_id" => _id} = reader!(email, password, environment)
    %{"access_token" => token} = ClusterMcp.sign_in!(email, password, environment, consent)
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

  # The statuses of the metadata, read by 20 callers at once from the runner's address until
  # `duration` has passed, and when the last call ended.
  defp flooded(environment, duration) do
    until = System.monotonic_time(:millisecond) + duration

    statuses =
      1..20
      |> Task.async_stream(fn _caller -> called_until(environment, until, []) end,
        max_concurrency: 20,
        timeout: duration + :timer.seconds(30)
      )
      |> Enum.flat_map(fn {:ok, statuses} -> statuses end)

    {statuses, System.monotonic_time(:millisecond)}
  end

  defp called_until(environment, until, statuses) do
    if System.monotonic_time(:millisecond) >= until,
      do: statuses,
      else:
        called_until(environment, until, [status(ClusterMcp.metadata(environment)) | statuses])
  end

  # The addresses of the ingress controller's pods: each counts its clients apart.
  defp traefik_addresses do
    kubectl_stdout!(
      ["-n", "ehos-ingress", "get", "pods", "-l", "app.kubernetes.io/name=traefik"] ++
        ["--field-selector=status.phase=Running", "-o", "jsonpath={.items[*].status.podIP}"]
    )
    |> String.split()
  end

  # The status line's code of the metadata, read over HTTPS from a pod of the role, whose network
  # rule admits the ingress controller's pods on their HTTPS port, at the pod `traefik`.
  defp from_role_pod(traefik, environment) do
    host = ClusterMcp.host()

    # printf turns each \\r\\n into a line end.
    request =
      "GET /.well-known/oauth-protected-resource/#{environment} HTTP/1.1\\r\\n" <>
        "Host: #{host}\\r\\nConnection: close\\r\\n\\r\\n"

    kubectl_stdout!(
      ["--namespace", namespace(), "exec", "deploy/ehos-mcp", "--container", "mcp", "--"] ++
        [
          "bash",
          "-c",
          "printf '#{request}' | timeout 5 openssl s_client -quiet -connect #{traefik}:8443 " <>
            "-servername #{host} 2>/dev/null | head -n 1"
        ]
    )
    |> String.split()
    |> Enum.at(1, "no answer")
  end

  defp status({:ok, %Req.Response{status: status}}), do: status
  defp status({:error, exception}), do: Exception.message(exception)
end
