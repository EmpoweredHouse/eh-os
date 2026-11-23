defmodule EhosWeb.PasswordAttemptsTest do
  # #1385: the log-in page refuses a password past a limit of wrong ones, for one email address
  # and from one client, before it checks it.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures

  alias Ehos.Audit.Event
  alias Ehos.Repo

  @too_many "EHOS did not sign you in. It refused too many passwords for this email address " <>
              "or from your network. Try again in 15 minutes."

  setup do
    # Refusals for an address nobody holds are recorded within one bound that async tests share.
    Ehos.RateLimits.stub_hits(%{"accounts:unknown_passwords" => {:allow, 1}})
  end

  test "a correct password signs the person in after wrong ones within the limit",
       %{conn: conn} do
    person = person_fixture() |> set_password()

    for _attempt <- 1..9, do: log_in(conn, person.email, "wrong password!")
    conn = log_in(conn, person.email, valid_person_password())

    assert {redirected_to(conn), get_session(conn, :person_token) != nil} == {~p"/", true}
  end

  test "one wrong password more than 10 for an address is refused, the correct one too, and recorded once",
       %{conn: conn} do
    person = person_fixture() |> set_password()

    for _attempt <- 1..10, do: log_in(conn, person.email, "wrong password!")

    # From another client: the address's count decides.
    refused =
      for password <- ["wrong password!", valid_person_password()] do
        conn = log_in(%{build_conn() | remote_ip: {127, 255, 255, 1}}, person.email, password)
        {redirected_to(conn), get_session(conn, :person_token), flash(conn)}
      end

    assert refused == [{~p"/people/log-in", nil, @too_many}, {~p"/people/log-in", nil, @too_many}]

    assert reasons(person.id) ==
             List.duplicate("invalid_credentials", 10) ++ ["too_many_attempts"]
  end

  test "an address nobody holds is refused past the limit as one that someone holds",
       %{conn: conn} do
    nobody = unique_person_email()

    for _attempt <- 1..10, do: log_in(conn, nobody, "wrong password!")
    conn = log_in(conn, nobody, "wrong password!")

    assert flash(conn) == @too_many
  end

  test "one wrong password more than 30 from a client is refused, for any address",
       %{conn: conn} do
    person = person_fixture() |> set_password()

    for _attempt <- 1..30, do: log_in(conn, unique_person_email(), "wrong password!")
    conn = log_in(conn, person.email, valid_person_password())

    assert {get_session(conn, :person_token), flash(conn)} == {nil, @too_many}
    assert reasons(person.id) == ["too_many_attempts"]
  end

  test "a correct password signs the person in once the window has ended", %{conn: conn} do
    person = person_fixture() |> set_password()

    for _attempt <- 1..11, do: log_in(conn, person.email, "wrong password!")
    assert conn |> log_in(person.email, valid_person_password()) |> flash() == @too_many

    # The counter forgets a window when it ends.
    mock_ended_window()
    conn = log_in(conn, person.email, valid_person_password())

    assert {redirected_to(conn), get_session(conn, :person_token) != nil} == {~p"/", true}
  end

  test "a refusal past the limit says when to try again, in minutes", %{conn: conn} do
    person = person_fixture() |> set_password()
    mock_refused(%{"accounts:password_failures:address:#{person.email}" => 61_000})

    conn = log_in(conn, person.email, valid_person_password())

    assert flash(conn) =~ "Try again in 2 minutes."
  end

  defp log_in(conn, email, password) do
    post(conn, ~p"/people/log-in", %{"person" => %{"email" => email, "password" => password}})
  end

  defp flash(conn), do: Phoenix.Flash.get(conn.assigns.flash, :error)

  defp reasons(subject_id) do
    Repo.all(
      from e in Event,
        where: e.action == "session.sign_in" and e.subject_id == ^subject_id,
        select: e.reason
    )
    |> Enum.sort()
  end

  defp mock_ended_window do
    Hammox.stub(Ehos.RateLimitMock, :get, fn _key, _window_ms -> 0 end)
  end

  # Each key in `refused` has counted its limit, and its window ends in the time given.
  defp mock_refused(refused) do
    Hammox.stub(Ehos.RateLimitMock, :get, fn key, window_ms ->
      if Map.has_key?(refused, key), do: 10, else: Ehos.RateLimitImpl.get(key, window_ms)
    end)

    Ehos.RateLimits.stub_hits(
      refused
      |> Map.new(fn {key, retry_after_ms} -> {key, {:deny, retry_after_ms}} end)
      |> Map.put("accounts:unknown_passwords", {:allow, 1})
    )
  end
end
