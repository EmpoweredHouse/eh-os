defmodule EhosWeb.SignInAuditTest do
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Repo

  @moduletag evidence: "FM-21"

  defp sign_ins, do: Repo.all(from e in Event, where: e.action == "session.sign_in")

  defp sign_in(conn, email, password) do
    post(conn, ~p"/people/log-in", %{"person" => %{"email" => email, "password" => password}})
  end

  test "a sign-in with a magic link is recorded, with its person", %{conn: conn} do
    person = person_fixture()
    {token, _hashed} = generate_person_magic_link_token(person)

    post(conn, ~p"/people/log-in", %{"person" => %{"token" => token}})

    assert [%Event{outcome: :allowed, actor_id: id, details: %{"method" => "magic_link"}}] =
             sign_ins()

    assert id == person.id
  end

  test "a password refused names the person whose address it was, and keeps no address",
       %{conn: conn} do
    person = person_fixture() |> set_password()

    sign_in(conn, person.email, "wrong password!")
    sign_in(conn, "nobody@example.com", "wrong password!")

    [known, unknown] = Enum.sort_by(sign_ins(), &is_nil(&1.subject_id))

    assert {known.outcome, known.reason, known.subject_id} ==
             {:refused, "invalid_credentials", person.id}

    assert {unknown.reason, unknown.subject_id} == {"invalid_credentials", nil}
    refute inspect(unknown.details) =~ "nobody@example.com"
  end

  test "a disabled person's password is refused as disabled", %{conn: conn} do
    administrator = person_fixture()
    Ehos.AuthorityFixtures.bind_role(administrator, "ehos.administrator")
    person = person_fixture() |> set_password()
    {:ok, _} = Accounts.disable_person(Scope.for_person(administrator), person)

    sign_in(conn, person.email, valid_person_password())

    assert [%Event{reason: "disabled", subject_id: subject}] = sign_ins()
    assert subject == person.id
  end

  test "an invalid link is refused, and says nothing of whose it was", %{conn: conn} do
    post(conn, ~p"/people/log-in", %{"person" => %{"token" => "not-a-token"}})

    assert [%Event{outcome: :refused, reason: "invalid_link", subject_id: nil}] = sign_ins()
  end
end
