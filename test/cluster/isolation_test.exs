defmodule Ehos.Cluster.IsolationTest do
  # D-98's isolation, on the local cluster (P-6 across environments, TESTING.md): the credential the
  # pages of an application get in one of its ephemeral environments is refused by the same
  # application in production, which takes the same person's credential for production. The
  # request reaches production through the ingress controller, as one from an ephemeral
  # environment's pods would: that path is open, and it is the credential that carries no
  # authority there.
  #
  # Production is `ehos-ledger`'s image, by digest, deployed by the governance plane in an
  # environment of its own, `isolation`, so that the other tests keep theirs. Its ephemeral
  # environment is made by the governance plane as a deployer makes one, and holds ledger's version
  # in force but no workload: what is tested is the credential its pages would get, issued through
  # the function sign-in calls, which needs none (test/support/cluster/isolation.exs). Nothing here
  # prints a credential: a failure message can reach CI's log.
  use Ehos.ClusterCase, async: false

  alias Ehos.Dev.ServerCheck

  @moduletag timeout: :timer.minutes(15)
  @moduletag evidence: "D-98"

  @script "test/support/cluster/isolation.exs"
  @marker "ISOLATION"
  @image ServerCheck.ledger_image()
  @production "isolation"
  @host "ledger.#{@production}.ehos.localhost"

  setup_all do
    require_pull_credential!(@image)
    manifest = File.read!(ServerCheck.ledger_manifest())

    %{"deployment" => deployment} =
      governance_eval!(@script, @marker,
        action: "deploy",
        production: @production,
        image: @image,
        manifest: manifest
      )

    await_deployment(deployment, "active", 600)

    # Active is its pods ready; its route and certificate may take a moment more.
    await("#{@host} did not answer", 60, fn ->
      match?(
        {:ok, %Req.Response{status: 401, body: %{"error" => "no_credential"}}},
        record_entry(nil)
      )
    end)

    # Unique across runs on a cluster that keeps what earlier ones made.
    run = System.system_time(:millisecond)
    ephemeral = "isolation-pr-#{run}"

    on_exit(fn -> governance_eval!(@script, @marker, action: "remove", ephemeral: ephemeral) end)

    credentials =
      governance_eval!(@script, @marker,
        action: "credentials",
        production: @production,
        ephemeral: ephemeral,
        template: "isolation",
        manifest: manifest,
        run: run
      )

    %{credentials: credentials, ephemeral: ephemeral}
  end

  @tag evidence: "P-6"
  test "production refuses the credential ledger's pages get in its ephemeral environment",
       %{credentials: credentials, ephemeral: ephemeral} do
    # Made as D-98 makes one: ledger's own, ephemeral; and each credential is for ledger in the
    # environment it was issued for, which is all that tells them apart (D-64).
    assert credentials["ephemeral_type"] == "ephemeral"
    assert audience(credentials["tokens"]["ephemeral"]) == "ledger/#{ephemeral}"
    assert audience(credentials["tokens"]["production"]) == "ledger/#{@production}"

    # Refused for its audience alone: any other failure of a credential is a 401 too.
    assert {:ok, %Req.Response{status: 401, body: %{"error" => "wrong_audience"}}} =
             record_entry(credentials["tokens"]["ephemeral"])
  end

  test "production takes the same person's credential for production, so the refusal is the audience's",
       %{credentials: credentials} do
    assert {:ok, %Req.Response{status: status}} =
             record_entry(credentials["tokens"]["production"])

    assert status in 200..299, "production's own credential was answered #{status}"
  end

  # The audience a credential names, read from its claims without verifying them: the test only
  # tells which environment it was issued for.
  defp audience(token) do
    case String.split(token, ".", parts: 3) do
      [_header, claims, _signature] ->
        claims |> Base.url_decode64!(padding: false) |> Jason.decode!() |> Map.fetch!("aud")

      _not_a_jws ->
        flunk("a credential is not a signed token")
    end
  end

  # A command at ledger in production, through the ingress controller, as a page or a pod reaches
  # it, with `token` or none.
  defp record_entry(token) do
    auth = if token, do: [{"authorization", "Bearer " <> token}], else: []
    entry = "entry-#{System.system_time(:microsecond)}-#{System.unique_integer([:positive])}"

    Req.request(
      url: "https://127.0.0.1:#{cluster().https_port}/api/commands/ledger.record_entry",
      method: :post,
      json: %{entry_id: entry, amount: 100},
      headers: [{"host", @host} | auth],
      connect_options: [hostname: @host, transport_opts: [cacertfile: ca_file()], timeout: 10_000],
      redirect: false,
      retry: false,
      receive_timeout: 20_000
    )
  end
end
