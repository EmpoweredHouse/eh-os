defmodule Ehos.DeploymentIdentities.GitHubTokenTest do
  # D-110: what a GitHub Actions token must be before anything is matched against a trust, and
  # what EHOS reads of it. A key cache of the test's own serves the tests' key as GitHub's.
  use ExUnit.Case, async: true

  import Ehos.GitHubTokenFixtures

  alias Ehos.DeploymentIdentities.{GitHubKeys, GitHubToken}

  @moduletag evidence: "D-110"

  setup {Ehos.SettingsStubs, :real}

  setup do
    keys = start_supervised!({GitHubKeys, name: nil})
    :ok = serve_keys(keys)
    %{keys: keys}
  end

  defp verify(token, keys), do: GitHubToken.verify(token, System.os_time(:second), keys)

  test "a token GitHub signed for EHOS is read, its ids as numbers", %{keys: keys} do
    assert {:ok, claims} = verify(token(), keys)

    assert claims.repository == "EmpoweredHouse/ledger"
    assert claims.repository_id == 2002
    assert claims.repository_owner_id == 101
    assert claims.ref == "refs/pull/7/merge"
    refute claims.ref_protected
    assert claims.event_name == "pull_request"
    assert claims.actor == "grace"
    assert claims.actor_id == 3003
    assert claims.run_attempt == 1
    assert is_nil(claims.environment)
  end

  test "an environment and a protected ref are read when GitHub names them", %{keys: keys} do
    token = token(claims(%{"environment" => "preview", "ref_protected" => "true"}))
    assert {:ok, %{environment: "preview", ref_protected: true}} = verify(token, keys)
  end

  test "a forged signature, another issuer or another audience is refused", %{keys: keys} do
    other_key = JOSE.JWK.generate_key({:rsa, 2048})

    assert {:error, :bad_signature, "ehos-test-github-key"} =
             verify(token(claims(), other_key), keys)

    assert {:error, :wrong_issuer, _kid} =
             verify(token(claims(%{"iss" => "https://gitlab.example"})), keys)

    # GitHub's default audience, the repository owner's address, is never EHOS's.
    assert {:error, :wrong_audience, _kid} =
             verify(token(claims(%{"aud" => "https://github.com/EmpoweredHouse"})), keys)
  end

  test "a token expired past a minute's leeway, or not yet valid, is refused", %{keys: keys} do
    now = System.os_time(:second)
    assert {:ok, _} = verify(token(claims(%{"exp" => now - 30})), keys)
    assert {:error, :expired, _} = verify(token(claims(%{"exp" => now - 61})), keys)
    assert {:error, :expired, _} = verify(token(claims(%{"nbf" => now + 120})), keys)
  end

  test "a key GitHub does not serve is unknown, and not anything else", %{keys: keys} do
    assert {:error, :unknown_key, "another"} = verify(token(claims(), key(), "another"), keys)
  end

  test "anything but RS256, or not a token, is malformed before any key is looked up", %{
    keys: keys
  } do
    {_jws, hs256} =
      JOSE.JWK.from_oct("secret")
      |> JOSE.JWT.sign(%{"alg" => "HS256", "kid" => kid()}, claims())
      |> JOSE.JWS.compact()

    assert {:error, :malformed, _} = verify(hs256, keys)
    assert {:error, :malformed, nil} = verify("not.a.token", keys)
    assert {:error, :malformed, nil} = verify(String.duplicate("a", 20_000), keys)
    assert {:error, :malformed, nil} = verify(nil, keys)
  end

  test "a claim EHOS reads is bounded and checked, signed or not", %{keys: keys} do
    for changes <- [
          %{"repository_id" => "12a"},
          %{"repository_id" => "0"},
          %{"actor_id" => nil},
          %{"ref" => String.duplicate("r", 1025)},
          %{"actor" => String.duplicate("a", 256)},
          %{"repository_id" => "9223372036854775808"},
          %{"ref" => "refs/heads/a\u202Eb"},
          %{"actor" => "grace\nadmin"},
          %{"environment" => "pre\u2028view"},
          %{"ref_protected" => "maybe"}
        ] do
      assert {:error, :malformed, _} = verify(token(claims(changes)), keys),
             "#{inspect(changes)} was read"
    end
  end
end
