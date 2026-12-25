defmodule Ehos.ReleaseInviteTest do
  # The printed link is followed through the router, so this is a connection test.
  use EhosWeb.ConnCase, async: true

  import ExUnit.CaptureIO
  import EhosWeb.PlainPage
  import Ehos.AccountsFixtures

  alias Ehos.Accounts
  alias Ehos.Release
  alias Ehos.Repo

  @moduletag evidence: "D-35"

  defp invite(email) do
    output = capture_io(fn -> assert Release.print_invitation(email) == :ok end)
    [link] = Regex.run(~r{http\S+}, output)
    URI.parse(link)
  end

  test "creates the person unconfirmed and without a password" do
    email = unique_person_email()

    _link = invite(email)

    person = Accounts.get_person_by_email(email)
    assert person.confirmed_at == nil
    assert person.hashed_password == nil
  end

  test "prints a link on the console's address that opens the confirmation page", %{conn: conn} do
    link = invite(unique_person_email())

    # The same scheme, host and port Phoenix builds for the endpoint itself.
    assert %{link | path: nil} |> URI.to_string() == EhosWeb.Endpoint.url()
    page = open_page(conn, link.path)
    assert page_text(page, "main") =~ "Confirm and stay signed in"
  end

  test "the link signs the person in once, and confirms them" do
    email = unique_person_email()
    "/people/log-in/" <> token = invite(email).path

    assert {:ok, {person, _expired}} = Accounts.login_person_by_magic_link(token)
    assert person.email == email
    assert person.confirmed_at != nil
    assert Accounts.login_person_by_magic_link(token) == {:error, :not_found}
  end

  test "inviting someone who exists already sends them a new link and creates nobody" do
    person = person_fixture()

    "/people/log-in/" <> token = invite(person.email).path

    assert Accounts.get_person_by_magic_link_token(token).id == person.id
  end

  # #446: inviting again is how a link that someone else may have seen is taken away.
  test "inviting again takes the earlier link away: only the newest signs in" do
    email = unique_person_email()
    "/people/log-in/" <> first = invite(email).path
    "/people/log-in/" <> second = invite(email).path

    assert Accounts.login_person_by_magic_link(first) == {:error, :not_found}
    assert {:ok, {%{email: ^email}, _expired}} = Accounts.login_person_by_magic_link(second)
  end

  test "the release command invites through the repository it starts, or the one running" do
    email = unique_person_email()

    output = capture_io(fn -> assert Release.invite(email) == :ok end)

    assert output =~ "Invited #{email}."
    assert Accounts.get_person_by_email(email)
  end

  describe "the first administrator (D-37)" do
    @describetag evidence: "D-37"

    test "the first person invited becomes administrator of the platform, and is told so" do
      email = unique_person_email()

      output = capture_io(fn -> Release.print_invitation(email) end)

      assert output =~ "Nobody was administrator yet: #{email} is ehos.administrator now."
      person = Accounts.get_person_by_email(email)
      assert Ehos.Authority.allowed?(person, "ehos.role_binding.manage", :platform)
    end

    test "the people invited after them are only invited" do
      _first = invite(unique_person_email())
      email = unique_person_email()

      output = capture_io(fn -> Release.print_invitation(email) end)

      refute output =~ "administrator"

      refute Ehos.Authority.allowed?(
               Accounts.get_person_by_email(email),
               "ehos.people.manage",
               :platform
             )
    end

    test "an address that is refused makes nobody administrator" do
      assert_raise ArgumentError, fn -> Release.print_invitation("not an address") end

      assert Repo.aggregate(Ehos.Authority.RoleBinding, :count) == 0
    end
  end

  # FM-21: `bin/ehos eval` reads Elixir source, so its argument can hold what PostgreSQL refuses.
  @tag evidence: "FM-21"
  test "an address PostgreSQL cannot hold is refused, and recorded" do
    for email <- ["a\0b@example.com", "a" <> <<0xFF>> <> "b@example.com"] do
      assert_raise ArgumentError, ~r/NUL or bytes that are not UTF-8/, fn ->
        Release.print_invitation(email)
      end
    end

    assert [_, _] = rows = Repo.all_by(Ehos.Audit.Event, action: "person.invite")

    assert Enum.all?(
             rows,
             &({&1.outcome, &1.reason, &1.details["invalid"]} == {:refused, "invalid", ["email"]})
           )
  end

  test "an address that is not one is refused with the reason" do
    assert_raise ArgumentError, ~r/cannot invite "not an address".*must have the @ sign/, fn ->
      Release.print_invitation("not an address")
    end
  end
end
