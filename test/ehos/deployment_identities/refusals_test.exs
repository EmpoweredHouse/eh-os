defmodule Ehos.DeploymentIdentities.RefusalsTest do
  # D-110, amending D-39: exchanges refused before their repository is known to be trusted are
  # counted, and written as one row a reason, with a bounded sample, whatever arrives. Not async:
  # the counter is the node's, and no other test counts while this one reads it.
  use EhosWeb.ConnCase, async: false

  import Ecto.Query
  import Ehos.GitHubTokenFixtures

  alias Ehos.Audit.Event
  alias Ehos.DeploymentIdentities.Refusals
  alias Ehos.Repo

  @moduletag evidence: "D-110"

  setup do
    :ok = serve_keys()
    # Whatever an earlier module left counted.
    _ = :sys.replace_state(Refusals, fn _counts -> %{} end)
    :ok
  end

  defp exchange(token) do
    build_conn()
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post(
      "/oauth/token",
      URI.encode_query(%{
        "grant_type" => "urn:ietf:params:oauth:grant-type:token-exchange",
        "client_id" => "github-actions",
        "subject_token" => token,
        "subject_token_type" => "urn:ietf:params:oauth:token-type:id_token",
        "audience" => "ehos"
      })
    )
  end

  defp written,
    do: Repo.all(from e in Event, where: e.action == "deployment_identity.exchange_refused")

  test "a stream of untrusted tokens from many repositories is one row a reason, with its count" do
    for repository <- 1..30 do
      conn = exchange(token(claims(%{"repository_id" => to_string(1_000_000 + repository)})))
      assert %{"error" => "invalid_grant"} = json_response(conn, 400)
    end

    forged = JOSE.JWK.generate_key({:rsa, 2048})
    for _ <- 1..5, do: exchange(token(claims(), forged))
    for _ <- 1..3, do: exchange("garbage")

    # Nothing is written per request.
    assert written() == []

    :ok = Refusals.flush()

    rows = Map.new(written(), &{&1.reason, &1})
    assert Map.keys(rows) |> Enum.sort() == ["bad_signature", "malformed", "no_trust"]

    assert rows["no_trust"].details["count"] == 30
    assert length(rows["no_trust"].details["repository_ids"]) == 10
    assert rows["bad_signature"].details["count"] == 5
    assert rows["bad_signature"].details["kids"] == [kid()]
    assert rows["malformed"].details["count"] == 3
    assert Enum.all?(Map.values(rows), &(&1.outcome == :refused and is_nil(&1.actor_id)))

    # Counted from nothing again.
    :ok = Refusals.flush()
    assert length(written()) == 3
  end
end
