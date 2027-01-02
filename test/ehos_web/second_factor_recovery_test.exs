defmodule EhosWeb.SecondFactorRecoveryTest do
  # D-257: after a lost phone. A people manager removes the person's second factors, and the old
  # password alone then opens nothing, with mail and without it: the person sets a new password
  # first. Without mail, the people manager's code gives the new password and the first phone, and
  # the console tells the person of the change at their next sign-in. Only an administrator of the
  # platform manages people today, so a people manager who is not one gives a code here by a row
  # the test writes, as a role that grants people management without the platform would.
  use EhosWeb.ConnCase, async: true

  import EhosWeb.PlainPage
  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.SecondFactorFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.{Factors, MailboxCode, PersonToken, Scope, SecondFactor}
  alias Ehos.Audit.Event
  alias Ehos.Repo

  @moduletag evidence: "D-257"

  @new %{"password" => "a new password!", "password_confirmation" => "a new password!"}

  setup do
    person = person_fixture() |> set_password()
    %{secret: secret} = second_factor_fixture(person)
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")
    %{person: person, secret: secret, manager: Scope.for_person(manager)}
  end

  describe "a people manager's removal, where EHOS sends mail" do
    test "ends the person's sessions, mails them, and records how many factors it removed", c do
      session = build_conn() |> log_in_person(c.person) |> get_session(:person_token)

      assert {:ok, [%PersonToken{}]} = Accounts.remove_second_factors(c.manager, c.person)

      refute Accounts.get_person_by_session_token(session)
      refute SecondFactor.has_second_factor?(c.person)
      assert_received {:email, %Swoosh.Email{subject: "Your 2FA was reset" <> _}}

      assert [%Event{outcome: :allowed, details: %{"removed" => 1}}] =
               events(c.person, "person.second_factors_remove")
    end

    test "leaves the old password opening nothing: no session, no question", c do
      {:ok, _ended} = Accounts.remove_second_factors(c.manager, c.person)

      refused = post_password(c.person, valid_person_password())

      assert redirected_to(refused) == ~p"/people/log-in"
      refute get_session(refused, :person_token)
      refute get_session(refused, :second_factor)

      assert Phoenix.Flash.get(refused.assigns.flash, :error) =~
               "Someone reset the sign-in of your account"

      assert Phoenix.Flash.get(refused.assigns.flash, :error) =~ "Set a new password first"
    end

    test "leaves a sign-in link opening nothing, until a reset link sets a new password", c do
      {:ok, _ended} = Accounts.remove_second_factors(c.manager, c.person)
      {token, _hashed} = generate_person_magic_link_token(c.person)

      refused = post(build_conn(), ~p"/people/log-in", %{"person" => %{"token" => token}})
      refute get_session(refused, :person_token)

      signed_in = post_link(reset_token(c.person), "reset", @new)
      assert factors(signed_in) == {:mailbox, nil}

      assert c.person |> post_password("a new password!") |> get_session(:person_token)
    end
  end

  describe "a people manager's removal, where EHOS sends no mail" do
    setup do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      :ok
    end

    test "asks for the people manager's code and a new password after the old password", c do
      {:ok, _ended} = Accounts.remove_second_factors(c.manager, c.person)

      asked = post_password(c.person, valid_person_password())
      assert redirected_to(asked) == ~p"/people/second-factor"
      refute get_session(asked, :person_token)

      lv = asked |> recycle() |> open_page(~p"/people/second-factor")
      assert on_page?(lv, "#second-factor-removed")
      assert on_page?(lv, "#second_factor_form input[name='person[code]']")
      assert on_page?(lv, "#second_factor_form input[name='person[password]']")
    end

    test "refuses a code from a people manager who is not an administrator of the platform, to one",
         c do
      {:ok, _ended} = Accounts.remove_second_factors(c.manager, c.person)
      manager = person_fixture()
      now = DateTime.utc_now(:second)
      {code, row} = MailboxCode.build(c.person, :second_factor, manager.id, now)
      Repo.insert!(row)
      bind_role(c.person, "ehos.administrator")

      asked = post_password(c.person, valid_person_password())

      refute asked |> answer(code, @new) |> get_session(:person_token)
      assert Accounts.get_person_by_email_and_password(c.person.email, valid_person_password())

      assert [%Event{outcome: :refused, reason: "platform_administrator"}] =
               events(c.person, "session.sign_in")
    end

    test "starts no session for a code without a new password, or a wrong code", c do
      {:ok, _ended} = Accounts.remove_second_factors(c.manager, c.person)
      {:ok, {code, _at}} = Accounts.give_mailbox_code(c.manager, c.person, :second_factor)
      asked = post_password(c.person, valid_person_password())

      refute asked |> answer(code) |> get_session(:person_token)
      refute asked |> answer("WRONGCODE1", @new) |> get_session(:person_token)

      assert Accounts.get_person_by_email_and_password(c.person.email, valid_person_password())
    end

    test "with the code and a new password, signs in, and the same code adds the first phone",
         c do
      {:ok, _ended} = Accounts.remove_second_factors(c.manager, c.person)
      {:ok, {code, _at}} = Accounts.give_mailbox_code(c.manager, c.person, :second_factor)

      signed_in = c.person |> post_password(valid_person_password()) |> answer(code, @new)

      assert factors(signed_in) == {:password, nil}
      refute Accounts.get_person_by_email_and_password(c.person.email, valid_person_password())

      token = get_session(signed_in, :person_token)
      {person, _at} = Accounts.get_person_by_session_token(token)
      secret = SecondFactor.new_app_secret()

      assert {:ok, %{recovery_codes: [_ | _]}} =
               Accounts.add_own_phone(
                 Scope.for_person(person),
                 {secret, "New phone", app_code(secret)},
                 {:code, code},
                 token
               )
    end

    test "tells the person of the removal once, at their next sign-in", c do
      {:ok, _ended} = Accounts.remove_second_factors(c.manager, c.person)
      {:ok, {code, _at}} = Accounts.give_mailbox_code(c.manager, c.person, :second_factor)

      signed_in = c.person |> post_password(valid_person_password()) |> answer(code, @new)

      told = Phoenix.Flash.get(signed_in.assigns.flash, :error)
      assert told =~ "a person who manages people reset your 2FA"
      # The person set a new password a moment ago, so the console does not ask for another.
      assert told =~ "If you did not ask for it, tell a person who manages people."

      again = post_password(c.person, "a new password!")
      assert get_session(again, :person_token)
      refute Phoenix.Flash.get(again.assigns.flash, :error)
    end
  end

  # Without mail, a change made as the person waits for their next sign-in too, and asks them for a
  # new password if it was not them.
  test "tells the person of a phone added as them, and asks for a new password if it was not them",
       c do
    Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
    SecondFactor.keep_notice!(c.person, :added)

    signed_in =
      c.person |> post_password(valid_person_password()) |> answer(app_code(c.secret))

    told = Phoenix.Flash.get(signed_in.assigns.flash, :error)
    assert told =~ "someone signed in as you added an authenticator app"
    assert told =~ "If it was not you, set a new password now"
  end

  # A passkey signs in alone, so a new password does not shut it out: it is removed first.
  test "tells the person of a passkey added as them, and asks them to remove it first", c do
    Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
    SecondFactor.keep_notice!(c.person, :passkey_added)

    signed_in =
      c.person |> post_password(valid_person_password()) |> answer(app_code(c.secret))

    told = Phoenix.Flash.get(signed_in.assigns.flash, :error)
    assert told =~ "someone signed in as you added a passkey"
    assert told =~ "Remove the passkey that you do not know"
    refute told =~ "set a new password now"
  end

  describe "an administrator of the platform" do
    test "has their second factors removed only by another one, never by themselves", c do
      bind_role(c.person, "ehos.administrator")

      assert Accounts.remove_second_factors(Scope.for_person(c.person), c.person) ==
               {:error, :self}

      assert {:ok, _ended} = Accounts.remove_second_factors(c.manager, c.person)
    end

    test "is refused by a reader of the people, before anything is read", c do
      reader = person_fixture()
      bind_role(reader, "ehos.people_reader")

      assert Accounts.remove_second_factors(Scope.for_person(reader), c.person) ==
               {:error, :forbidden}

      assert SecondFactor.has_second_factor?(c.person)

      assert [%Event{outcome: :refused, reason: "forbidden"}] =
               events(c.person, "person.second_factors_remove")
    end
  end

  defp post_password(person, password) do
    post(build_conn(), ~p"/people/log-in", %{
      "person" => %{"email" => person.email, "password" => password}
    })
  end

  defp answer(conn, code, fields \\ %{}) do
    conn
    |> recycle()
    |> post(~p"/people/log-in", %{
      "_action" => "second_factor",
      "person" => Map.merge(fields, %{"code" => code, "attempt" => attempt(conn)})
    })
  end

  # The attempt that the question's page posts, from the session that `conn` was answered with.
  defp attempt(conn), do: conn.private[:plug_session]["second_factor"]["attempt"]

  defp post_link(token, action, fields) do
    post(build_conn(), ~p"/people/log-in", %{
      "_action" => action,
      "person" => Map.put(fields, "token", token)
    })
  end

  defp reset_token(person) do
    {token, row} = PersonToken.build_email_token(person, "reset")
    Repo.insert!(row)
    token
  end

  defp factors(conn) do
    token = get_session(conn, :person_token)
    assert is_binary(token), "no session started"
    row = Repo.get_by!(PersonToken, token: token, context: "session")
    %Factors{first: first, second: second} = PersonToken.factors(row)
    {first, second}
  end

  defp events(person, action) do
    Repo.all(
      from e in Event,
        where: e.action == ^action and e.subject_id == ^person.id,
        order_by: [asc: e.occurred_at, asc: e.id]
    )
  end
end
