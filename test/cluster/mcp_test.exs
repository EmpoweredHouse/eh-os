defmodule Ehos.Cluster.McpTest do
  # D-214, D-215, assistants-through-mcp.md (#2095, #2143, #2166): an AI assistant signed in as
  # `mcp-inspector`, with PKCE, through EHOS's log-in and consent pages, reads what an application
  # made by `ehosctl init` opens, and records an entry in it once the person confirms, through the
  # `mcp` role at `https://mcp.<host>/<environment>`. The closing test is the plan's judge; the
  # tests after it are D-214's Confirmation items that need a cluster: the four clients of one
  # command, and FM-16, FM-20 and FM-21 through the role.
  # The application is `events-a` (Ehos.Dev.EventsApps), whose entries contract gains a read model
  # and the listed query `events-a.entries_from`, since the template's contract has no query, and
  # features `events-a.record_entry`, which the template's domain asks the person to confirm. It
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
  @record "events-a.record_entry"
  @flag "events-a.flag_entry"
  @tools ["describe", "explain", "find", "query"]
  # The tool of events-a's featured command: `<application>__<capability>`.
  @featured "events-a__" <> @record
  # What a decision row of events-a's record (`ehos_contract_auth_decisions`) says was decided, as
  # test/cluster/ehosctl_test.exs compares ledger's: not its id, its time or its client.
  @decided ~w(subject kind capability contract contract_version scope_dimension scope_value
              outcome reason)
  # What ehosctl's exit code says of a refusal (Ehosctl.Output).
  @refused 3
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

  # The plan's judge (#2166): what a person does in claude.ai, through EHOS's real log-in and
  # consent pages and the role's Streamable HTTP. Signed in to write, the person sees the five
  # tools and events-a's featured command, records an entry through it once they confirm, and
  # reads it back with the query. events-a's record names the assistant's client and the role.
  @tag evidence: "D-214"
  test "the closing test: an assistant signed in to write lists 5 tools and the featured one, records once the person confirms, and reads it back" do
    environment = candidate_environment()
    amount = 950_000 + System.unique_integer([:positive, :monotonic])
    entry = Ecto.UUID.generate()
    token = signed_in(environment, :write)

    assert {200, %{"result" => %{"tools" => tools}}} =
             ClusterMcp.rpc(token, environment, "tools/list", %{})

    assert tools |> Enum.map(& &1["name"]) |> Enum.sort() ==
             Enum.sort(["command", @featured | @tools])

    # The template's domain asks the person to confirm every command: the first call sends
    # nothing, and answers what the assistant asks them.
    record = %{
      "name" => @featured,
      "arguments" => %{
        "arguments" => %{"entry_id" => entry, "amount" => amount},
        "idempotency_key" => "mcp-test-#{entry}"
      }
    }

    state = asked!(token, environment, record)

    assert {:ok, nothing} = query(token, environment, amount)
    before = nothing |> Jason.decode!() |> rows()

    refute Enum.any?(before, &(&1["entry_id"] == entry)),
           "the entry was recorded before the person confirmed it: #{inspect(before)}"

    :ok = confirmed!(token, environment, record, state)
    shown!(token, environment, entry, amount)

    assert clients(environment, [entry]) == %{
             entry => {{"mcp-inspector", "mcp"}, {"mcp-inspector", "mcp"}}
           }
  end

  # D-214: a credential exchanged under the read scope carries the query alone, and events-a's
  # engine refuses a command sent with it. The role does not send one: under read, it lists no
  # tool `command`. So the credential is exchanged from a pod of the role, as the role exchanges
  # it, and sent to events-a as a crafted request would. The refusal is in events-a's record.
  @tag evidence: "D-214"
  test "a command with a credential exchanged under read-only consent is refused by events-a's engine and recorded" do
    environment = candidate_environment()
    {person, token} = signed_in_person(environment, :read)

    assert {200, %{"result" => %{"tools" => tools}}} =
             ClusterMcp.rpc(token, environment, "tools/list", %{})

    refute "command" in Enum.map(tools, & &1["name"])

    assert {200, %{"access_token" => credential}} =
             ClusterMcp.role_exchange!(token, address(environment))

    entry = Ecto.UUID.generate()

    assert {403, %{"refused" => "missing_capability"}} =
             Ehos.FirstDeployment.command(
               credential,
               @record,
               %{entry_id: entry, amount: 3},
               host(environment)
             )

    assert [refused] = decisions(environment, person, @record)

    assert Map.take(refused, ["outcome", "reason", "client_id", "act"]) == %{
             "outcome" => "refused",
             "reason" => "missing_capability",
             "client_id" => "mcp-inspector",
             "act" => "mcp"
           }
  end

  # Steps 8 and 12 of assistants-through-mcp.md (#2158, #2166): events-a's record names the client
  # of each call. One clerk records an entry from events-a's own page, signed in through EHOS,
  # another with `ehosctl call`, and a third through an assistant signed in as `mcp-inspector`; a
  # clerk's credential from the function the console's Credentials page calls records a fourth.
  # Each command's row and the event it appended name the credential's client, and the assistant's
  # also the `mcp` role, which acts for the person.
  @tag evidence: "D-214"
  test "events-a's record names the client of each call: its own pages, ehosctl, the console and an assistant" do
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

    from_assistant = Ecto.UUID.generate()

    %{"access_token" => token} =
      ClusterMcp.sign_in!(email, password, environment, :write)

    record = %{
      "name" => "command",
      "arguments" => %{
        "application" => publisher(),
        "capability" => @record,
        "arguments" => %{"entry_id" => from_assistant, "amount" => 14},
        "idempotency_key" => "mcp-test-#{from_assistant}"
      }
    }

    :ok = confirmed!(token, environment, record, asked!(token, environment, record))

    %{^environment => clerk} = credentials([environment])
    from_console = record_entry!(clerk, environment, 13)
    pages = "#{publisher()}/#{environment}"

    try do
      assert clients(environment, [from_pages, from_ehosctl, from_console, from_assistant]) == %{
               from_pages => {{pages, nil}, {pages, nil}},
               from_ehosctl => {{"ehosctl", nil}, {"ehosctl", nil}},
               from_console => {{"console", nil}, {"console", nil}},
               from_assistant => {{"mcp-inspector", "mcp"}, {"mcp-inspector", "mcp"}}
             }
    rescue
      failed in ExUnit.AssertionError ->
        reraise %{failed | message: "#{failed.message}\n" <> candidate_state()}, __STACKTRACE__
    end
  end

  # FM-16 and FM-21 through the `mcp` role (D-214, P-4): a clerk of events-a, who does not hold
  # `flag_entry`, an auditor's command, asks an assistant for it. The role refuses it, since the
  # person's view does not carry it. The credential the role holds is then sent with it to events-a,
  # as a crafted request would send it: events-a's engine refuses it, and records the refusal as it
  # records the same call through `ehosctl`, but for the client and the role acting for the person.
  @tag evidence: "FM-21"
  test "a command the clerk does not hold is refused through the assistant by the role and by events-a, recorded as through ehosctl" do
    environment = candidate_environment()
    email = "fm21-#{System.unique_integer([:positive])}-#{System.os_time(:millisecond)}@mcp.test"
    password = Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)
    %{"person_id" => person} = reader!(email, password, environment)
    %{"access_token" => token} = ClusterMcp.sign_in!(email, password, environment, :write)
    entry = Ecto.UUID.generate()

    flag = %{
      "application" => publisher(),
      "capability" => @flag,
      "arguments" => %{"entry_id" => entry}
    }

    assert ClusterMcp.tool(token, environment, "command", flag) ==
             {:error,
              "events-a has no capability #{@flag} open to you. Use find to see what it opens."}

    assert {200, %{"access_token" => credential}} =
             ClusterMcp.role_exchange!(token, address(environment))

    assert {403, %{"refused" => "missing_capability"}} =
             Ehos.FirstDeployment.command(
               credential,
               @flag,
               %{entry_id: entry},
               host(environment)
             )

    terminal = ehosctl_terminal!()

    _signed_in =
      Ehosctl.login!(terminal, "https://#{Cluster.host()}", %{
        "email" => email,
        "password" => password
      })

    args = ["call", publisher(), @flag, "entry_id=#{entry}", "--env", environment, "--json"]
    {status, output} = Ehosctl.run(terminal, args)
    assert status == @refused, "ehosctl call exited #{status}:\n#{Ehosctl.shown(output)}"

    assert [through_assistant, through_ehosctl] = decisions(environment, person, @flag)
    assert Map.take(through_assistant, @decided) == Map.take(through_ehosctl, @decided)

    assert %{"outcome" => "refused", "reason" => "missing_capability", "capability" => @flag} =
             through_assistant

    assert {through_assistant["client_id"], through_assistant["act"]} == {"mcp-inspector", "mcp"}
    assert {through_ehosctl["client_id"], through_ehosctl["act"]} == {"ehosctl", nil}
  end

  # FM-20 through the `mcp` role (D-214): a clerk connected through an assistant loses
  # `events-a.clerk`. Every replica reads the person's view again for each query and command, so
  # the next call is refused within the credential's life whichever replica answers it, and EHOS
  # exchanges the token for nothing new. The ingress chooses the replica, so this test does not
  # show that the one answering holds the credential exchanged before:
  # test/ehos/mcp/endpoint_test.exs shows a query refused while the role holds one that carries it.
  @tag evidence: "FM-20"
  test "a role binding removed while an assistant is connected stops taking effect within the credential's life" do
    environment = candidate_environment()
    {person, token} = signed_in_person(environment, :write)
    assert {:ok, _rows} = query(token, environment, 1)

    removed = System.monotonic_time(:millisecond)
    assert unbind!(person, environment) == 1

    refused!(token, environment)

    held = System.monotonic_time(:millisecond) - removed
    assert held < @credential_life, "the removal took #{div(held, 1000)} s to take effect"

    # Matched apart: a credential the exchange gave would be printed by a failed match.
    {status, answer} = ClusterMcp.role_exchange!(token, address(environment))
    assert status == 400, "the exchange answered #{status} after the removal"
    assert is_map(answer)
    assert Map.keys(answer) == ["error"]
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

  # The client and the party acting for the person (`act`'s `sub`) that each entry's command names
  # on its row in events-a's record, and those the event it appended names in its metadata, by
  # entry. The candidate's schema is on the instance `trial`, which the template `candidates`
  # binds (D-108).
  defp clients(environment, entries) do
    schema = Ehos.Resources.schema_name(publisher(), environment)
    listed = Enum.map_join(entries, ", ", &sql_literal/1)

    query = """
    SELECT e.payload->>'entry_id' AS entry,
      c.client_id AS command_client, c.act->>'sub' AS command_act,
      e.metadata->>'client_id' AS event_client, e.metadata->'act'->>'sub' AS event_act
    FROM #{schema}.ehos_contract_events e
    JOIN #{schema}.ehos_contract_commands c ON c.id = e.command_id
    WHERE e.payload->>'entry_id' IN (#{listed})
    """

    "trial"
    |> Ehos.FirstDeployment.instance_rows(query)
    |> Map.new(fn row ->
      {row["entry"],
       {{row["command_client"], row["command_act"]}, {row["event_client"], row["event_act"]}}}
    end)
  end

  # events-a's decisions about `capability` for `person`, oldest first: what was decided, the
  # client and the party acting for the person (`act`'s `sub`).
  defp decisions(environment, person, capability) do
    schema = Ehos.Resources.schema_name(publisher(), environment)
    columns = Enum.join(@decided, ", ")

    query = """
    SELECT #{columns}, client_id, act->>'sub' AS act
    FROM #{schema}.ehos_contract_auth_decisions
    WHERE subject = #{sql_literal(person)} AND capability = #{sql_literal(capability)}
    ORDER BY id
    """

    Ehos.FirstDeployment.instance_rows("trial", query)
  end

  defp address(environment), do: "https://#{host(environment)}"
  defp host(environment), do: "#{publisher()}.#{environment}.ehos.localhost"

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
    {_person, token} = signed_in_person(environment, consent)
    token
  end

  # The same, with the person's id.
  defp signed_in_person(environment, consent) do
    email =
      "assistant-#{System.unique_integer([:positive])}-#{System.os_time(:millisecond)}@mcp.test"

    password = Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)
    %{"person_id" => person} = reader!(email, password, environment)
    %{"access_token" => token} = ClusterMcp.sign_in!(email, password, environment, consent)
    {person, token}
  end

  # The command `call`, a tool call, sent once: the role sends nothing and asks the person to
  # confirm it. Answers the state the confirmation sends back.
  defp asked!(token, environment, call) do
    assert {200, %{"result" => %{"resultType" => "input_required", "requestState" => state}}} =
             ClusterMcp.rpc(token, environment, "tools/call", call, @asks)

    state
  end

  # The command `call` sent again with the person's acceptance of the question `state` holds.
  defp confirmed!(token, environment, call, state) do
    confirmed =
      Map.merge(call, %{
        "requestState" => state,
        "inputResponses" => %{
          "elicitation" => %{"action" => "accept", "content" => %{"confirmed" => true}}
        }
      })

    assert {200, %{"result" => %{"content" => [%{"text" => _decided}]} = result}} =
             ClusterMcp.rpc(token, environment, "tools/call", confirmed, @asks)

    refute result["isError"], "the command was refused: #{inspect(result)}"
    :ok
  end

  # The query refused within 60 seconds, as the role refuses an application no longer open to the
  # person.
  defp refused!(token, environment) do
    refusal = "No application #{publisher()} is open to you here. Use find to see what is."

    refused = fn ->
      case query(token, environment, 1) do
        {:error, ^refusal} ->
          true

        {:error, text} ->
          Process.put(:last_answer, refusal(text))
          false

        {:ok, _answered} ->
          Process.put(:last_answer, "rows")
          false
      end
    end

    answered_await("the query was still answered after the role binding was removed", 60, refused)
  end

  # A refusal names why before its first colon; what follows can hold the application's body.
  defp refusal(text),
    do:
      "a refusal: " <>
        (text |> String.split(["\n", ":"], parts: 2) |> hd() |> String.slice(0, 200))

  # The query shows `entry` of `amount` within 30 seconds, as events-a's read model takes it.
  defp shown!(token, environment, entry, amount) do
    shown = fn ->
      case query(token, environment, amount) do
        {:ok, answered} ->
          found = rows(Jason.decode!(answered))
          Process.put(:last_answer, "#{length(found)} rows, none of them #{entry}")
          %{"entry_id" => entry, "amount" => amount} in found

        {:error, text} ->
          Process.put(:last_answer, refusal(text))
          false
      end
    end

    answered_await("the query did not show the entry the assistant recorded", 30, shown)
  end

  # `await/3` of a query that keeps its last answer under :last_answer: a failure says it, with the
  # candidate's state.
  defp answered_await(what, seconds, answered?) do
    await(what, seconds, answered?)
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
