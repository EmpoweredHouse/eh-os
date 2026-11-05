defmodule Ehos.GitHubTokenFixtures do
  @moduledoc """
  GitHub Actions' OIDC tokens as the tests sign them (D-110): one RSA key for the whole run, served
  as GitHub's keys through `Ehos.DeploymentIdentities.GitHubJWKSMock`, and claims as a job in
  `EmpoweredHouse/ledger` sends them.

  The node's key cache (`Ehos.DeploymentIdentities.GitHubKeys`) is one process for every test,
  served by `test/test_helper.exs` for the whole run, with the same key a test's own cache gets,
  through an allowance of the helper's process. A test in Mox's global mode has its own process
  own every mock, so one that exchanges a GitHub token there calls `serve_keys/0` first.
  """

  alias Ehos.Credentials
  alias Ehos.DeploymentIdentities.{GitHubJWKSMock, GitHubKeys}

  @kid "ehos-test-github-key"

  @doc """
  The key the tests sign GitHub's tokens with, made once per run by `test/test_helper.exs`, before
  any test, so two tests made at once never make two.
  """
  def key do
    case :persistent_term.get({__MODULE__, :key}, nil) do
      nil ->
        key = JOSE.JWK.generate_key({:rsa, 2048})
        :persistent_term.put({__MODULE__, :key}, key)
        key

      key ->
        key
    end
  end

  @doc "The key id GitHub's keys name it by."
  def kid, do: @kid

  @doc "GitHub's key set, as its address serves it."
  def jwks(keys \\ [key()]) do
    %{
      "keys" =>
        for key <- keys do
          {_fields, public} = key |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()
          Map.merge(public, %{"kid" => @kid, "use" => "sig", "alg" => "RS256"})
        end
    }
  end

  @doc """
  What a fetch of `jwks(keys)` gives: the keys by kid, kept for an hour, as GitHub answers.
  """
  @spec keys_fetched([JOSE.JWK.t()]) :: {:ok, %{String.t() => JOSE.JWK.t()}, pos_integer()}
  def keys_fetched(keys \\ [key()]) do
    {:ok, Map.new(keys, &{@kid, JOSE.JWK.to_public(&1)}), :timer.hours(1)}
  end

  @doc """
  Serves the tests' key to `server`, a key cache this process started, or to the node's own when
  none is given: `test/test_helper.exs` serves that one for the whole run.
  """
  @spec serve_keys(pid()) :: :ok
  def serve_keys(server \\ Process.whereis(GitHubKeys)) when is_pid(server) do
    Hammox.stub(GitHubJWKSMock, :fetch, fn _opts -> keys_fetched() end)
    _mock = Hammox.allow(GitHubJWKSMock, self(), server)
    :ok
  end

  @doc "Answers as GitHub does, its keys cacheable for an hour (Plug's own default is `max-age=0`)."
  def serve_jwks(conn, keys \\ jwks()) do
    conn
    |> Plug.Conn.put_resp_header("cache-control", "public, max-age=3600")
    |> Req.Test.json(keys)
  end

  @doc "Claims as a job of `EmpoweredHouse/ledger`'s pull request 7 sends them, with `changes`."
  def claims(changes \\ %{}) do
    now = System.os_time(:second)

    Map.merge(
      %{
        "iss" => "https://token.actions.githubusercontent.com",
        "aud" => Credentials.issuer(),
        "iat" => now,
        "nbf" => now,
        "exp" => now + 300,
        "jti" => Ecto.UUID.generate(),
        "sub" => "repo:EmpoweredHouse/ledger:pull_request",
        "repository" => "EmpoweredHouse/ledger",
        "repository_id" => "2002",
        "repository_owner" => "EmpoweredHouse",
        "repository_owner_id" => "101",
        "ref" => "refs/pull/7/merge",
        "ref_protected" => "false",
        "event_name" => "pull_request",
        "job_workflow_ref" =>
          "EmpoweredHouse/ledger/.github/workflows/preview.yml@refs/pull/7/merge",
        "sha" => String.duplicate("a", 40),
        "actor" => "grace",
        "actor_id" => "3003",
        "run_id" => "40001",
        "run_attempt" => "1"
      },
      changes
    )
  end

  @doc "A token GitHub would sign with `claims`, by `key` and under `kid`."
  def token(claims \\ claims(), key \\ key(), kid \\ @kid) do
    {_jws, token} =
      key
      |> JOSE.JWT.sign(%{"alg" => "RS256", "kid" => kid, "typ" => "JWT"}, claims)
      |> JOSE.JWS.compact()

    token
  end
end
