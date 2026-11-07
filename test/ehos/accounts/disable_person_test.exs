defmodule Ehos.Accounts.DisablePersonTest do
  use Ehos.DataCase, async: true, group: :office_application

  import ExUnit.CaptureIO
  import Swoosh.TestAssertions
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Authority
  alias Ehos.People
  alias Ehos.Release

  @moduletag evidence: "D-31"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{administrator: administrator, scope: Scope.for_person(administrator)}
  end

  defp disable!(scope, person) do
    {:ok, {person, tokens}} = Accounts.disable_person(scope, person)
    {person, tokens}
  end

  describe "a disabled person" do
    test "loses every session they had, and the tokens are returned to disconnect them",
         %{scope: scope} do
      person = person_fixture()
      session = Accounts.generate_person_session_token(person)

      {disabled, tokens} = disable!(scope, person)

      assert Person.disabled?(disabled)
      assert session in Enum.map(tokens, & &1.token)
      assert Accounts.get_person_by_session_token(session) == nil
    end

    test "cannot sign in with a link they were sent before", %{scope: scope} do
      {:ok, person, token} = Accounts.invite_person(unique_person_email())

      disable!(scope, person)

      assert Accounts.get_person_by_magic_link_token(token) == nil
      assert Accounts.login_person_by_magic_link(token) == {:error, :not_found}
    end

    test "cannot sign in with their password", %{scope: scope} do
      person = person_fixture() |> set_password()

      disable!(scope, person)

      assert Accounts.get_person_by_email_and_password(person.email, valid_person_password()) ==
               nil
    end

    test "is sent no sign-in link when they ask the login page for one", %{scope: scope} do
      {person, _tokens} = disable!(scope, person_fixture())
      forget_sent_email()

      assert Accounts.request_login_link(
               nil,
               person.email,
               &"https://ehos.test/people/log-in/#{&1}"
             ) ==
               {:error, :disabled}

      assert_no_email_sent()
    end

    test "is not invited again, from the console or by the release command", %{scope: scope} do
      {person, _tokens} = disable!(scope, person_fixture())

      assert Accounts.invite_person(person.email) == {:error, :disabled}

      assert {:error, :disabled} =
               People.invite_person(
                 scope,
                 person.email,
                 &"https://ehos.test/people/log-in/#{&1}"
               )

      assert_raise ArgumentError, ~r/disabled/, fn ->
        capture_io(fn -> Release.print_invitation(person.email) end)
      end
    end

    test "keeps their principal and their bindings, which hold nothing until re-enabled",
         %{scope: scope} do
      person = person_fixture()
      bind_role(person, "ehos.platform_operator")

      {disabled, _tokens} = disable!(scope, person)

      assert Repo.get(Ehos.Authority.Principal, person.id)
      assert Repo.get_by(Ehos.Authority.RoleBinding, principal_id: person.id)
      refute Authority.allowed?(person, "ehos.environment.manage", :platform)

      {:ok, _} = Accounts.enable_person(scope, disabled)
      assert Authority.allowed?(person, "ehos.environment.manage", :platform)
    end

    test "can sign in again once re-enabled", %{scope: scope} do
      {person, _tokens} = disable!(scope, person_fixture())

      assert {:ok, enabled} = Accounts.enable_person(scope, person)
      refute Person.disabled?(enabled)
      assert {:ok, _person, token} = Accounts.invite_person(person.email)
      assert Accounts.get_person_by_magic_link_token(token).id == person.id
    end

    test "changes nothing for someone not disabled, and says so", %{scope: scope} do
      person = person_fixture()
      session = Accounts.generate_person_session_token(person)

      assert {:ok, _person} = Accounts.enable_person(scope, person)

      assert {%Person{}, _authenticated_at} = Accounts.get_person_by_session_token(session)

      assert %{details: %{"already_enabled" => true}} =
               Repo.get_by!(Ehos.Audit.Event, action: "person.enable", subject_id: person.id)
    end
  end

  describe "disabling is refused" do
    test "to someone who does not hold ehos.people.manage" do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")
      person = person_fixture()

      assert Accounts.disable_person(Scope.for_person(operator), person) == {:error, :forbidden}
      assert Accounts.enable_person(Scope.for_person(operator), person) == {:error, :forbidden}
      assert Accounts.disable_person(nil, person) == {:error, :forbidden}
      refute Person.disabled?(Accounts.get_person!(person.id))
    end

    test "for oneself", %{administrator: administrator, scope: scope} do
      second = person_fixture()
      bind_role(second, "ehos.administrator")

      assert Accounts.disable_person(scope, administrator) == {:error, :self}
    end

    test "for a disabled administrator, who holds nothing", %{scope: scope} do
      other = person_fixture()
      bind_role(other, "ehos.administrator")
      disable!(scope, other)

      assert Accounts.disable_person(Scope.for_person(other), person_fixture()) ==
               {:error, :forbidden}
    end
  end

  describe "the last administrator of the platform" do
    test "is the one who administers it when no other person who is not disabled does", %{
      administrator: administrator,
      scope: scope
    } do
      other = person_fixture()
      bind_role(other, "ehos.administrator")
      refute Authority.last_platform_administrator?(administrator)

      disable!(scope, other)
      assert Authority.last_platform_administrator?(administrator)
    end

    test "is not someone who administers only one application", %{administrator: administrator} do
      application_id = submit_manifest!(administrator).application_id
      other = person_fixture()
      bind_role(other, "ehos.administrator", {:application, application_id})

      assert Authority.last_platform_administrator?(administrator)
      refute Authority.last_platform_administrator?(other)
    end
  end

  describe "inviting from the console" do
    test "mails the sign-in link when the installation sends mail", %{scope: scope} do
      email = unique_person_email()
      forget_sent_email()

      assert {:ok, person, :mailed} =
               People.invite_person(scope, email, &"http://ehos/people/log-in/#{&1}")

      assert person.email == email
      assert_email_sent(to: [{"", email}])
    end

    test "is refused to someone who does not hold ehos.people.manage" do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")
      email = unique_person_email()

      assert People.invite_person(
               Scope.for_person(operator),
               email,
               &"https://ehos.test/people/log-in/#{&1}"
             ) ==
               {:error, :forbidden}

      assert Accounts.get_person_by_email(email) == nil
    end

    test "refuses someone who has already joined, and makes them no link", %{scope: scope} do
      joined = person_fixture()
      tokens_before = Repo.aggregate(Ehos.Accounts.PersonToken, :count)

      assert People.invite_person(scope, joined.email, &"https://ehos.test/people/log-in/#{&1}") ==
               {:error, :joined}

      assert Repo.aggregate(Ehos.Accounts.PersonToken, :count) == tokens_before
    end

    test "invites again someone invited who has not joined yet", %{scope: scope} do
      invited = unconfirmed_person_fixture()

      assert {:ok, person, :mailed} =
               People.invite_person(
                 scope,
                 invited.email,
                 &"https://ehos.test/people/log-in/#{&1}"
               )

      assert person.id == invited.id
    end

    test "returns the reasons an address is refused", %{scope: scope} do
      assert {:error, %Ecto.Changeset{} = changeset} =
               People.invite_person(
                 scope,
                 "not an address",
                 &"https://ehos.test/people/log-in/#{&1}"
               )

      assert %{email: [_ | _]} = errors_on(changeset)
    end
  end

  # Fixtures mail as they create people; only what the code under test sends afterwards counts.
  defp forget_sent_email do
    receive do
      {:email, _email} -> forget_sent_email()
    after
      0 -> :ok
    end
  end
end
