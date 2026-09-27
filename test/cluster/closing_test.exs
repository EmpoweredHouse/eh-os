defmodule Ehos.Cluster.ClosingTest do
  # Stage 4's closing test (ROADMAP.md, TESTING.md "What closes each stage"): an application built
  # on ehos-contract accepts a credential EHOS issued when a grant exists and refuses it when not,
  # while EHOS is stopped, and records both.
  #
  # The application is `ledger` (test/apps/ledger), in its own namespace, as `ledger/staging`. It
  # trusts EHOS's address with the cluster's CA and fetched EHOS's keys over TLS when it started
  # (D-45). Before the tests, EHOS issues two credentials through the functions the console calls
  # (test/support/cluster/ledger_credentials.exs), then its governance plane is scaled to zero and
  # stays there until every test here has run.
  #
  # Not async: the other cluster tests need EHOS answering, and ExUnit runs this module after them.
  use Ehos.ClusterCase, async: false

  alias Ehos.Credentials.Keys
  alias Ehos.Dev.Cluster
  alias Ehos.Dev.Ledger

  # Building ledger's image takes minutes on a cold cache.
  @moduletag timeout: 900_000

  @governance ["-n", "ehos-system", "deployment/ehos-governance"]
  @manifest "test/support/fixtures/manifests/ledger.json"
  @script "test/support/cluster/ledger_credentials.exs"

  setup_all do
    {:ok, _deployed} = Ledger.deploy()
    # A rollout is done once the new pod is ready, while the old one may still be terminating.
    _pod = await_one_ledger_pod()
    credentials = issue_credentials()

    replicas = kubectl!(["get", "-o", "jsonpath={.spec.replicas}" | @governance]) |> last_line()
    kubectl!(["scale", "--replicas=0" | @governance])

    on_exit(fn ->
      kubectl!(["scale", "--replicas=#{replicas}" | @governance])
      kubectl!(["rollout", "status", "--timeout=5m" | @governance])
    end)

    kubectl!([
      "-n",
      "ehos-system",
      "wait",
      "--for=delete",
      "pod",
      "-l",
      "app.kubernetes.io/component=governance",
      "--timeout=2m"
    ])

    %{credentials: credentials}
  end

  test "EHOS is stopped: its address answers with no key set" do
    assert {:ok, %Req.Response{status: 503}} = request("/.well-known/jwks.json")
  end

  test "a call without a credential is refused before anything is decided" do
    before = rows("SELECT count(*) AS decisions FROM eh_os_contract_auth_decisions")

    assert {401, %{"error" => "no_credential"}} = record_entry(nil, entry_id())
    assert rows("SELECT count(*) AS decisions FROM eh_os_contract_auth_decisions") == before
  end

  @tag evidence: "FM-16"
  test "EHOS refused a credential for ledger/staging to someone bound to nothing there, and recorded it",
       %{credentials: credentials} do
    assert credentials["stranger"] == %{"refused" => "no_capability", "recorded" => true}
  end

  @tag evidence: "FM-21"
  test "a credential with the capability is accepted, with the decision's row and the command's",
       %{credentials: %{"clerk" => clerk}} do
    assert clerk["capabilities"] == ["ledger.record_entry"]
    entry = entry_id()

    assert {200, %{"events" => [%{"type" => "entries.entry_recorded"}]}} =
             record_entry(clerk["token"], entry)

    assert decisions(clerk["subject"], "ledger.record_entry") |> List.last() ==
             %{"outcome" => "allowed", "reason" => nil}

    assert commands(clerk["subject"], entry) == [%{"outcome" => "accepted"}]
  end

  @tag evidence: "FM-21"
  test "a credential without the capability is refused, with a row naming who, what and why, and no command",
       %{credentials: %{"auditor" => auditor}} do
    entry = entry_id()

    assert {403, %{"refused" => "missing_capability"}} = record_entry(auditor["token"], entry)

    assert [refused | _] = decisions(auditor["subject"], "ledger.record_entry") |> Enum.reverse()
    assert refused == %{"outcome" => "refused", "reason" => "missing_capability"}

    assert [%{"contract" => "Ledger.Contracts.Entries", "contract_version" => version}] =
             rows(
               "SELECT contract, contract_version FROM eh_os_contract_auth_decisions " <>
                 "WHERE subject = #{literal(auditor["subject"])} AND outcome = 'refused' LIMIT 1"
             )

    assert version != ""
    assert commands(auditor["subject"], entry) == []
  end

  @tag evidence: "P-6"
  test "a grant holds what was bound and nothing more: the auditor may flag an entry, not record one",
       %{credentials: %{"auditor" => auditor}} do
    assert auditor["capabilities"] == ["ledger.flag_entry"]
    entry = entry_id()

    assert {200, _accepted} = command(auditor["token"], "ledger.flag_entry", %{entry_id: entry})
    assert {403, %{"refused" => "missing_capability"}} = record_entry(auditor["token"], entry)
  end

  @tag evidence: "D-34"
  test "after a restart while EHOS is stopped, ledger decides the same, from the keys in its table",
       %{credentials: %{"clerk" => clerk, "auditor" => auditor}} do
    old_pod = await_one_ledger_pod()
    kubectl!(["-n", Ledger.namespace(), "rollout", "restart", "deployment/ledger"])
    kubectl!(["-n", Ledger.namespace(), "rollout", "status", "deployment/ledger", "--timeout=3m"])

    # Until the old pod is gone, with EHOS's keys in its memory, a port forward may still pick it.
    assert await_one_ledger_pod() != old_pod

    assert {200, _accepted} = record_entry(clerk["token"], entry_id())

    assert {403, %{"refused" => "missing_capability"}} =
             record_entry(auditor["token"], entry_id())

    assert [%{"outcome" => "refused"}, %{"outcome" => "allowed"} | _] =
             rows(
               "SELECT outcome FROM eh_os_contract_auth_decisions " <>
                 "WHERE subject IN (#{literal(clerk["subject"])}, #{literal(auditor["subject"])}) " <>
                 "ORDER BY id DESC LIMIT 2"
             )
  end

  @tag evidence: "FM-19"
  test "expired, foreign-signed and other-audience credentials are refused locally, with no row",
       %{credentials: %{"clerk" => clerk}} do
    %{current: ehos_key} = Keys.from_pems([signing_key_pem()])
    {:ok, claims} = Joken.peek_claims(clerk["token"])
    now = System.os_time(:second)
    before = decisions(clerk["subject"], "ledger.record_entry")

    # EHOS's own key, and a lifetime that ended five minutes ago.
    expired = sign(%{claims | "iat" => now - 900, "exp" => now - 300}, ehos_key.signer)
    assert {401, %{"error" => "expired"}} = record_entry(expired, entry_id())

    # A key EHOS never published, under its own id.
    %{current: foreign} = Keys.generate()

    assert {401, %{"error" => "unknown_key"}} =
             record_entry(sign(claims, foreign.signer), entry_id())

    # A key EHOS never published, under the id of EHOS's key.
    {_fields, private} = JOSE.JWK.to_map(foreign.jwk)
    impostor = Joken.Signer.create("Ed25519", private, %{"kid" => ehos_key.kid})

    assert {401, %{"error" => "bad_signature"}} =
             record_entry(sign(claims, impostor), entry_id())

    # What EHOS issued the clerk for its own API.
    assert {401, %{"error" => "wrong_audience"}} = record_entry(clerk["ehos_token"], entry_id())

    # A credential that does not verify names nobody, so it gets no row; the plug logs its reason.
    assert decisions(clerk["subject"], "ledger.record_entry") == before

    logs = kubectl!(["-n", Ledger.namespace(), "logs", "deployment/ledger", "-c", "ledger"])

    for reason <- ["expired", "unknown_key", "bad_signature", "wrong_audience"],
        do: assert(logs =~ "eh_os_contract_auth refused a credential: #{reason}")
  end

  # EHOS

  # The script runs in the governance container, which holds the signing keys and reads
  # config/runtime.exs as the server does.
  defp issue_credentials do
    prelude = """
    manifest = #{inspect(File.read!(@manifest))}
    run = #{System.system_time(:millisecond)}
    """

    {output, status} =
      kubectl([
        "-n",
        namespace(),
        "exec",
        "deployment/ehos-governance",
        "-c",
        "governance",
        "--",
        "bin/ehos",
        "eval",
        prelude <> File.read!(@script)
      ])

    case {status, Regex.run(~r/^CREDENTIALS (.+)$/m, output, capture: :all_but_first)} do
      {0, [json]} -> Jason.decode!(json)
      _failed -> flunk("EHOS issued no credentials (exit #{status}):\n#{redact(output)}")
    end
  end

  # What a failure prints can reach CI's log: never a credential or a sign-in link in it.
  defp redact(output) do
    output
    |> String.replace(~r/^CREDENTIALS .*$/m, "CREDENTIALS [redacted]")
    |> String.replace(~r/eyJ[\w-]+\.[\w-]+\.[\w-]+/, "[credential]")
    |> String.replace(~r{/people/log-in/\S+}, "/people/log-in/[token]")
  end

  defp signing_key_pem do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "secret",
      "ehos-governance-signing-keys",
      "-o",
      "jsonpath={.data.current\\.pem}"
    ])
    |> last_line()
    |> Base.decode64!()
  end

  defp sign(claims, signer) do
    {:ok, token, _claims} = Joken.encode_and_sign(claims, signer)
    token
  end

  # ledger

  defp entry_id, do: "entry-#{System.unique_integer([:positive])}"

  defp record_entry(token, entry),
    do: command(token, "ledger.record_entry", %{entry_id: entry, amount: 100})

  # Through a port forward to ledger's Service, opened for each call: a restart replaces the pod a
  # forward is bound to.
  defp command(token, capability, body) do
    with_port_forward(fn port ->
      auth = if token, do: [auth: {:bearer, token}], else: []

      response =
        Req.post!(
          "http://127.0.0.1:#{port}/api/commands/#{capability}",
          [json: body, retry: false] ++ auth
        )

      {response.status, response.body}
    end)
  end

  defp with_port_forward(fun) do
    kubectl = System.find_executable("kubectl")

    port =
      Port.open({:spawn_executable, kubectl}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args: [
          "--context",
          Cluster.context(cluster()),
          "-n",
          Ledger.namespace(),
          "port-forward",
          "service/ledger",
          ":4000"
        ]
      ])

    try do
      fun.(forwarded_port(port, ""))
    after
      # Gone already when kubectl has exited, which forwarded_port/2 reports itself.
      with {:os_pid, pid} <- Port.info(port, :os_pid),
           do: System.cmd("kill", [Integer.to_string(pid)])
    end
  end

  defp forwarded_port(port, seen) do
    receive do
      {^port, {:data, data}} ->
        seen = seen <> data

        case Regex.run(~r/Forwarding from 127\.0\.0\.1:(\d+)/, seen, capture: :all_but_first) do
          [number] -> String.to_integer(number)
          nil -> forwarded_port(port, seen)
        end

      {^port, {:exit_status, status}} ->
        flunk("kubectl port-forward exited #{status}:\n#{seen}")
    after
      30_000 -> flunk("kubectl port-forward did not start:\n#{seen}")
    end
  end

  # ledger's database, read in its primary's pod as PostgreSQL's own superuser.

  defp decisions(subject, capability) do
    rows(
      "SELECT outcome, reason FROM eh_os_contract_auth_decisions " <>
        "WHERE subject = #{literal(subject)} AND capability = #{literal(capability)} ORDER BY id"
    )
  end

  # The engine names the actor `actor:<sub>` and the instance `<process>|<correlation>`.
  defp commands(subject, entry) do
    rows(
      "SELECT outcome FROM eh_os_contract_commands " <>
        "WHERE issued_by = #{literal("actor:" <> subject)} " <>
        "AND instance_id = #{literal("entries|" <> entry)}"
    )
  end

  # Each row as a JSON object, so NULL stays nil and no column is split on a separator.
  defp rows(query) do
    output =
      kubectl!([
        "-n",
        Ledger.namespace(),
        "exec",
        "ledger-db-1",
        "-c",
        "postgres",
        "--",
        "psql",
        "--dbname=app",
        "--no-align",
        "--tuples-only",
        "--quiet",
        "--command",
        "SELECT row_to_json(r) FROM (#{query}) r"
      ])

    # kubectl merges its warnings into the output; a row is a line holding a JSON object.
    for "{" <> _ = line <- String.split(output, "\n", trim: true), do: Jason.decode!(line)
  end

  # The one ledger pod, once no other is left: one still terminating counts until its containers
  # have stopped, and one that has finished (evicted, failed) does not. About two minutes at most.
  defp await_one_ledger_pod(attempts \\ 60) do
    pods =
      kubectl!([
        "-n",
        Ledger.namespace(),
        "get",
        "pods",
        "-l",
        "app.kubernetes.io/name=ledger",
        "--field-selector=status.phase!=Failed,status.phase!=Succeeded",
        "-o",
        "jsonpath={.items[*].metadata.name}"
      ])
      |> last_line()
      |> String.split()

    case pods do
      [pod] ->
        pod

      _other when attempts > 1 ->
        Process.sleep(2_000)
        await_one_ledger_pod(attempts - 1)

      other ->
        flunk("ledger runs #{length(other)} pods, not one: #{inspect(other)}")
    end
  end

  # kubectl merges its warnings into the output, before the value.
  defp last_line(output), do: output |> String.split("\n", trim: true) |> List.last("")

  # Only ever given values this test made or EHOS issued (ids, capability names), quoted anyway.
  defp literal(value), do: "'" <> String.replace(value, "'", "''") <> "'"
end
