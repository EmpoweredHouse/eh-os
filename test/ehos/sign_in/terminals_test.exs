defmodule Ehos.SignIn.TerminalsTest do
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Attesto.Secret
  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.SignIn.{RefreshStore, Terminals}

  @moduletag evidence: "D-89"

  defp sign_in(person, opts \\ []), do: terminal_sign_in_fixture(person, opts)

  defp live?(issued),
    do: match?({:ok, %{consumed: false}}, RefreshStore.get(Secret.hash(issued.token)))

  defp revocations do
    Repo.all(from e in Event, where: e.action == "sign_in.revoke", order_by: e.occurred_at)
  end

  # A terminal's code for `person`, not yet exchanged.
  defp unexchanged_code(person) do
    hash = "code-#{System.unique_integer([:positive])}"

    Repo.insert!(%Ehos.SignInSessions.Code{
      code_hash: hash,
      data: %{"client_id" => "ehosctl", "subject" => person.id},
      expires_at: System.os_time(:second) + 60
    })

    hash
  end

  setup do
    grace = person_fixture()
    %{grace: grace, scope: Scope.for_person(grace)}
  end

  test "a person sees their terminal sign-ins, with when each ends", %{grace: grace, scope: scope} do
    sign_in(grace, ago: 6 * 86_400)

    assert [terminal] = Terminals.list(scope, grace.id)
    # Six days into seven: it ends a day after it was made plus seven, before its idle limit.
    assert_in_delta DateTime.to_unix(terminal.ends_at), System.os_time(:second) + 86_400, 5
    assert DateTime.compare(terminal.signed_in_at, terminal.last_used_at) == :lt
  end

  test "a terminal past its limit has ended, though its token has not expired: not listed, and not signed out again",
       %{grace: grace, scope: scope} do
    # A terminal's sign-in lasts seven days from when it was made.
    past = sign_in(grace, ago: 8 * 86_400, ttl: 86_400)

    assert Terminals.list(scope, grace.id) == []
    assert Terminals.revoke(scope, grace.id, past.family_id) == {:error, :not_found}
    assert revocations() == []
  end

  test "a workload's sign-ins are not terminals", %{grace: grace, scope: scope} do
    sign_in(grace, client_id: "ledger/production")
    assert Terminals.list(scope, grace.id) == []
  end

  test "a person signs one of their terminals out, recorded", %{grace: grace, scope: scope} do
    kept = sign_in(grace)
    ended = sign_in(grace)

    assert Terminals.revoke(scope, grace.id, ended.family_id) == :ok

    refute live?(ended)
    assert live?(kept)
    assert [%Event{outcome: :allowed, subject_id: subject, details: details}] = revocations()
    assert subject == grace.id
    assert details["how"] == "terminals"
  end

  test "a sign-in that is not theirs is not found", %{grace: grace, scope: scope} do
    other = person_fixture()
    theirs = sign_in(other)

    assert Terminals.revoke(scope, grace.id, theirs.family_id) == {:error, :not_found}
    assert live?(theirs)
    # Nothing was decided about anyone, so nothing fills the record.
    assert revocations() == []
  end

  test "signing out a person with no terminal cuts off their codes, and is recorded",
       %{grace: grace} do
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")
    hash = unexchanged_code(grace)

    assert Terminals.revoke_all(Scope.for_person(manager), grace.id) == {:ok, 0}
    refute Repo.get(Ehos.SignInSessions.Code, hash)
    assert [%Event{outcome: :allowed, details: %{"count" => 0}}] = revocations()
  end

  test "someone else sees nothing and revokes nothing, and the refusal is recorded",
       %{grace: grace} do
    issued = sign_in(grace)
    stranger = Scope.for_person(person_fixture())

    assert Terminals.list(stranger, grace.id) == []
    assert Terminals.revoke(stranger, grace.id, issued.family_id) == {:error, :forbidden}
    assert Terminals.revoke_all(stranger, grace.id) == {:error, :forbidden}

    assert live?(issued)
    assert [%Event{outcome: :refused}, %Event{outcome: :refused}] = revocations()
  end

  test "an expired token, or a family whose only token is consumed, is no terminal",
       %{grace: grace, scope: scope} do
    expired = sign_in(grace)
    rotated = sign_in(grace)
    kept = sign_in(grace)

    Repo.update_all(
      from(t in Ehos.SignInSessions.RefreshToken, where: t.family_id == ^expired.family_id),
      set: [expires_at: System.os_time(:second) - 1]
    )

    # Rotated, then its child removed: the family's one token left is consumed.
    {:ok, child} =
      Attesto.RefreshToken.rotate(RefreshStore, rotated.token,
        client_id: "ehosctl",
        ttl: 3600,
        rotation_grace_seconds: 0
      )

    Repo.delete!(Repo.get!(Ehos.SignInSessions.RefreshToken, Secret.hash(child.token)))

    assert [%{id: id}] = Terminals.list(scope, grace.id)
    assert id == kept.family_id
  end

  test "a disabled person, and a disabled manager, revoke nothing", %{grace: grace} do
    issued = sign_in(grace)
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")

    for person <- [grace, manager] do
      disabled = %{person | disabled_at: DateTime.utc_now(:second)}
      assert Terminals.revoke_all(Scope.for_person(disabled), grace.id) == {:error, :forbidden}
    end

    assert live?(issued)
  end

  test "signing a person's terminals out cuts off their codes not yet exchanged", %{grace: grace} do
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")
    sign_in(grace)

    hash = unexchanged_code(grace)

    assert {:ok, _count} = Terminals.revoke_all(Scope.for_person(manager), grace.id)
    refute Repo.get(Ehos.SignInSessions.Code, hash)
    # And marks when, so a code being redeemed meanwhile is refused at its exchange.
    assert %{terminals_signed_out_at: %DateTime{}} = Repo.reload!(grace)
  end

  test "signing every terminal of a person out is a people manager's, even of oneself",
       %{grace: grace, scope: scope} do
    issued = sign_in(grace)

    assert Terminals.revoke_all(scope, grace.id) == {:error, :forbidden}
    assert live?(issued)
    assert [%Event{outcome: :refused, capability: "ehos.people.manage"}] = revocations()
  end

  # Ecto.UUID.cast/1 takes a UUID's 16 bytes too, which a path can carry when they are UTF-8.
  test "a person named by their id's 16 bytes is recorded by their id as text", %{grace: grace} do
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")
    sign_in(grace)

    assert Terminals.revoke_all(Scope.for_person(manager), Ecto.UUID.dump!(grace.id)) == {:ok, 1}
    assert [%Event{outcome: :allowed, subject_id: subject}] = revocations()
    assert subject == grace.id
  end

  test "no such person is not found" do
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")

    for id <- [Ecto.UUID.generate(), "not-a-uuid"] do
      assert Terminals.revoke_all(Scope.for_person(manager), id) == {:error, :not_found}
    end
  end

  test "a people manager signs every terminal of a person out", %{grace: grace} do
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")
    first = sign_in(grace)
    second = sign_in(grace)

    assert [_, _] = Terminals.list(Scope.for_person(manager), grace.id)
    assert Terminals.revoke_all(Scope.for_person(manager), grace.id) == {:ok, 2}

    refute live?(first) or live?(second)

    assert [%Event{outcome: :allowed, capability: "ehos.people.manage", details: details}] =
             revocations()

    assert details["count"] == 2
    assert Enum.sort(details["families"]) == Enum.sort([first.family_id, second.family_id])
  end

  @tag evidence: "D-214"
  test "a people manager's signing-out ends and records the MCP Inspector's sign-ins too",
       %{grace: grace} do
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")
    terminal = sign_in(grace)
    inspector = sign_in(grace, client_id: "mcp-inspector")

    assert [_] = Terminals.list(Scope.for_person(manager), grace.id)
    assert Terminals.revoke_all(Scope.for_person(manager), grace.id) == {:ok, 2}

    refute live?(terminal) or live?(inspector)
    assert [%Event{details: details}] = revocations()
    assert details["families"] == [terminal.family_id]
    assert details["mcp_inspector_families"] == [inspector.family_id]
    assert details["count"] == 2
  end
end
