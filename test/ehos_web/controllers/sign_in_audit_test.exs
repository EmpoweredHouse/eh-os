defmodule EhosWeb.SignInAuditTest do
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Repo

  @moduletag evidence: "FM-21"

  defp sign_ins, do: Repo.all(from e in Event, where: e.action == "session.sign_in")

  defp link_requests, do: Repo.all(from e in Event, where: e.action == "session.link_request")

  defp ask_for_link(conn, email) do
    {:ok, lv, _html} = live(conn, ~p"/people/log-in")
    lv |> form("#login_form_magic", person: %{email: email}) |> render_submit()
  end

  defp disable(person) do
    administrator = person_fixture()
    Ehos.AuthorityFixtures.bind_role(administrator, "ehos.administrator")
    {:ok, _} = Accounts.disable_person(Scope.for_person(administrator), person)
  end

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

  test "a password sign-in with a field missing or not a string is refused and recorded",
       %{conn: conn} do
    for person <- [
          %{"email" => %{"x" => "1"}, "password" => "wrong password!"},
          %{"email" => "nobody@example.com", "password" => ["x"]},
          %{"email" => "nobody@example.com"},
          "x"
        ] do
      conn = post(conn, ~p"/people/log-in", %{"person" => person})
      assert redirected_to(conn) == ~p"/people/log-in"
    end

    assert [_, _, _, _] = rows = sign_ins()

    for row <- rows do
      assert {row.outcome, row.reason, row.subject_id} ==
               {:refused, "invalid_credentials", nil}
    end
  end

  test "a password sign-in whose password is not a string still names the person", %{conn: conn} do
    person = person_fixture()
    disable(person)

    post(conn, ~p"/people/log-in", %{"person" => %{"email" => person.email, "password" => ["x"]}})

    assert [%Event{outcome: :refused, reason: "disabled", subject_id: subject}] = sign_ins()
    assert subject == person.id
  end

  test "a disabled person's password is refused as disabled", %{conn: conn} do
    person = person_fixture() |> set_password()
    disable(person)

    sign_in(conn, person.email, valid_person_password())

    assert [%Event{reason: "disabled", subject_id: subject}] = sign_ins()
    assert subject == person.id
  end

  test "an invalid link is refused, and says nothing of whose it was", %{conn: conn} do
    post(conn, ~p"/people/log-in", %{"person" => %{"token" => "not-a-token"}})

    assert [%Event{outcome: :refused, reason: "invalid_link", subject_id: nil}] = sign_ins()
  end

  test "a posted link that is not even Base64, or not a string, is refused and recorded",
       %{conn: conn} do
    for token <- ["!!!", %{"x" => "1"}] do
      conn = post(conn, ~p"/people/log-in", %{"person" => %{"token" => token}})
      assert redirected_to(conn) == ~p"/people/log-in"
    end

    assert [_, _] = rows = sign_ins()

    for row <- rows,
        do: assert({row.outcome, row.reason, row.subject_id} == {:refused, "invalid_link", nil})
  end

  test "a link opened after it was used is refused, and says nothing of whose it was",
       %{conn: conn} do
    person = person_fixture()
    {token, _hashed} = generate_person_magic_link_token(person)
    post(conn, ~p"/people/log-in", %{"person" => %{"token" => token}})

    assert {:error, {:live_redirect, %{to: "/people/log-in"}}} =
             live(build_conn(), ~p"/people/log-in/#{token}")

    assert [%Event{outcome: :allowed}, %Event{outcome: :refused} = refused] =
             Enum.sort_by(sign_ins(), &(&1.outcome == :refused))

    assert {refused.reason, refused.subject_id, refused.details} ==
             {"invalid_link", nil, %{"method" => "magic_link"}}
  end

  test "an expired link names the person it was sent to, opened or posted", %{conn: conn} do
    person = person_fixture()
    {token, hashed} = generate_person_magic_link_token(person)
    offset_person_token(hashed, -1, :day)

    assert {:error, {:live_redirect, _}} = live(conn, ~p"/people/log-in/#{token}")
    post(build_conn(), ~p"/people/log-in", %{"person" => %{"token" => token}})

    assert [opened, posted] = sign_ins()

    for row <- [opened, posted] do
      assert {row.outcome, row.reason, row.actor_id, row.subject_id} ==
               {:refused, "invalid_link", nil, person.id}
    end
  end

  describe "asking for a sign-in link" do
    test "is recorded, naming the person it is mailed to", %{conn: conn} do
      person = person_fixture()

      ask_for_link(conn, person.email)

      assert [%Event{outcome: :allowed, actor_id: nil, subject_id: subject}] = link_requests()
      assert subject == person.id
    end

    test "is refused for a disabled person, naming them", %{conn: conn} do
      person = person_fixture()
      disable(person)

      ask_for_link(conn, person.email)

      assert [%Event{outcome: :refused, reason: "disabled", subject_id: subject}] =
               link_requests()

      assert subject == person.id
    end

    test "is refused for an address that is nobody's, and keeps no address", %{conn: conn} do
      ask_for_link(conn, "nobody@example.com")

      assert [%Event{outcome: :refused, reason: "unknown_email", subject_id: nil} = row] =
               link_requests()

      refute inspect(row) =~ "nobody@example.com"
    end

    test "with no address, or one that is not a string, is refused as nobody's",
         %{conn: conn} do
      for params <- [%{"person" => %{"email" => %{"x" => "1"}}}, %{"person" => "x"}, %{}] do
        {:ok, lv, _html} = live(conn, ~p"/people/log-in")

        # Answered as any address is, which the page does not say is anyone's.
        assert {:error, {:live_redirect, %{to: "/people/log-in"}}} =
                 render_hook(lv, "submit_magic", params)
      end

      assert [_, _, _] = rows = link_requests()

      for row <- rows,
          do:
            assert({row.outcome, row.reason, row.subject_id} == {:refused, "unknown_email", nil})
    end

    # A form value %00 decodes to a NUL, which PostgreSQL refuses in a query's parameter.
    test "with an address PostgreSQL cannot hold, is refused as nobody's", %{conn: conn} do
      for email <- ["a\0b@example.com", "a" <> <<0xFF>> <> "@example.com"] do
        {:ok, lv, _html} = live(conn, ~p"/people/log-in")

        assert {:error, {:live_redirect, %{to: "/people/log-in"}}} =
                 render_hook(lv, "submit_magic", %{"person" => %{"email" => email}})
      end

      assert [_, _] = rows = link_requests()

      for row <- rows,
          do:
            assert({row.outcome, row.reason, row.subject_id} == {:refused, "unknown_email", nil})
    end
  end

  test "a password sign-in with an address PostgreSQL cannot hold is refused and recorded",
       %{conn: conn} do
    body = "person[email]=a%00b%40example.com&person[password]=wrong+password%21"

    conn =
      conn
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> post(~p"/people/log-in", body)

    assert redirected_to(conn) == ~p"/people/log-in"
    sign_in(build_conn(), "a" <> <<0xFF>> <> "@example.com", "wrong password!")

    assert [_, _] = rows = sign_ins()

    for row <- rows,
        do:
          assert(
            {row.outcome, row.reason, row.subject_id} == {:refused, "invalid_credentials", nil}
          )
  end
end
