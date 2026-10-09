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

  test "a workload's sign-ins are not terminals", %{grace: grace, scope: scope} do
    sign_in(grace, client_id: "ledger/production")
    assert Terminals.list(scope, grace.id) == []
  end

  test "a person signs one of their terminals out, recorded", %{grace: grace, scope: scope} do
    kept = sign_in(grace)
    ended = sign_in(grace)

    assert :ok = Terminals.revoke(scope, grace.id, ended.family_id)

    refute live?(ended)
    assert live?(kept)
    assert [%Event{outcome: :allowed, subject_id: subject, details: details}] = revocations()
    assert subject == grace.id
    assert details["how"] == "console"
  end

  test "a sign-in that is not theirs is not found", %{grace: grace, scope: scope} do
    other = person_fixture()
    theirs = sign_in(other)

    assert {:error, :not_found} = Terminals.revoke(scope, grace.id, theirs.family_id)
    assert live?(theirs)
    # Nothing was decided about anyone, so nothing fills the record.
    assert revocations() == []
  end

  test "signing out a person with no terminal records nothing", %{grace: grace} do
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")

    assert :ok = Terminals.revoke_all(Scope.for_person(manager), grace.id)
    assert revocations() == []
  end

  test "someone else sees nothing and revokes nothing, and the refusal is recorded",
       %{grace: grace} do
    issued = sign_in(grace)
    stranger = Scope.for_person(person_fixture())

    assert Terminals.list(stranger, grace.id) == []
    assert {:error, :forbidden} = Terminals.revoke(stranger, grace.id, issued.family_id)
    assert {:error, :forbidden} = Terminals.revoke_all(stranger, grace.id)

    assert live?(issued)
    assert [%Event{outcome: :refused}, %Event{outcome: :refused}] = revocations()
  end

  test "a consumed or expired token is no terminal", %{grace: grace, scope: scope} do
    sign_in(grace, ttl: 1)
    rotated = sign_in(grace)

    {:ok, _} =
      Attesto.RefreshToken.rotate(RefreshStore, rotated.token,
        client_id: "ehosctl",
        ttl: 3600,
        rotation_grace_seconds: 0
      )

    Process.sleep(1100)
    # The rotated family is listed once, by its live token; the expired one not at all.
    assert [%{id: id}] = Terminals.list(scope, grace.id)
    assert id == rotated.family_id
  end

  test "a disabled person, and a disabled manager, revoke nothing", %{grace: grace} do
    issued = sign_in(grace)
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")

    for person <- [grace, manager] do
      disabled = %{person | disabled_at: DateTime.utc_now(:second)}
      assert {:error, :forbidden} = Terminals.revoke_all(Scope.for_person(disabled), grace.id)
    end

    assert live?(issued)
  end

  test "signing a person's terminals out spends their codes not yet exchanged", %{grace: grace} do
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")
    sign_in(grace)

    hash = "code-#{System.unique_integer([:positive])}"

    Repo.insert!(%Ehos.SignIn.Code{
      code_hash: hash,
      data: %{"client_id" => "ehosctl", "subject" => grace.id},
      expires_at: System.os_time(:second) + 60
    })

    assert :ok = Terminals.revoke_all(Scope.for_person(manager), grace.id)
    assert %{data: nil} = Repo.get!(Ehos.SignIn.Code, hash)
  end

  test "no such person is not found, and nothing is recorded" do
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")

    for id <- [Ecto.UUID.generate(), "not-a-uuid"] do
      assert {:error, :not_found} = Terminals.revoke_all(Scope.for_person(manager), id)
    end

    assert revocations() == []
  end

  test "a people manager signs every terminal of a person out", %{grace: grace} do
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")
    first = sign_in(grace)
    second = sign_in(grace)

    assert [_, _] = Terminals.list(Scope.for_person(manager), grace.id)
    assert :ok = Terminals.revoke_all(Scope.for_person(manager), grace.id)

    refute live?(first) or live?(second)

    assert [%Event{outcome: :allowed, capability: "ehos.people.manage", details: details}] =
             revocations()

    assert details["count"] == 2
    assert Enum.sort(details["families"]) == Enum.sort([first.family_id, second.family_id])
  end
end
