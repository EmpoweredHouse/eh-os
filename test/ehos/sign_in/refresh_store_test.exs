defmodule Ehos.SignIn.RefreshStoreTest do
  use Ehos.DataCase, async: true

  alias Attesto.RefreshToken
  alias Attesto.Secret
  alias Ehos.SignIn.RefreshStore
  alias Ehos.SignInSessions.RevokedFamily

  @moduletag evidence: "D-64"

  defp issue(opts \\ []) do
    {client_id, opts} = Keyword.pop(opts, :client_id, "ledger/production")

    {:ok, issued} =
      RefreshToken.issue(
        RefreshStore,
        %{
          subject: Ecto.UUID.generate(),
          client_id: client_id,
          scope: ["openid"],
          auth_time: System.os_time(:second),
          claims: %{"granted" => ["ledger/production"]}
        },
        opts
      )

    issued
  end

  defp rotate(token, opts \\ []),
    do:
      RefreshToken.rotate(
        RefreshStore,
        token,
        Keyword.merge([client_id: "ledger/production", rotation_grace_seconds: 0], opts)
      )

  test "a token rotates into its successor, and keeps its grant exactly" do
    issued = issue()

    assert {:ok, rotated} = rotate(issued.token)
    assert rotated.family_id == issued.family_id and rotated.generation == 1
    assert rotated.context.claims == %{"granted" => ["ledger/production"]}
    assert {:ok, %{consumed: true}} = RefreshStore.get(Secret.hash(issued.token))
  end

  test "a rotation inside a transaction that rolls back is undone" do
    issued = issue()

    assert Repo.transact(fn ->
             {:ok, _rotated} = rotate(issued.token)
             {:error, :undone}
           end) == {:error, :undone}

    assert {:ok, _rotated} = rotate(issued.token)
  end

  test "a token rotated before revokes its family when presented again, and the family stays revoked" do
    issued = issue()
    {:ok, rotated} = rotate(issued.token)

    assert rotate(issued.token) == {:error, :reuse_detected}

    # Revoking the family deletes its rows (Ehos.SignInSessions.revoke_family/1): the child is unknown.
    assert rotate(rotated.token) == {:error, :invalid_grant}
    assert Repo.get(RevokedFamily, issued.family_id)

    assert RefreshStore.insert(%{
             token_hash: "h",
             family_id: issued.family_id,
             generation: 9,
             data: %{},
             expires_at: 0,
             consumed: false
           }) == {:error, :family_revoked}
  end

  test "a generation already taken in the family revokes it for good" do
    issued = issue()

    Repo.insert!(%Ehos.SignInSessions.RefreshToken{
      token_hash: "another",
      family_id: issued.family_id,
      generation: 1,
      data: %{},
      expires_at: System.os_time(:second) + 60
    })

    assert rotate(issued.token) == {:error, :grant_revoked}
    assert Repo.get(RevokedFamily, issued.family_id)
  end

  test "a token for another client is refused, and kept" do
    issued = issue()

    assert rotate(issued.token, client_id: "elsewhere/production") == {:error, :client_mismatch}
    assert {:ok, _rotated} = rotate(issued.token)
  end

  test "pruning removes the rows of tokens expired more than twelve hours ago" do
    old = issue(ttl: 1, now: System.os_time(:second) - 13 * 3600)
    recent = issue(ttl: 1, now: System.os_time(:second) - 2 * 3600)

    assert RefreshStore.prune() == :ok
    assert RefreshStore.get(Secret.hash(old.token)) == :error
    assert {:ok, _entry} = RefreshStore.get(Secret.hash(recent.token))
  end

  # D-89: the terminal's sign-in lives seven days, so its rows are kept that long past expiry.
  test "pruning keeps the terminal's rows for seven days past their expiry" do
    now = System.os_time(:second)
    kept = issue(ttl: 1, now: now - 6 * 24 * 3600, client_id: "ehosctl")
    old = issue(ttl: 1, now: now - 8 * 24 * 3600, client_id: "ehosctl")

    assert RefreshStore.prune() == :ok
    assert {:ok, _entry} = RefreshStore.get(Secret.hash(kept.token))
    assert RefreshStore.get(Secret.hash(old.token)) == :error
  end
end
