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
  alias Ehos.FirstDeployment

  @moduletag timeout: :timer.minutes(15)

  @script "test/support/cluster/isolation.exs"
  @marker "ISOLATION"
  @image ServerCheck.ledger_image()
  @production "isolation"
  @host "ledger.#{@production}.ehos.localhost"

  setup_all do
    require_pull_credential!(@image)

    # DO NOT MERGE (#2797): a readiness the server never answers, to show what a failed wait prints.
    manifest =
      ServerCheck.ledger_manifest()
      |> File.read!()
      |> Jason.decode!()
      |> put_in(["health", "ready"], "/health/never-ready")
      |> Jason.encode!()

    %{"deployment" => deployment} =
      governance_eval!(@script, @marker,
        action: "deploy",
        production: @production,
        image: @image,
        manifest: manifest
      )

    await_deployment(deployment, "active", 300)

    # Unique across runs on a cluster that keeps what earlier ones made; one an interrupted run
    # left is removed by the next.
    ephemeral = "isolation-pr-#{System.system_time(:millisecond)}"

    on_exit(fn ->
      with %{"refused" => reason} <-
             governance_eval!(@script, @marker, action: "remove", ephemeral: ephemeral) do
        IO.warn("#{ephemeral} was not removed, and the next run removes it: #{reason}")
      end
    end)

    credentials =
      governance_eval!(@script, @marker,
        action: "credentials",
        production: @production,
        ephemeral: ephemeral,
        template: "isolation",
        manifest: manifest
      )

    %{credentials: credentials, ephemeral: ephemeral}
  end

  # One test for each record: ExUnit selects `--only evidence:ID` by one tag value.
  @tag evidence: "D-98"
  test "ledger's ephemeral environment gets a credential of its own, which production refuses",
       %{credentials: credentials, ephemeral: ephemeral} do
    # Made as D-98 makes one: ledger's own, ephemeral; and each credential is for ledger in the
    # environment it was issued for, which is all that tells them apart (D-64).
    assert credentials["ephemeral_type"] == "ephemeral"
    assert audience(credentials["tokens"]["ephemeral"]) == "ledger/#{ephemeral}"
    assert audience(credentials["tokens"]["production"]) == "ledger/#{@production}"

    assert {401, %{"error" => "wrong_audience"}} =
             record_entry(credentials["tokens"]["ephemeral"])
  end

  @tag evidence: "P-6"
  test "production refuses the ephemeral credential for its audience alone, and takes its own",
       %{credentials: credentials} do
    # Any other failure of a credential is a 401 too; the same person's credential for production,
    # signed with the same keys, is taken.
    assert {401, %{"error" => "wrong_audience"}} =
             record_entry(credentials["tokens"]["ephemeral"])

    assert {status, _body} = record_entry(credentials["tokens"]["production"])
    assert status in 200..299, "production's own credential was answered #{status}"
  end

  # The audience a credential names, read from its claims without verifying them: the test only
  # tells which environment it was issued for.
  defp audience(token) do
    case Joken.peek_claims(token) do
      {:ok, %{"aud" => audience}} -> audience
      _not_a_jws -> flunk("a credential is not a signed token with an audience")
    end
  end

  # A new entry at ledger in production, through the ingress controller, as a page or a pod
  # reaches it.
  defp record_entry(token) do
    entry = "entry-#{System.system_time(:microsecond)}-#{System.unique_integer([:positive])}"
    FirstDeployment.command(token, "ledger.record_entry", %{entry_id: entry, amount: 100}, @host)
  end
end
