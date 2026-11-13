defmodule Ehos.SignIn.CodeStoreTest do
  use Ehos.DataCase, async: true

  alias Attesto.AuthorizationCode
  alias Attesto.Secret
  alias Ehos.SignIn.CodeStore
  alias Ehos.SignInSessions.Code

  @moduletag evidence: "D-64"

  @verifier String.duplicate("v", 43)

  defp issue(opts \\ []) do
    {:ok, code} =
      AuthorizationCode.issue(
        CodeStore,
        %{
          client_id: "ledger/production",
          redirect_uri: "https://ledger.production.ehos.test/auth/ehos/callback",
          code_challenge: Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false),
          code_challenge_method: "S256",
          subject: Ecto.UUID.generate(),
          scope: ["openid"],
          claims: %{"nonce" => "n"}
        },
        opts
      )

    code
  end

  defp redeem(code, verifier \\ @verifier) do
    AuthorizationCode.redeem(CodeStore, code, %{
      redirect_uri: "https://ledger.production.ehos.test/auth/ehos/callback",
      client_id: "ledger/production",
      code_verifier: verifier
    })
  end

  test "a code is redeemed once" do
    code = issue()

    assert {:ok, grant} = redeem(code)
    assert grant.claims == %{"nonce" => "n"}
    assert redeem(code) == {:error, :invalid_grant}
  end

  test "a code is spent by a redemption that fails" do
    code = issue()

    assert redeem(code, String.duplicate("w", 43)) == {:error, :pkce_failed}
    assert redeem(code) == {:error, :invalid_grant}
  end

  test "a code presented again after its redemption completed reports what it issued" do
    code = issue()
    {:ok, grant} = redeem(code)
    :ok = AuthorizationCode.finalize(CodeStore, code, grant)

    assert {:error, {:reuse, meta}} = redeem(code)
    assert meta.subject == grant.subject
  end

  test "a code presented again reports what it issued from a marker with no family deadline" do
    code = issue()
    {:ok, grant} = redeem(code)
    # As attesto before 2.4.0 wrote it: no `replay_retain_until`.
    meta = %{"family_id" => "family-1", "subject" => grant.subject}

    Code
    |> Repo.get!(Secret.hash(code))
    |> Ecto.Changeset.change(consumed_meta: meta)
    |> Repo.update!()

    assert redeem(code) ==
             {:error, {:reuse, %{family_id: "family-1", subject: grant.subject}}}
  end

  test "an expired code is refused" do
    code = issue(ttl: 1, now: System.os_time(:second) - 10)
    assert redeem(code) == {:error, :expired}
  end

  test "pruning removes the rows of codes expired more than ten minutes ago" do
    old = issue(ttl: 1, now: System.os_time(:second) - 3600)
    recent = issue(ttl: 1, now: System.os_time(:second) - 60)

    assert CodeStore.prune() == :ok

    refute Repo.get(Code, Secret.hash(old))
    assert Repo.get(Code, Secret.hash(recent))
  end
end
