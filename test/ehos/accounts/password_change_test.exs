defmodule Ehos.Accounts.PasswordChangeTest do
  # #2965: a change of one's password in the settings asks for the current password, within the
  # limit of wrong passwords that the log-in page keeps, and EHOS mails the person after every
  # change of their password: in the settings, by a reset, by an invitation and at the question
  # after a password.
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, PersonToken, Scope}
  alias Ehos.Audit.Event

  @new %{"password" => "a new password!", "password_confirmation" => "a new password!"}

  describe "a change in the settings, for a person who has a password" do
    setup do
      %{person: person_fixture() |> set_password()}
    end

    test "with the current password, sets the new one and mails the person", c do
      attrs = Map.put(@new, "current_password", valid_person_password())

      assert {:ok, {_person, _ended}} =
               Accounts.update_person_password(Scope.for_person(c.person), attrs)

      assert Accounts.get_person_by_email_and_password(c.person.email, "a new password!")

      assert [%Event{outcome: :allowed}, %Event{outcome: :allowed}] =
               events("person.password_change", c.person)

      assert_password_mail(c.person.email)
    end

    test "without the current password, is refused on the form and changes nothing", c do
      assert {:error, changeset} =
               Accounts.update_person_password(Scope.for_person(c.person), @new)

      assert errors_on(changeset) == %{current_password: ["can't be blank"]}
      assert Accounts.get_person_by_email_and_password(c.person.email, valid_person_password())
      refute_received {:email, _mail}
    end

    test "with a wrong current password, is refused and recorded with no password", c do
      attrs = Map.put(@new, "current_password", "not the password")

      assert Accounts.update_person_password(Scope.for_person(c.person), attrs) ==
               {:error, :invalid_credentials}

      assert Accounts.get_person_by_email_and_password(c.person.email, valid_person_password())

      assert [%Event{reason: "invalid_credentials", details: details}] =
               refused("person.password_change", c.person)

      refute inspect(details) =~ "password!"
      refute inspect(details) =~ "not the password"
      refute_received {:email, _mail}
    end

    test "counts a wrong current password with the wrong passwords at the log-in page", c do
      for _attempt <- 1..9,
          do:
            {:error, :invalid_credentials} =
              Accounts.log_in_by_password(c.person.email, "no", nil)

      wrong = Map.put(@new, "current_password", "not the password")

      assert Accounts.update_person_password(Scope.for_person(c.person), wrong) ==
               {:error, :invalid_credentials}

      right = Map.put(@new, "current_password", valid_person_password())

      assert {:error, {:too_many_attempts, retry_after_ms}} =
               Accounts.update_person_password(Scope.for_person(c.person), right)

      assert retry_after_ms > 0
      assert Accounts.get_person_by_email_and_password(c.person.email, valid_person_password())

      assert "person.password_change"
             |> refused(c.person)
             |> Enum.map(& &1.reason)
             |> Enum.sort() == ["invalid_credentials", "too_many_attempts"]
    end

    test "gives back the attempt of a correct current password", c do
      for _attempt <- 1..9,
          do:
            {:error, :invalid_credentials} =
              Accounts.log_in_by_password(c.person.email, "no", nil)

      attrs = Map.put(@new, "current_password", valid_person_password())

      assert {:ok, {_person, _ended}} =
               Accounts.update_person_password(Scope.for_person(c.person), attrs)

      assert {:ok, _person} = Accounts.log_in_by_password(c.person.email, "a new password!", nil)
    end

    test "is refused when the password changed after the session read the person", c do
      scope = Scope.for_person(c.person)

      {:ok, _changed} =
        Accounts.update_person_password(
          scope,
          Map.put(@new, "current_password", valid_person_password())
        )

      again = %{
        "password" => "a third password",
        "password_confirmation" => "a third password",
        "current_password" => valid_person_password()
      }

      assert Accounts.update_person_password(scope, again) == {:error, :invalid_credentials}
      assert Accounts.get_person_by_email_and_password(c.person.email, "a new password!")
    end

    test "refuses a new password longer than 72 bytes before it counts an attempt", c do
      long = String.duplicate("ż", 37)

      for _attempt <- 1..10 do
        attrs = %{
          "current_password" => "not the password",
          "password" => long,
          "password_confirmation" => long
        }

        assert {:error, changeset} =
                 Accounts.update_person_password(Scope.for_person(c.person), attrs)

        assert errors_on(changeset).password == ["should be at most 72 byte(s)"]
      end

      assert {:ok, _person} =
               Accounts.log_in_by_password(c.person.email, valid_person_password(), nil)
    end

    # The attempt is given back after the check and before the transaction: a password set there
    # is one the check did not see, and the lock does.
    test "is refused when a password is set between the check and the change", c do
      meanwhile = Bcrypt.hash_pwd_salt("a password set meanwhile")

      Hammox.stub(Ehos.RateLimitMock, :give_back, fn key ->
        {1, _rows} =
          Repo.update_all(from(p in Person, where: p.id == ^c.person.id),
            set: [hashed_password: meanwhile]
          )

        Ehos.RateLimitImpl.give_back(key)
      end)

      attrs = Map.put(@new, "current_password", valid_person_password())

      assert Accounts.update_person_password(Scope.for_person(c.person), attrs) ==
               {:error, :invalid_credentials}

      assert Accounts.get_person_by_email_and_password(c.person.email, "a password set meanwhile")
      refute_received {:email, _mail}
    end

    test "counts a wrong current password against the client too", c do
      client = "client-#{System.unique_integer([:positive])}"

      for _attempt <- 1..30,
          do:
            {:error, :invalid_credentials} =
              Accounts.log_in_by_password(unique_person_email(), "no", client)

      attrs = Map.put(@new, "current_password", valid_person_password())

      assert {:error, {:too_many_attempts, _retry_after_ms}} =
               Accounts.update_person_password(Scope.for_person(c.person), attrs, client: client)

      assert {:ok, {_person, _ended}} =
               Accounts.update_person_password(Scope.for_person(c.person), attrs)
    end

    test "is made where the installation sends no mail, and mails nothing", c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      attrs = Map.put(@new, "current_password", valid_person_password())

      assert {:ok, {_person, _ended}} =
               Accounts.update_person_password(Scope.for_person(c.person), attrs)

      assert Accounts.get_person_by_email_and_password(c.person.email, "a new password!")
      refute_received {:email, _mail}
    end
  end

  describe "a change in the settings, for a person who has no password" do
    test "sets a first password without a current one, and mails the person" do
      person = person_fixture()

      assert {:ok, {_person, _ended}} =
               Accounts.update_person_password(Scope.for_person(person), @new)

      assert Accounts.get_person_by_email_and_password(person.email, "a new password!")
      assert_password_mail(person.email)
    end

    test "asks for the current password of a password set since the session read the person" do
      person = person_fixture()
      scope = Scope.for_person(person)
      _with_password = set_password(person)

      assert Accounts.update_person_password(scope, @new) == {:error, :invalid_credentials}
      assert Accounts.get_person_by_email_and_password(person.email, valid_person_password())
    end
  end

  describe "the forms" do
    test "of a reset link and an invitation ask for no current password" do
      person = person_fixture() |> set_password()

      assert Accounts.change_person_password(person, @new, hash_password: false).errors == []

      assert errors_on(Accounts.change_own_password(person, @new, hash_password: false)) ==
               %{current_password: ["can't be blank"]}
    end
  end

  describe "a reset" do
    test "mails the person after the new password is set" do
      person = person_fixture() |> set_password()
      {token, row} = PersonToken.build_email_token(person, "reset")
      Repo.insert!(row)

      assert {:ok, {_proof, _ended}} = Accounts.reset_password(token, @new)

      assert Accounts.get_person_by_email_and_password(person.email, "a new password!")
      assert_password_mail(person.email)
    end

    test "is made where the installation sends no mail, and mails nothing" do
      person = person_fixture() |> set_password()
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      {token, row} = PersonToken.build_email_token(person, "reset")
      Repo.insert!(row)

      assert {:ok, {_proof, _ended}} = Accounts.reset_password(token, @new)
      refute_received {:email, _mail}
    end

    test "that is refused mails nothing" do
      person = person_fixture() |> set_password()
      {token, row} = PersonToken.build_email_token(person, "reset")
      Repo.insert!(row)

      too_short = %{"password" => "short", "password_confirmation" => "short"}
      assert {:error, %Ecto.Changeset{}} = Accounts.reset_password(token, too_short)
      refute_received {:email, _mail}
    end
  end

  describe "an invitation" do
    test "that sets the first password mails the person" do
      person = unconfirmed_person_fixture()
      {token, row} = PersonToken.build_invitation_token(person, nil)
      Repo.insert!(row)

      assert {:ok, {_proof, _ended, nil}} = Accounts.accept_invitation(token, @new)

      assert Accounts.get_person_by_email_and_password(person.email, "a new password!")
      assert_password_mail(person.email)
    end
  end

  defp assert_password_mail(email) do
    assert_received {:email, %Swoosh.Email{to: [{"", ^email}], subject: subject, text_body: body}}
    assert subject =~ "A new password"
    assert body =~ "If it was you, do nothing."
    assert body =~ "If it was not you, set a new password now."
    assert body =~ "/people/reset-password"
  end

  defp refused(action, person),
    do: action |> events(person) |> Enum.filter(&(&1.outcome == :refused))

  defp events(action, person),
    do:
      Repo.all(
        from e in Event,
          where: e.action == ^action and e.subject_id == ^person.id,
          order_by: e.occurred_at
      )
end
