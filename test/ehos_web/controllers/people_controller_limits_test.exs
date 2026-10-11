defmodule EhosWeb.PeopleControllerLimitsTest do
  # D-80: what changes the application's environment, so not alongside other tests: an
  # invitation without mail, and the rate limit.
  use EhosWeb.ConnCase, async: false

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Credentials

  @moduletag evidence: "D-80"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{administrator: administrator}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = Credentials.issue(Scope.for_person(person), :ehos)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  test "without mail, an invitation answers delivery none and hands no link to anyone", c do
    mail = Application.fetch_env!(:ehos, :mail)
    Application.put_env(:ehos, :mail, Keyword.put(mail, :enabled, false))
    on_exit(fn -> Application.put_env(:ehos, :mail, mail) end)
    email = unique_person_email()

    conn = c.conn |> as(c.administrator) |> post("/api/v1/people", %{email: email})

    assert json_response(conn, 201)["delivery"] == "none"
    refute conn.resp_body =~ "log-in"
    person = Accounts.get_person_by_email(email)

    # No link was made, so none waits unsent.
    refute Ehos.Repo.exists?(
             from t in Ehos.Accounts.PersonToken, where: t.person_id == ^person.id
           )
  end

  test "a principal over the limit is answered 429 with Retry-After, and reaches nothing", c do
    limits = Application.get_env(:ehos, :rate_limits, %{})
    Application.put_env(:ehos, :rate_limits, %{people_api: %{limit: 2, window_ms: 60_000}})
    on_exit(fn -> Application.put_env(:ehos, :rate_limits, limits) end)

    for _ <- 1..2,
        do: assert(c.conn |> as(c.administrator) |> get("/api/v1/people") |> json_response(200))

    conn = c.conn |> as(c.administrator) |> get("/api/v1/people")

    assert json_response(conn, 429)
    assert [retry_after] = get_resp_header(conn, "retry-after")
    assert String.to_integer(retry_after) in 1..60

    # Another principal has a count of their own.
    other = person_fixture()
    bind_role(other, "ehos.people_reader")
    assert c.conn |> as(other) |> get("/api/v1/people") |> json_response(200)
  end
end
