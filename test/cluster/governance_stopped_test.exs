defmodule Ehos.Cluster.GovernanceStoppedTest do
  # Stage 5's closing test, with first_deployment_test.exs: EHOS configures the path and is not on
  # it (P-7, FM-11). The first client application, `ehos-ledger`, deployed by EHOS by digest, keeps
  # serving and deciding at its address with the credentials EHOS issued before, while the
  # governance plane is stopped; the operator keeps what it made as decided; and a connection to
  # EHOS's address fails, so nothing can be deployed, granted or created. Since the governance
  # plane ends the console's TLS itself (D-117), nothing else can answer for its address over TLS:
  # no page says EHOS is unavailable, and every client sees a connection that does not open.
  #
  # Before the tests, EHOS deploys ledger again and issues two credentials (Ehos.FirstDeployment),
  # then its governance plane is scaled to zero and stays there until every test here has run.
  #
  # Not async: the other cluster tests need EHOS answering. ExUnit runs the modules that are not
  # async one at a time, in no set order, so this one puts EHOS back, ready, before the next.
  # D-183's failover tier, since it stops a platform part.
  use Ehos.ClusterCase, async: false, tier: :cluster_failover

  import Ehos.FirstDeployment

  @moduletag timeout: :timer.minutes(15)

  @governance ["-n", "ehos-system", "deployment/ehos-governance"]

  # 7a's bound for the operator undoing a change to what it made, as rollout_test.exs states it.
  @undone_within 25

  setup_all do
    context = deploy!()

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

    context
  end

  # P-7 (D-117): deploying, granting and creating environments are refused, as a connection to
  # EHOS's address that does not open. Traefik passes the console's address through to the
  # governance plane, which has no pod: the handshake is closed, or answered with Traefik's own
  # certificate, which no client trusts for EHOS's name; it is never served by anything else.
  # Traefik may take a moment to see the governance plane's endpoints gone. A workload that reads
  # the people (D-81) can neither take a credential, nor read anyone, nor check what they may do
  # (D-259), as the token endpoint and the people's paths show, and ledger serves all the same.
  @tag evidence: "P-7"
  test "a connection to EHOS's address fails, for the console's pages and the paths programs call, and ledger serves",
       %{clerk: clerk} do
    await("EHOS's address still answered", 30, fn ->
      match?({:error, %Req.TransportError{}}, request("/", retry: false))
    end)

    for {method, path} <- [
          {:get, "/installation/environments"},
          {:post, "/api/v1/deployments?environment=#{environment()}"},
          {:get, "/.well-known/jwks.json"},
          {:post, "/oauth/token"},
          {:get, "/api/v1/people"},
          {:post, "/api/v1/people/capability-checks"}
        ] do
      assert {:error, %Req.TransportError{}} =
               request(path, method: method, body: "{}", retry: false),
             "#{method} #{path} was answered"
    end

    assert {200, _recorded} = record_entry(clerk["token"])
  end

  # FM-11: applications serve, and credentials are verified locally.
  @tag evidence: "FM-11"
  test "at ledger's address, the clerk's credential records an entry and the auditor's is refused",
       %{clerk: clerk, auditor: auditor} do
    assert {200, %{"events" => [%{"type" => "entries.recorded"}]}} =
             record_entry(clerk["token"])

    assert {403, %{"refused" => "missing_capability"}} = record_entry(auditor["token"])
  end

  @tag evidence: "P-7"
  test "a deleted pod of ledger's is replaced, and the new one decides as the old one did",
       %{clerk: clerk} do
    await("ledger did not run one pod", 180, fn -> length(serving_pods()) == 1 end)
    [old] = Enum.map(serving_pods(), & &1["metadata"]["name"])
    kubectl!(["-n", env_namespace(), "delete", "pod", old, "--wait=false"])

    await("ledger's pod was not replaced", 180, fn ->
      match?([%{"metadata" => %{"name" => name}}] when name != old, serving_pods())
    end)

    # #1425: until the ingress routes to the new pod, Traefik answers 502, which record_entry/1
    # retries; the first answer from ledger is the new pod's.
    assert {200, _recorded} = record_entry(clerk["token"])
  end

  # The operator undoes a change to what it made by itself (D-55, D-65): the Deployment's replicas,
  # and the route deleted, after which ledger answers at its address again.
  @tag evidence: "P-7"
  test "a kubectl change to ledger's objects is undone by the operator alone", %{clerk: clerk} do
    kubectl!(["-n", env_namespace(), "scale", "deployment", "ledger", "--replicas=3"])

    await("ledger's replicas were not put back", @undone_within, fn ->
      replicas()
      |> kubectl!()
      |> last_line() == "1"
    end)

    # D-117: ledger's route is in ehos-addresses, under a name the operator gives it (#828).
    route =
      kubectl!([
        "-n",
        "ehos-addresses",
        "get",
        "ingress",
        "-l",
        "ehos.empowered.house/environment=#{environment()},ehos.empowered.house/host=ledger",
        "-o",
        "jsonpath={.items[0].metadata.name}"
      ])
      |> last_line()

    kubectl!(["-n", "ehos-addresses", "delete", "ingress", route])

    await("ledger's Ingress was not made again", @undone_within, fn ->
      match?({_output, 0}, kubectl(["-n", "ehos-addresses", "get", "ingress", route]))
    end)

    assert {200, _recorded} = record_entry(clerk["token"])
  end

  defp replicas,
    do: ["-n", env_namespace(), "get", "deployment", "ledger", "-o", "jsonpath={.spec.replicas}"]
end
