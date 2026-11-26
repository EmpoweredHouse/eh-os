defmodule Ehos.Cluster.EhosctlTest do
  # Stage 7's closing test (TESTING.md, "What closes each stage"; docs/plans/stage-7-ehosctl.md,
  # step 14; #371): the `ehosctl` a developer installs, the released binary, walks the whole way
  # against EHOS on the local cluster, as two people in terminals of their own:
  #
  # 1. each signs in with `ehosctl login`, through EHOS's log-in page and their password (D-89);
  #    the browser's part is played over HTTP with a cookie jar (Ehos.ClusterBrowser), from the
  #    address an `xdg-open` of the test's, first on the terminal's PATH, is handed;
  # 2. `roles` lists the developer's roles;
  # 3. `deploy` deploys ehos-ledger's image by digest, with its manifest, as a candidate in its
  #    ephemeral environment, which is then promoted to `production` (D-105);
  # 4. `call` sends ledger a command as the developer, which is accepted;
  # 5. the colleague, an auditor of ledger, whose roles do not grant that command, is refused the
  #    same call by ledger, and ledger's record of the refusal is the one the same call through
  #    the API leaves (FM-21, P-4);
  # 6. `status` answers the developer, who holds platform capabilities (D-90), and refuses
  #    the colleague, recorded as the console records it (D-82);
  # 7. `verify` passes on ehos-ledger's checkout, EHOS's check of its ehos.yaml and manifest
  #    included.
  #
  # Steps 1 and 3 run before the tests, since the others need them; each test then asserts what it
  # names. The people, the environment and the bindings in ledger are made through the functions
  # the console calls (test/support/cluster/ehosctl.exs); the roles of ledger are bound once it is
  # deployed, since a fresh cluster has no ledger before. New people every run.
  #
  # What it needs (Ehos.Ehosctl):
  #
  # - ehosctl's release, downloaded from ehos-tools, which is public: the binary is that release's
  #   for this machine, checked against its SHA256SUMS, and kept in _build/ehosctl for the next
  #   module and run. EHOSCTL_RELEASE_TOKEN, a GitHub token, is optional: it lifts GitHub's limit on
  #   requests without one. On a machine where it is not
  #   released yet, or with a binary built by hand, EHOSCTL_TEST_BINARY names the binary instead:
  #   `MIX_ENV=prod BURRITO_TARGET=macos_arm64 mix release` in ehos-tools' packages/ehosctl, then
  #   `EHOSCTL_TEST_BINARY=.../burrito_out/ehosctl_macos_arm64`.
  # - EHOS_LEDGER_CHECKOUT, ehos-ledger's checkout, for `verify`: its dependencies fetched, mise on
  #   the PATH with the Erlang and Elixir its .tool-versions names, and PostgreSQL for its tests as
  #   its config/test.exs names it (postgres:postgres on localhost:5432). `verify` runs the
  #   checkout's own code and writes its _build: give it a checkout of its own.
  # - this machine resolving ehos.localhost and ledger.production.ehos.localhost to 127.0.0.1,
  #   which the binary connects to by name, and the pull credential ehos-ledger's image needs.
  #
  # Not async: deploying takes a while, and the governance plane must answer throughout. Nothing
  # it prints holds a credential, a code, a password or a sign-in link: a failure message reaches
  # CI's log.
  use Ehos.ClusterCase, async: false, tier: :cluster_full

  import Ehos.Ehosctl

  alias Ehos.Applications.Manifest
  alias Ehos.Dev.Cluster

  @moduletag timeout: :timer.minutes(30)

  @script "test/support/cluster/ehosctl.exs"
  @reads "test/support/cluster/telemetry_reads.exs"
  @marker "EHOSCTL"
  @image Ehos.FirstDeployment.image()
  @manifest Ehos.FirstDeployment.manifest()
  @environment Ehos.FirstDeployment.environment()
  @ledger "ledger.#{Ehos.FirstDeployment.environment()}"

  # What ehosctl's exit code says of a refusal (Ehosctl.Output).
  @refused 3

  # A refusal's record in EHOS, as the console and EHOS's API must both leave it (P-4): `via` is
  # the surface itself, and differs by design, as the details the terminal adds (its client_id).
  @kept ~w(actor_id action capability outcome reason application_id environment_id subject_id)

  # A decision's row in ledger's schema (eh_os_contract_auth_decisions), the columns that say what
  # was decided: who, what, under which contract, in which scope, and how. Not its id or time.
  @decided ~w(subject kind capability contract contract_version scope_dimension scope_value
              outcome reason)

  setup_all do
    require_pull_credential!(@image)

    for host <- [Cluster.host(), "#{@ledger}.#{Cluster.host()}"] do
      case :inet.getaddr(String.to_charlist(host), :inet) do
        {:ok, {127, 0, 0, 1}} ->
          :ok

        other ->
          flunk("#{host} resolves to #{inspect(other)}, not 127.0.0.1, which ehosctl needs")
      end
    end

    # In the repository rather than a shared temporary directory, the user's alone, as ehosctl
    # asks of where it keeps a sign-in; removed with the sign-ins in it.
    root = Path.expand("_build/cluster-tests/ehosctl-#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)
    File.chmod!(root, 0o700)
    on_exit(fn -> File.rm_rf!(root) end)

    binary = binary!()

    # Matched without printing it: what does not match would show the passwords in CI's log.
    {developer, colleague} =
      case governance_eval!(@script, @marker,
             action: "people",
             run: System.system_time(:millisecond)
           ) do
        %{"developer" => developer, "colleague" => colleague} -> {developer, colleague}
        other -> flunk("#{@script} printed #{inspect(Map.keys(other))}, not developer, colleague")
      end

    url = "https://#{Cluster.host()}"
    developer_terminal = terminal!(root, "developer", binary)
    colleague_terminal = terminal!(root, "colleague", binary)

    # 1. login
    signed_in = %{
      developer: login!(developer_terminal, url, developer),
      colleague: login!(colleague_terminal, url, colleague)
    }

    # 3. deploy: a candidate, by the developer's ehosctl, in ledger's ephemeral environment, since
    # production is reached only by promotion (D-105); then promoted and approved through the
    # console's functions, until ehosctl promotes (EmpoweredHouse/ehos-tools#246).
    %{"environment" => candidates} =
      governance_eval!(@script, @marker,
        action: "candidate_environment",
        manifest: File.read!(@manifest)
      )

    candidate =
      json!(developer_terminal, [
        "deploy",
        "ledger",
        "--env",
        candidates,
        "--image",
        @image,
        "--manifest",
        Path.expand(@manifest)
      ])

    if not is_binary(candidate["deployment"]),
      do: flunk("ehosctl deploy printed no deployment: #{inspect(Map.keys(candidate))}")

    await_deployment(%{"id" => candidate["deployment"]}, "active", 600)

    %{"deployment" => production} =
      governance_eval!(@script, @marker, action: "promote", candidate_id: candidate["deployment"])

    # What the developer's `ehosctl deploy` printed, of the candidate.
    deployed = candidate
    await_deployment(%{"id" => production}, "active", 600)

    # Active is its pods ready; its route and certificate may take a moment more. A call with no
    # credential is refused before anything is decided, so nothing is recorded.
    assert {401, %{"error" => "no_credential"}} = Ehos.FirstDeployment.record_entry(nil)

    # The developer records entries; the colleague may flag one, not record it (P-6).
    for {person, role} <- [{developer, "ledger.clerk"}, {colleague, "ledger.auditor"}] do
      %{"bound" => _binding} =
        governance_eval!(@script, @marker, action: "bind", person_id: person["id"], role: role)
    end

    %{
      developer: Map.delete(developer, "password"),
      colleague: Map.delete(colleague, "password"),
      terminals: %{developer: developer_terminal, colleague: colleague_terminal},
      signed_in: signed_in,
      deployed: deployed,
      url: url
    }
  end

  @tag evidence: "D-89"
  test "login signs each person in through EHOS's log-in page with their password, and whoami says who",
       %{signed_in: signed_in, terminals: terminals, url: url} = context do
    # ehosctl keeps a new installation under the name it gives itself, the cluster's (since
    # ehosctl 0.34.0), when the terminal has none by that name.
    installation = cluster().name

    for who <- [:developer, :colleague] do
      email = context[who]["email"]

      assert %{
               "installation" => ^installation,
               "url" => ^url,
               "email" => ^email,
               "subject" => subject
             } = signed_in[who]

      assert subject == context[who]["id"]
      assert %{"email" => ^email} = json!(terminals[who], ["whoami"])
    end
  end

  test "roles lists the roles bound to each person, and only theirs",
       %{terminals: terminals} do
    roles =
      for role <- json!(terminals.developer, ["roles"])["roles"],
          do: {role["role"], role["application"], role["environment"]}

    assert {"ehos.platform_operator", nil, nil} in roles
    assert {"ehos.application_administrator", nil, nil} in roles
    assert {"ledger.clerk", "ledger", @environment} in roles

    # D-131: and ehos.member, which their invitation bound, letting them use the terminal.
    assert for(
             role <- json!(terminals.colleague, ["roles"])["roles"],
             do: {role["role"], role["application"], role["environment"]}
           ) == [{"ehos.member", nil, nil}, {"ledger.auditor", "ledger", @environment}]
  end

  @tag evidence: "D-52"
  test "deploy deployed ehos-ledger's image by digest with its manifest, as the developer", %{
    deployed: deployed
  } do
    {:ok, parsed} = Manifest.parse(File.read!(@manifest))

    assert deployed["image"] == @image
    assert deployed["digest"] == parsed.digest
    assert deployed["authority_digest"] == parsed.authority_digest
  end

  test "call sends ledger a command as the developer, which is accepted and decided as theirs", %{
    terminals: terminals,
    developer: developer
  } do
    entry = "entry-#{System.unique_integer([:positive])}"
    args = ["call", "ledger", "ledger.record_entry", "entry_id=#{entry}", "amount:=100"]

    assert %{"command_id" => _id, "events" => [%{"type" => "entries.recorded"}]} =
             json!(terminals.developer, args ++ ["--env", @environment])

    assert [%{"outcome" => "allowed"}] =
             Ehos.FirstDeployment.shared_rows(
               "SELECT outcome FROM ehos_ledger_production.eh_os_contract_auth_decisions " <>
                 "WHERE subject = #{sql_literal(developer["id"])} " <>
                 "AND capability = 'ledger.record_entry'"
             )
  end

  # EHOS issues the colleague a credential for ledger, since their role grants something there
  # (`ledger.flag_entry`): nothing is refused at EHOS, and its record says the credential was
  # issued, through the terminal as through the console. Ledger refuses the command the credential
  # does not carry, and records it in its schema: that row is the refusal's record.
  #
  # TESTING.md's Stage 7 row: "a refusal through the CLI leaves the same record as through the API
  # (FM-21)", which is P-4's same refusal through each surface too. ExUnit compares a tag's value
  # as text, so a test carries one evidence tag.
  @tag evidence: "FM-21"
  test "the colleague, whose roles do not grant the command, is refused it by ledger, recorded as the same call through the API",
       %{terminals: terminals, colleague: colleague} do
    entry = "entry-#{System.unique_integer([:positive])}"
    args = ["call", "ledger", "ledger.record_entry", "entry_id=#{entry}", "amount:=100"]

    {status, output} = run(terminals.colleague, args ++ ["--env", @environment, "--json"])
    assert status == @refused, "ehosctl call exited #{status}:\n#{shown(output)}"
    assert %{"error" => %{"kind" => "refused"}} = json(output)
    [through_ehosctl] = refusals(colleague)

    # The same call through the API: a credential issued by the function the Credentials page
    # calls, and the same command sent to ledger's address. Matched without printing it.
    {token, issued} =
      case governance_eval!(@script, @marker, action: "credential", person_id: colleague["id"]) do
        %{"token" => token, "capabilities" => capabilities, "decisions" => decisions} ->
          {token, %{capabilities: capabilities, decisions: decisions}}

        other ->
          flunk(
            "#{@script} printed #{inspect(Map.keys(other))}, not token, capabilities, decisions"
          )
      end

    assert issued.capabilities == ["ledger.flag_entry"]

    assert {403, %{"refused" => "missing_capability"}} =
             Ehos.FirstDeployment.record_entry(token)

    assert [^through_ehosctl, through_api] = refusals(colleague)
    assert Map.take(through_ehosctl, @decided) == Map.take(through_api, @decided)

    assert %{"outcome" => "refused", "reason" => "missing_capability"} = through_ehosctl
    assert through_ehosctl["capability"] == "ledger.record_entry"

    # EHOS refused nothing: the terminal's renewal for ledger and the console's issue are both
    # allowed, and recorded alike. Its credentials for EHOS's own API name no application.
    assert [renewed, console] = Enum.filter(issued.decisions, & &1["application_id"])
    assert {renewed["via"], console["via"]} == {"api", "console"}
    assert %{"outcome" => "allowed", "reason" => nil} = renewed
    assert Map.take(renewed, @kept) == Map.take(console, @kept)
  end

  # Stage 15's closing test (#495, TESTING.md's Stage 15 row): `ehosctl logs` reads what the
  # console and the API read (P-4). The developer, application administrator and platform operator
  # at the whole platform, reads ledger's lines and EHOS's own; the colleague, bound nothing in
  # EHOS, is refused both. Every reading is recorded as `telemetry.read`, without its lines
  # (FM-16, FM-21, D-102).
  @tag evidence: "FM-21"
  test "logs prints ledger's lines and EHOS's own to the developer, and refuses the colleague both, every reading recorded",
       %{terminals: terminals, developer: developer, colleague: colleague} do
    read = fn terminal, args -> run(terminal, ["logs" | args] ++ ["--since", "1h", "--json"]) end

    # Until ledger's lines are in the store; a refusal or any other failure ends it at once.
    lines_of = fn args ->
      await("ehosctl logs #{Enum.join(args, " ")} printed no line", 120, fn ->
        case read.(terminals.developer, args) do
          {0, output} -> some_lines(output)
          {status, output} -> flunk("ehosctl logs exited #{status}:\n#{shown(output)}")
        end
      end)
    end

    lines = lines_of.(["ledger", "--env", @environment])
    assert Enum.all?(lines, &(&1["fields"]["ehos.application"] == "ledger"))
    assert Enum.all?(lines, &(&1["fields"]["ehos.environment"] == @environment))

    assert Enum.all?(lines_of.(["--platform"]), &(&1["fields"]["ehos.application"] == "ehos"))

    for args <- [["ledger", "--env", @environment], ["--platform"]] do
      {status, output} = read.(terminals.colleague, args)
      assert status == @refused, "ehosctl logs #{Enum.join(args, " ")} exited #{status}"
      assert %{"error" => %{"kind" => "refused"}} = json(output)
    end

    developers = governance_eval!(@reads, "TELEMETRY_READS", email: developer["email"])

    assert Enum.any?(
             developers,
             &(&1["outcome"] == "allowed" and &1["application"] == "ledger" and
                 &1["capability"] == "ehos.telemetry.read" and &1["details"]["lines"] > 0)
           )

    assert Enum.any?(
             developers,
             &(&1["outcome"] == "allowed" and &1["capability"] == "ehos.platform_telemetry.read")
           )

    colleagues = governance_eval!(@reads, "TELEMETRY_READS", email: colleague["email"])

    assert Enum.sort(Enum.map(colleagues, &{&1["outcome"], &1["capability"], &1["via"]})) == [
             {"refused", "ehos.platform_telemetry.read", "api"},
             {"refused", "ehos.telemetry.read", "api"}
           ]
  end

  # The colleague's decisions on `ledger.record_entry` in ledger's schema, oldest first.
  defp refusals(person) do
    columns = Enum.join(@decided, ", ")

    Ehos.FirstDeployment.shared_rows(
      "SELECT #{columns} FROM ehos_ledger_production.eh_os_contract_auth_decisions " <>
        "WHERE subject = #{sql_literal(person["id"])} AND capability = 'ledger.record_entry' " <>
        "ORDER BY id"
    )
  end

  # TESTING.md's Stage 7 row: "`installation` refused and recorded without a platform capability
  # (D-82)"; D-90 is the reading it answers with.
  @tag evidence: "D-82"
  test "status answers a holder of a platform capability, and refuses the colleague, recorded as the console records it",
       %{terminals: terminals, colleague: colleague, url: url} do
    reading = json!(terminals.developer, ["status"])

    assert %{"installation" => %{"console" => console_url}, "environments" => environments} =
             reading

    assert console_url == url
    assert @environment in Enum.map(environments, & &1["name"])

    {status, output} = run(terminals.colleague, ["status", "--json"])
    assert status == @refused, "ehosctl status exited #{status}:\n#{shown(output)}"

    recorded = governance_eval!(@script, @marker, action: "console", person_id: colleague["id"])

    assert recorded["console"] == ":forbidden"
    assert {[terminal], [console]} = by_surface(recorded["refusals"])
    assert %{"action" => "installation.read", "reason" => "missing_capability"} = terminal
    assert Map.take(terminal, @kept) == Map.take(console, @kept)
    assert terminal["details"] == console["details"]
  end

  test "verify passes on ehos-ledger's checkout, and EHOS checks its ehos.yaml and manifest", %{
    terminals: terminals,
    url: url
  } do
    checkout =
      case System.get_env("EHOS_LEDGER_CHECKOUT", "") do
        "" -> flunk("EHOS_LEDGER_CHECKOUT is not set: it is ehos-ledger's checkout, for verify")
        path -> Path.expand(path)
      end

    {status, output} = run(terminals.developer, ["verify"], cd: checkout)

    # A failing gate's output is the end of what it printed.
    tail = output |> String.split("\n") |> Enum.take(-80) |> Enum.join("\n")
    assert status == 0, "ehosctl verify exited #{status}:\n#{shown(tail)}"

    assert output =~ "Every gate passed, and EHOS accepts ehos.yaml and the manifest.",
           "ehosctl verify passed no gates, or EHOS did not check ehos-ledger:\n#{shown(tail)}"

    # Its labelled line, `  EHOS   <address>`, indented as ehosctl prints labelled values.
    assert output =~ ~r/^ +EHOS +#{Regex.escape(url)} *$/m,
           "ehosctl verify did not ask EHOS at #{url}:\n#{shown(tail)}"
  end

  # The refusals the terminal's request left, through EHOS's API, and the console's.
  defp by_surface(refusals) do
    {Enum.filter(refusals, &(&1["via"] == "api")),
     Enum.filter(refusals, &(&1["via"] == "console"))}
  end

  # The lines `ehosctl logs --json` printed, or nil while there are none yet.
  defp some_lines(output) do
    case json(output)["lines"] do
      [_ | _] = lines -> lines
      [] -> nil
    end
  end
end
