defmodule EhosWeb.PeopleControllerLimitsTest do
  # D-80: an invitation without mail, and the rate limit of 600 calls a minute per principal.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts

  @moduletag evidence: "D-80"

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{administrator: administrator}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  test "without mail, an invitation answers delivery none and hands no link to anyone", c do
    mock_mail_disabled()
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
    mock_hit_once("people_api:#{c.administrator.id}", {:deny, 59_000})

    conn = c.conn |> as(c.administrator) |> get("/api/v1/people")

    assert json_response(conn, 429)
    assert get_resp_header(conn, "retry-after") == ["60"]
  end

  # Another principal has a count of their own.
  test "counts each principal apart", c do
    other = person_fixture()
    bind_role(other, "ehos.people_reader")
    mock_hit_once("people_api:#{other.id}", {:allow, 1})

    assert c.conn |> as(other) |> get("/api/v1/people") |> json_response(200)
  end

  defp mock_hit_once(key, answer),
    do: expect(Ehos.RateLimitMock, :hit, fn ^key, 60_000, 600, 1 -> answer end)

  defp mock_mail_disabled, do: Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
end
