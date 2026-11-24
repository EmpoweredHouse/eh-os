defmodule EhosWeb.PasswordAttemptsTest do
  # #1385: the log-in page refuses a password past a limit of wrong ones, for one email address and
  # from one client, before it checks it.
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

  test "a password after 10 wrong ones for an address is refused, the correct one too, and recorded once",
       %{conn: conn} do
    person = person_fixture() |> set_password()

    for _attempt <- 1..10, do: log_in(conn, person.email, "wrong password!")

    refused =
      for password <- ["wrong password!", valid_person_password()] do
        conn = log_in(conn, String.upcase(person.email), password)
        {redirected_to(conn), get_session(conn, :person_token), flash(conn)}
      end

    assert refused == [{~p"/people/log-in", nil, @too_many}, {~p"/people/log-in", nil, @too_many}]

    assert reasons(person.id) ==
             List.duplicate("invalid_credentials", 10) ++ ["too_many_attempts"]
  end

  test "correct passwords do not count against the limit", %{conn: conn} do
    mock_client_addresses(true)
    conn = %{conn | remote_ip: unique_client()}
    person = person_fixture() |> set_password()

    for _sign_in <- 1..40, do: log_in(conn, person.email, valid_person_password())
    for _attempt <- 1..9, do: log_in(conn, person.email, "wrong password!")
    signed_in = log_in(conn, person.email, valid_person_password())
    log_in(conn, person.email, "wrong password!")
    refused = log_in(conn, person.email, valid_person_password())

    assert {redirected_to(signed_in), get_session(signed_in, :person_token) != nil,
            flash(refused)} ==
             {~p"/", true, @too_many}
  end

  test "an address nobody holds is refused past the limit as one that someone holds",
       %{conn: conn} do
    nobody = unique_person_email()

    for _attempt <- 1..10, do: log_in(conn, nobody, "wrong password!")
    conn = log_in(conn, nobody, "wrong password!")

    assert flash(conn) == @too_many
  end

  test "passwords sent at the same time are checked no more than the limit allows",
       %{conn: conn} do
    person = person_fixture() |> set_password()

    flashes =
      1..20
      |> Task.async_stream(fn _attempt -> conn |> log_in(person.email, "wrong!") |> flash() end,
        timeout: :infinity
      )
      |> Enum.map(fn {:ok, flash} -> flash end)
      |> Enum.frequencies()

    assert flashes == %{@too_many => 10, wrong() => 10}

    assert reasons(person.id) ==
             List.duplicate("invalid_credentials", 10) ++ ["too_many_attempts"]
  end

  test "a password after 30 wrong ones from a client is refused, for any address, and recorded once",
       %{conn: conn} do
    mock_client_addresses(true)
    conn = %{conn | remote_ip: unique_client()}
    person = person_fixture() |> set_password()

    for _attempt <- 1..30, do: log_in(conn, unique_person_email(), "wrong password!")

    flashes =
      for _attempt <- 1..2, do: conn |> log_in(person.email, valid_person_password()) |> flash()

    assert flashes == [@too_many, @too_many]
    assert reasons(person.id) == ["too_many_attempts"]
  end

  test "a client past its limit uses up no address's allowance", %{conn: conn} do
    mock_client_addresses(true)
    refused = %{conn | remote_ip: unique_client()}
    person = person_fixture() |> set_password()

    for _attempt <- 1..30, do: log_in(refused, unique_person_email(), "wrong password!")
    for _attempt <- 1..10, do: log_in(refused, person.email, "wrong password!")

    conn = log_in(%{conn | remote_ip: unique_client()}, person.email, valid_person_password())

    assert {redirected_to(conn), get_session(conn, :person_token) != nil} == {~p"/", true}
  end

  test "the mark of a window's one row ends when the window does", %{conn: conn} do
    person = person_fixture() |> set_password()
    Ehos.RateLimits.stub_hits(%{address_key(person.email) => {:deny, 61_000}})

    log_in(conn, person.email, valid_person_password())

    mark = address_key(person.email) <> ":recorded"
    assert_received {:hit, ^mark, 61_000, 1, 1}
  end

  test "behind a proxy that ends TLS, wrong passwords for others do not refuse a person",
       %{conn: conn} do
    person = person_fixture() |> set_password()

    for _attempt <- 1..60, do: log_in(conn, unique_person_email(), "wrong password!")
    conn = log_in(conn, person.email, valid_person_password())

    assert {redirected_to(conn), get_session(conn, :person_token) != nil} == {~p"/", true}
  end

  test "a correct password signs the person in once the counter has forgotten the window",
       %{conn: conn} do
    person = person_fixture() |> set_password()

    for _attempt <- 1..10, do: log_in(conn, person.email, "wrong password!")
    assert conn |> log_in(person.email, valid_person_password()) |> flash() == @too_many

    # A window that has ended counts from nothing again.
    Ehos.RateLimits.stub_hits(%{
      address_key(person.email) => {:allow, 1},
      "accounts:unknown_passwords" => {:allow, 1}
    })

    conn = log_in(conn, person.email, valid_person_password())

    assert {redirected_to(conn), get_session(conn, :person_token) != nil} == {~p"/", true}
  end

  test "a refusal past the limit says when to try again, in minutes", %{conn: conn} do
    person = person_fixture() |> set_password()
    Ehos.RateLimits.stub_hits(%{address_key(person.email) => {:deny, 61_000}})

    conn = log_in(conn, person.email, valid_person_password())

    assert flash(conn) ==
             "EHOS did not sign you in. It refused too many passwords for this email address " <>
               "or from your network. Try again in 2 minutes."
  end

  defp log_in(conn, email, password) do
    post(conn, ~p"/people/log-in", %{"person" => %{"email" => email, "password" => password}})
  end

  defp flash(conn), do: Phoenix.Flash.get(conn.assigns.flash, :error)

  defp wrong, do: "EHOS did not sign you in. The email address or the password is not correct."

  defp address_key(email) do
    hash = :sha256 |> :crypto.hash(String.downcase(email)) |> Base.url_encode64(padding: false)
    "accounts:password_attempts:address:#{hash}"
  end

  defp reasons(subject_id) do
    Repo.all(
      from e in Event,
        where: e.action == "session.sign_in" and e.subject_id == ^subject_id,
        select: e.reason
    )
    |> Enum.sort()
  end

  # Tests that count clients run at the same time, against one counter: each has an address of its own.
  defp unique_client do
    n = System.unique_integer([:positive])
    {10, rem(div(n, 65_536), 256), rem(div(n, 256), 256), rem(n, 256)}
  end

  defp mock_client_addresses(known?) do
    Hammox.stub(EhosWeb.SettingsMock, :client_addresses?, fn -> known? end)
  end
end
