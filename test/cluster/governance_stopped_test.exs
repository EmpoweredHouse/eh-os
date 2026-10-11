defmodule Ehos.Cluster.GovernanceStoppedTest do
  # Stage 5's closing test, with first_deployment_test.exs: EHOS configures the path and is not on
  # it (P-7, FM-11). The first client application, `ehos-ledger`, deployed by EHOS by digest, keeps
  # serving and deciding at its address with the credentials EHOS issued before, while the
  # governance plane is stopped; the operator keeps what it made as decided; and EHOS's address
  # answers 503 with the chart's page for when EHOS is unavailable, so nothing can be deployed,
  # granted or created.
  #
  # Before the tests, EHOS deploys ledger again and issues two credentials (Ehos.FirstDeployment),
  # then its governance plane is scaled to zero and stays there until every test here has run, as
  # in Stage 4's closing test.
  #
  # Not async: the other cluster tests need EHOS answering. ExUnit runs the modules that are not
  # async one at a time, in no set order, so this one puts EHOS back, ready, before the next.
  use Ehos.ClusterCase, async: false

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

  # P-7: deploying, granting and creating environments are refused with a clear message. The
  # console's paths answer with the page, and those programs call with the same as JSON, in the
  # API's own error shape. Traefik may take a moment to see the governance plane's endpoints gone,
  # and the page's back after unavailable_page_test.exs, answering its own 503 meanwhile.
  @tag evidence: "P-7"
  test "EHOS's address answers 503 with a page saying EHOS is unavailable and running applications keep serving" do
    page =
      await("EHOS's address did not answer 503 with the page", 30, fn ->
        case request("/", retry: false) do
          {:ok, %Req.Response{status: 503} = response} ->
            match?(["text/html" <> _], Req.Response.get_header(response, "content-type")) &&
              response

          _other ->
            nil
        end
      end)

    assert ["text/html" <> _] = Req.Response.get_header(page, "content-type")
    assert ["no-store"] = Req.Response.get_header(page, "cache-control")
    assert ["nosniff"] = Req.Response.get_header(page, "x-content-type-options")
    assert ["default-src 'none';" <> _] = Req.Response.get_header(page, "content-security-policy")

    document = LazyHTML.from_document(page.body)
    assert document |> LazyHTML.query("main#ehos-unavailable") |> Enum.count() == 1
    text = LazyHTML.text(document)
    assert text =~ "EHOS is unavailable"
    assert text =~ "Running applications keep serving"
    assert text =~ "Deploying, granting roles and creating environments wait until EHOS returns"

    # The console's pages, a deployment through the API, EHOS's keys, and the schemas it publishes.
    for {method, path, type} <- [
          {:get, "/environments", "text/html"},
          {:post, "/api/v1/deployments?environment=#{environment()}", "application/json"},
          {:get, "/.well-known/jwks.json", "application/json"},
          {:get, "/schemas/ehos.yaml/v1.json", "application/json"},
          # #127: sign-in's endpoints a client's server calls; the two a browser opens are pages.
          {:post, "/oauth/token", "application/json"},
          {:get, "/oauth/userinfo", "application/json"},
          {:post, "/oauth/userinfo", "application/json"},
          {:get, "/oauth/authorize", "text/html"},
          {:get, "/oauth/end_session", "text/html"}
        ] do
      {:ok, response} = request(path, method: method, body: "{}", retry: false)
      assert response.status == 503, "#{method} #{path}: #{response.status}"
      assert [^type <> _] = Req.Response.get_header(response, "content-type")
    end

    {:ok, api} = request("/api/v1/deployments", method: :post, body: "{}", retry: false)
    assert %{"errors" => %{"detail" => "EHOS is unavailable." <> _}} = api.body

    {:ok, token} = request("/oauth/token", method: :post, body: "{}", retry: false)
    assert %{"error" => "temporarily_unavailable"} = token.body
  end

  # Traefik fetches the page with the original request's headers, which nginx would answer with
  # part of the page, or none, on a 200: it answers 503, so the whole page, whatever they ask.
  @tag evidence: "P-7"
  test "a conditional or partial request gets the whole page all the same" do
    for {name, value} <- [
          {"if-none-match", "*"},
          {"if-match", ~s("x")},
          {"if-unmodified-since", "Thu, 01 Jan 1970 00:00:00 GMT"},
          {"range", "bytes=0-3"}
        ] do
      {:ok, api} = request("/api/v1/deployments", headers: [{name, value}], retry: false)
      assert api.status == 503, "#{name}: #{api.status}"
      assert %{"errors" => %{"detail" => "EHOS is unavailable." <> _}} = api.body

      {:ok, page} = request("/", headers: [{name, value}], retry: false)
      assert page.status == 503, "#{name}: #{page.status}"
      assert page.body =~ "EHOS is unavailable"
    end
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

    kubectl!(["-n", env_namespace(), "delete", "ingress", "ledger"])

    await("ledger's Ingress was not made again", @undone_within, fn ->
      match?({_output, 0}, kubectl(["-n", env_namespace(), "get", "ingress", "ledger"]))
    end)

    assert {200, _recorded} = record_entry(clerk["token"])
  end

  defp replicas,
    do: ["-n", env_namespace(), "get", "deployment", "ledger", "-o", "jsonpath={.spec.replicas}"]
end
