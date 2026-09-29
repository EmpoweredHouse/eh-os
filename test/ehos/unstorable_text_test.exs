defmodule Ehos.UnstorableTextTest do
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Agents
  alias Ehos.Audit.Event
  alias Ehos.Text

  # D-39: PostgreSQL refuses a NUL and bytes that are not UTF-8 in text, jsonb and query
  # parameters. Sent by a form or an event, either would end the decision with an error before its
  # refusal is recorded.
  @moduletag evidence: "FM-21"

  @unstorable ["a\0b", "a" <> <<0xFF>> <> "b"]

  defp rows(action), do: Repo.all(from e in Event, where: e.action == ^action)

  # What was sent is kept escaped, so the row can still say what it was.
  defp escaped, do: @unstorable |> Enum.map(&inspect/1) |> Enum.sort()

  defp administrator do
    person = person_fixture()
    Ehos.AuthorityFixtures.bind_role(person, "ehos.administrator")
    Scope.for_person(person)
  end

  test "text is storable when it is UTF-8 without a NUL" do
    assert Text.storable?("month-closer ✓")
    refute Text.storable?("a\0b")
    refute Text.storable?(<<0xFF>>)
    refute Text.storable?(%{"x" => "1"})
  end

  test "an agent's name that PostgreSQL cannot hold is refused and recorded" do
    scope = Scope.for_person(person_fixture())

    for name <- @unstorable do
      assert {:error, changeset} = Agents.create_agent(scope, name)
      assert %{name: ["must be UTF-8 text without a NUL character"]} = errors_on(changeset)
    end

    assert [_, _] = refusals = rows("agent.create")

    for row <- refusals,
        do:
          assert(
            {row.outcome, row.reason, row.details["invalid"]} == {:refused, "invalid", ["name"]}
          )

    assert refusals |> Enum.map(& &1.details["name"]) |> Enum.sort() == escaped()
  end

  test "a refusal whose details carry text PostgreSQL cannot hold is recorded, escaped" do
    scope = administrator()
    principal = person_fixture()

    for role <- @unstorable do
      assert {:error, _reason} = Ehos.RoleBindings.bind(scope, principal.id, role, :platform)
    end

    assert [_, _] = refusals = rows("role_binding.bind")
    assert Enum.all?(refusals, &(&1.outcome == :refused))
    assert refusals |> Enum.map(& &1.details["role"]) |> Enum.sort() == escaped()
  end

  test "an invitation to an address PostgreSQL cannot hold is refused and recorded" do
    scope = administrator()

    for local <- @unstorable do
      assert {:error, changeset} = Accounts.invite_person(scope, local <> "@example.com", & &1)
      assert "must be UTF-8 text without a NUL character" in errors_on(changeset).email
    end

    assert [_, _] = invitations = rows("person.invite")

    for row <- invitations,
        do:
          assert(
            {row.outcome, row.reason, row.details["invalid"]} == {:refused, "invalid", ["email"]}
          )
  end

  test "a sign-in link asked for an address PostgreSQL cannot hold is refused as nobody's" do
    for local <- @unstorable do
      assert Accounts.request_login_link(nil, local <> "@example.com", & &1) ==
               {:error, :unknown_email}
    end

    assert [_, _] = requests = rows("session.link_request")

    for row <- requests,
        do: assert({row.outcome, row.reason, row.subject_id} == {:refused, "unknown_email", nil})
  end

  test "an address PostgreSQL cannot hold is nobody's, with or without a password" do
    for local <- @unstorable do
      email = local <> "@example.com"
      assert Accounts.get_person_by_email(email) == nil
      assert Accounts.get_person_by_email_and_password(email, valid_person_password()) == nil
    end
  end

  test "an address change to one PostgreSQL cannot hold is refused and recorded" do
    person = person_fixture()

    for local <- @unstorable do
      assert {:error, changeset} =
               Accounts.request_email_change(
                 Scope.for_person(person),
                 %{email: local <> "@example.com"},
                 & &1
               )

      assert "must be UTF-8 text without a NUL character" in errors_on(changeset).email
    end

    assert [_, _] = requests = rows("person.email_change_request")

    for row <- requests,
        do: assert({row.outcome, row.reason, row.subject_id} == {:refused, "invalid", person.id})
  end

  # bcrypt stops at a NUL: "\0" and twelve characters would be the empty password.
  test "a password holding a NUL is refused, and never hashed" do
    person = person_fixture()

    assert Bcrypt.verify_pass("\0zzzzzzzzzzzz", Bcrypt.hash_pwd_salt("\0aaaaaaaaaaaa"))

    for password <- ["\0" <> valid_person_password(), valid_person_password() <> "\0"] do
      assert {:error, changeset} =
               Accounts.update_person_password(Scope.for_person(person), %{password: password})

      assert "must be UTF-8 text without a NUL character" in errors_on(changeset).password
    end

    assert Repo.reload!(person).hashed_password == person.hashed_password
  end
end
