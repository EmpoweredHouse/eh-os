defmodule Ehos.ReleaseSecondFactorTest do
  # D-257: the only administrator of the platform lost their phone, and the installation sends no
  # mail. The installation administrator runs a command on the server, which removes the person's
  # factors and prints a link that sets a new password and a code for the first phone. Nothing it
  # prints, records or logs holds a secret EHOS keeps.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import ExUnit.CaptureIO
  import ExUnit.CaptureLog
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.SecondFactorFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.{Factors, PersonToken, Scope, SecondFactor}
  alias Ehos.Audit.Event
  alias Ehos.{Release, Repo}

  @moduletag evidence: "D-257"

  @new %{"password" => "a new password!", "password_confirmation" => "a new password!"}

  setup do
    Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
    admin = person_fixture() |> set_password()
    bind_role(admin, "ehos.administrator")
    %{secret: secret} = second_factor_fixture(admin)
    %{admin: admin, secret: secret}
  end

  test "gets the only administrator back in without mail, and they add a new phone", c do
    session = build_conn() |> log_in_person(c.admin) |> get_session(:person_token)

    {output, log} =
      with_log(fn -> capture_io(fn -> Release.print_second_factor_reset(c.admin.email) end) end)

    [link] = Regex.run(~r{http\S+/people/log-in/(\S+)}, output, capture: :all_but_first)
    [code] = Regex.run(~r/^([A-Z2-9]{5}-[A-Z2-9]{5})$/m, output, capture: :all_but_first)

    refute Accounts.get_person_by_session_token(session)
    refute SecondFactor.has_second_factor?(c.admin)
    assert build_conn() |> post_password(c.admin) |> redirected_to() == ~p"/people/second-factor"
    refute get_session(post_password(build_conn(), c.admin), :person_token)

    signed_in =
      post(build_conn(), ~p"/people/log-in", %{
        "_action" => "reset",
        "person" => Map.put(@new, "token", link)
      })

    token = get_session(signed_in, :person_token)

    assert %Factors{first: :mailbox, second: nil} =
             token |> session_row() |> PersonToken.factors()

    {admin, _at} = Accounts.get_person_by_session_token(token)
    secret = SecondFactor.new_app_secret()

    assert {:ok, %{recovery_codes: [_ | _]}} =
             Accounts.add_own_phone(
               Scope.for_person(admin),
               {secret, "New phone", app_code(secret)},
               {:code, code},
               token
             )

    refute log =~ link
    refute log =~ code
  end

  test "records the removal as the release's, with no secret", c do
    output = capture_io(fn -> Release.print_second_factor_reset(c.admin.email) end)
    [code] = Regex.run(~r/^([A-Z2-9]{5}-[A-Z2-9]{5})$/m, output, capture: :all_but_first)

    assert [%Event{outcome: :allowed} = event] =
             Repo.all(
               from e in Event,
                 where: e.action == "person.second_factors_remove" and e.subject_id == ^c.admin.id
             )

    assert event.details == %{"removed" => 1, "by" => "release", "code" => "printed"}
    refute inspect(Map.from_struct(event)) =~ code
  end

  test "works for a person who has no second factor, as after a lost password" do
    person = person_fixture() |> set_password()

    output = capture_io(fn -> Release.print_second_factor_reset(person.email) end)

    assert output =~ "EHOS reset the sign-in of #{person.email}, removed their passkeys"
    assert output =~ "/people/log-in/"
    assert Regex.match?(~r/^[A-Z2-9]{5}-[A-Z2-9]{5}$/m, output)
  end

  test "refuses nobody's address and a disabled person", c do
    assert_raise ArgumentError, ~r/nobody has the email address/, fn ->
      Release.print_second_factor_reset("nobody@example.com")
    end

    disabled = person_fixture()
    {:ok, _disabled} = Accounts.disable_person(Scope.for_person(c.admin), disabled)

    assert_raise ArgumentError, ~r/they are disabled/, fn ->
      Release.print_second_factor_reset(disabled.email)
    end
  end

  # A person invited who has not joined has no old password to distrust: marked, they could not
  # accept the invitation without a password and get a session.
  test "gives a person who has not joined an invitation link, and asks no new password of them" do
    invited = unconfirmed_person_fixture()

    output = capture_io(fn -> Release.print_second_factor_reset(invited.email) end)

    assert output =~ "They have not joined yet. Give them this invitation link."
    assert Repo.reload!(invited).new_password_required_at == nil
  end

  # D-49: an address PostgreSQL cannot hold is refused, and recorded, before the decision.
  test "refuses and records an address that holds a NUL" do
    assert_raise ArgumentError, ~r/cannot reset .* a NUL or bytes that are not UTF-8/, fn ->
      Release.print_second_factor_reset("ada\0@example.com")
    end

    assert [%{outcome: :refused, reason: "invalid"}] ==
             Repo.all(
               from e in Event,
                 where: e.action == "person.second_factors_remove",
                 select: %{outcome: e.outcome, reason: e.reason}
             )
  end

  defp post_password(conn, person) do
    post(conn, ~p"/people/log-in", %{
      "person" => %{"email" => person.email, "password" => valid_person_password()}
    })
  end

  defp session_row(token), do: Repo.get_by!(PersonToken, token: token, context: "session")
end
