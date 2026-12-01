defmodule Ehos.SignIn.CodeStoreTest do
  use Ehos.DataCase, async: true

  alias Attesto.AuthorizationCode
  alias Attesto.RefreshToken
  alias Attesto.Secret
  alias Ehos.SignIn.CodeStore
  alias Ehos.SignIn.RefreshStore
  alias Ehos.SignInSessions
  alias Ehos.SignInSessions.Code

  @moduletag evidence: "D-64"

  @verifier String.duplicate("v", 43)

  test "a code is redeemed once" do
    code = issue()

    assert {:ok, grant} = redeem(code)
    assert grant.claims == %{"nonce" => "n", "sid" => grant.claims["sid"]}
    assert redeem(code) == {:error, :invalid_grant}
  end

  test "a presentation with the wrong verifier leaves the code to its client" do
    code = issue()

    assert redeem(code, String.duplicate("w", 43)) == {:error, :pkce_failed}
    assert {:ok, _grant} = redeem(code)
  end

  test "a code presented again after its redemption completed reports what it issued" do
    code = issue()
    {:ok, grant} = redeem(code)
    :ok = AuthorizationCode.finalize(CodeStore, code, grant)

    assert redeem(code) ==
             {:error,
              {:reuse, %{family_id: nil, subject: grant.subject, replay_retain_until: nil}}}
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
             {:error,
              {:reuse, %{family_id: "family-1", subject: grant.subject, replay_retain_until: nil}}}
  end

  test "an expired code is refused" do
    code = issue(ttl: 1, now: System.os_time(:second) - 10)
    assert redeem(code) == {:error, :expired}
  end

  test "a code a node of the release before issued is redeemed" do
    code = issue()

    Code
    |> Repo.get!(Secret.hash(code))
    |> Ecto.Changeset.change(grant_data: nil)
    |> Repo.update!()

    assert {:ok, _grant} = redeem(code)
    assert {:ok, %{state: :claimed}} = CodeStore.read(Secret.hash(code))
  end

  test "a code a node of the release before claimed is claimed here too" do
    code = issue()
    # As attesto before 2.23.0 spent a code: its `data` cleared.
    Repo.update_all(from(c in Code, where: c.code_hash == ^Secret.hash(code)), set: [data: nil])

    assert {:ok, %{state: :claimed}} = CodeStore.read(Secret.hash(code))
    assert redeem(code) == {:error, :invalid_grant}
  end

  test "ending a session deletes its live codes and flags its claimed ones revoked" do
    sid = "sid-#{System.unique_integer([:positive])}"
    live = issue(sid: sid)
    claimed = issue(sid: sid)
    {:ok, _grant} = redeem(claimed)

    :ok = SignInSessions.end_sessions([sid])

    assert CodeStore.read(Secret.hash(live)) == :error
    assert {:ok, %{state: :claimed, revoked: true}} = CodeStore.read(Secret.hash(claimed))
  end

  test "a redemption that finishes after its session ended revokes the family it issued" do
    sid = "sid-#{System.unique_integer([:positive])}"
    code = issue(sid: sid)
    {:ok, grant} = redeem(code)
    :ok = SignInSessions.end_sessions([sid])

    {:ok, issued} =
      AuthorizationCode.issue_refresh_and_finalize(
        CodeStore,
        code,
        grant,
        RefreshStore,
        %{
          subject: grant.subject,
          client_id: grant.client_id,
          scope: grant.scope,
          auth_time: System.os_time(:second)
        }
      )

    assert RefreshStore.get(Secret.hash(issued.token)) == :error
  end

  test "pruning removes the rows of codes expired more than ten minutes ago" do
    old = issue(ttl: 1, now: System.os_time(:second) - 3600)
    recent = issue(ttl: 1, now: System.os_time(:second) - 60)

    assert CodeStore.prune() == :ok

    refute Repo.get(Code, Secret.hash(old))
    assert Repo.get(Code, Secret.hash(recent))
  end

  test "pruning keeps a redeemed code while the family it issued has a token" do
    code = issue(ttl: 1, now: System.os_time(:second) - 3600)
    hash = Secret.hash(code)
    {:ok, issued} = issue_refresh()
    :ok = CodeStore.claim(hash)
    redemption = %{family_id: issued.family_id, subject: "s", replay_retain_until: nil}
    {:ok, false} = CodeStore.finish(hash, redemption)

    assert CodeStore.prune() == :ok
    assert Repo.get(Code, hash)

    :ok = RefreshStore.revoke_family(issued.family_id)

    assert CodeStore.prune() == :ok
    refute Repo.get(Code, hash)
  end

  test "pruning keeps a claimed code five minutes after its claim, even long expired" do
    code = issue(ttl: 1, now: System.os_time(:second) - 3600)
    hash = Secret.hash(code)
    :ok = CodeStore.claim(hash)

    for claimed <- [0, 299] do
      claimed_at(hash, System.os_time(:second) - claimed)
      assert CodeStore.prune() == :ok
      assert Repo.get(Code, hash)
    end

    claimed_at(hash, System.os_time(:second) - 301)
    assert CodeStore.prune() == :ok
    refute Repo.get(Code, hash)
  end

  test "a cut-off that names a session claim of its own but no session is EHOS's to take" do
    code = issue()
    {:ok, %{data: %{subject: subject}}} = CodeStore.read(Secret.hash(code))

    assert CodeStore.delete_unclaimed(subject: subject, sid_claim: "session") == {:ok, 1}
    assert CodeStore.read(Secret.hash(code)) == :error

    assert_raise ArgumentError, fn ->
      CodeStore.delete_unclaimed(sid: "a-session", sid_claim: "session")
    end
  end

  defp issue(opts \\ []) do
    {sid, opts} = Keyword.pop(opts, :sid, "sid-#{System.unique_integer([:positive])}")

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
          claims: %{"nonce" => "n", "sid" => sid}
        },
        opts
      )

    code
  end

  defp claimed_at(hash, at),
    do: Repo.update_all(from(c in Code, where: c.code_hash == ^hash), set: [claimed_at: at])

  defp redeem(code, verifier \\ @verifier) do
    AuthorizationCode.redeem(CodeStore, code, %{
      redirect_uri: "https://ledger.production.ehos.test/auth/ehos/callback",
      client_id: "ledger/production",
      code_verifier: verifier
    })
  end

  defp issue_refresh do
    RefreshToken.issue(RefreshStore, %{
      subject: Ecto.UUID.generate(),
      client_id: "ledger/production",
      scope: ["openid"],
      auth_time: System.os_time(:second),
      claims: %{"granted" => ["ledger/production"]}
    })
  end
end
