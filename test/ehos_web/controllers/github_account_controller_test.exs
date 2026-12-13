defmodule EhosWeb.GitHubAccountControllerTest do
  # D-110 (#530): GitHub accounts through EHOS's API, by the functions the console calls: a link
  # with when it was made and how it was proved (D-222), removed by its person, and every link
  # listed for a people manager.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.DeploymentIdentities.{GitHubAccount, GitHubApp, GitHubAppMock}
  alias Ehos.Repo
  alias EhosWeb.GitHubAccountsLive

  @moduletag evidence: "D-110"

  @app %GitHubApp{client_id: "Iv23liTrial0001", client_secret: "the-app-secret-0001"}

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    grace = person_fixture()
    %{administrator: administrator, grace: grace}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  @tag evidence: "D-222"
  test "a person sees their link, when it was made and how it was proved, and removes it", c do
    linked_at = ~U[2026-11-03 10:00:00Z]
    github_id = System.unique_integer([:positive])

    link =
      Repo.insert!(%GitHubAccount{
        person_id: c.grace.id,
        github_id: github_id,
        login: "grace-gh",
        linked_at: linked_at,
        proof: :run_claim
      })

    conn = build_conn() |> as(c.grace) |> get("/api/v1/me/github-accounts")

    assert json_response(conn, 200) == %{
             "accounts" => [
               %{
                 "id" => link.id,
                 "person_id" => c.grace.id,
                 "github_id" => github_id,
                 "login" => "grace-gh",
                 "linked_at" => "2026-11-03T10:00:00Z",
                 "proof" => "run_claim",
                 "removed_at" => nil
               }
             ]
           }

    conn = build_conn() |> as(c.grace) |> delete("/api/v1/me/github-accounts/#{link.id}")
    assert %{"account" => %{"removed_at" => removed}} = json_response(conn, 200)
    assert removed
  end

  test "a person's links come 50 a page, the newest first, each page naming the next", c do
    # The oldest ten share a second, so the first page ends inside a tie that the id breaks.
    links = for minute <- 1..51, do: link!(c.grace, max(minute, 10))
    newest_first = newest_first(links)

    {first, next} = page(c.grace, "/api/v1/me/github-accounts")
    assert first == Enum.take(newest_first, 50)

    assert {Enum.drop(newest_first, 50), nil} == page(c.grace, next)
  end

  test "a full last page names a next page, which is empty", c do
    links = for minute <- 1..50, do: link!(c.grace, minute)

    {first, next} = page(c.grace, "/api/v1/me/github-accounts")
    assert first == newest_first(links)
    assert {[], nil} == page(c.grace, next)
  end

  test "a cursor this API did not give is refused", c do
    forged = Base.url_encode64(Jason.encode!(["yesterday", "not-an-id"]), padding: false)

    too_old =
      Base.url_encode64(Jason.encode!(["-9999-01-01T00:00:00Z", Ecto.UUID.generate()]),
        padding: false
      )

    for cursor <- ["not base64!", forged, too_old] do
      conn =
        build_conn()
        |> as(c.grace)
        |> get("/api/v1/me/github-accounts", %{"after" => cursor})

      assert json_response(conn, 422) == %{
               "error" => "invalid",
               "message" =>
                 "after is not a cursor this API gave. Read the list again from its first page."
             }
    end
  end

  @tag evidence: "D-222"
  test "a people manager lists every person's link", c do
    link =
      Repo.insert!(%GitHubAccount{
        person_id: c.grace.id,
        github_id: System.unique_integer([:positive]),
        login: "grace-gh",
        linked_at: ~U[2026-12-11 10:00:00Z],
        proof: :github_sign_in
      })

    conn = build_conn() |> as(c.administrator) |> get("/api/v1/github-accounts")

    assert %{"accounts" => [%{"id" => id, "proof" => "github_sign_in"}]} =
             json_response(conn, 200)

    assert id == link.id
  end

  test "the refusals of listing and removing are said", c do
    conn = build_conn() |> as(c.grace) |> get("/api/v1/github-accounts")

    assert json_response(conn, 403) == %{
             "error" => "forbidden",
             "message" =>
               "You cannot see the GitHub accounts of other people. Ask a person who manages " <>
                 "role bindings for a role that grants ehos.people.manage."
           }

    conn =
      build_conn()
      |> as(c.administrator)
      |> delete("/api/v1/github-accounts/#{Ecto.UUID.generate()}")

    assert json_response(conn, 404) == %{
             "error" => "not_found",
             "message" =>
               "EHOS does not find this GitHub account. Somebody removed it, or no account has this id."
           }
  end

  describe "the attempts ehosctl starts (D-222)" do
    @describetag evidence: "D-222"

    setup c do
      _bound = Ehos.Authority.bind_member(c.grace)
      :ok
    end

    test "starts an attempt and gives the console's address to open, then its outcome", c do
      mock_app()

      conn = build_conn() |> as(c.grace) |> post("/api/v1/me/github-accounts/attempts")

      assert %{"attempt" => %{"id" => id, "expires_at" => expires_at}, "url" => url} =
               json_response(conn, 201)

      assert url == url(~p"/github-accounts?attempt=#{id}")

      conn = build_conn() |> as(c.grace) |> get("/api/v1/me/github-accounts/attempts/#{id}")

      assert json_response(conn, 200) == %{
               "attempt" => %{
                 "id" => id,
                 "outcome" => "waiting",
                 "revoke_failed" => false,
                 "expires_at" => expires_at
               }
             }
    end

    test "gives an attempt's outcome to its own person only", c do
      mock_app()
      conn = build_conn() |> as(c.grace) |> post("/api/v1/me/github-accounts/attempts")
      %{"attempt" => %{"id" => id}} = json_response(conn, 201)

      conn =
        build_conn() |> as(c.administrator) |> get("/api/v1/me/github-accounts/attempts/#{id}")

      assert json_response(conn, 404) == %{
               "error" => "not_found",
               "message" =>
                 "EHOS does not find this attempt to link a GitHub account. It is another " <>
                   "person's, or it ended more than an hour ago. Run ehosctl github link again."
             }

      conn = build_conn() |> as(c.grace) |> get("/api/v1/me/github-accounts/attempts/not-an-id")
      assert %{"error" => "not_found"} = json_response(conn, 404)
    end

    test "without a GitHub App, says who turns it on", c do
      stub(GitHubAppMock, :app, fn -> :none end)

      conn = build_conn() |> as(c.grace) |> post("/api/v1/me/github-accounts/attempts")

      assert json_response(conn, 409) == %{
               "error" => "no_github_app",
               "message" => GitHubAccountsLive.link_refusal(:no_github_app)
             }
    end

    test "refuses past 10 starts a minute", c do
      mock_app()
      Ehos.RateLimits.stub_hits(%{"github_link_start:#{c.grace.id}" => {:deny, 30_000}})

      conn = build_conn() |> as(c.grace) |> post("/api/v1/me/github-accounts/attempts")

      assert json_response(conn, 429) == %{
               "error" => "too_many_attempts",
               "message" => GitHubAccountsLive.link_refusal(:too_many_attempts)
             }
    end
  end

  defp mock_app, do: stub(GitHubAppMock, :app, fn -> @app end)

  defp link!(person, minute) do
    Repo.insert!(%GitHubAccount{
      person_id: person.id,
      github_id: System.unique_integer([:positive]),
      login: "gh-#{System.unique_integer([:positive])}",
      linked_at: DateTime.add(~U[2026-11-01 10:00:00Z], minute, :minute),
      proof: :github_sign_in
    })
  end

  defp newest_first(links),
    do:
      links |> Enum.sort_by(&{DateTime.to_unix(&1.linked_at), &1.id}, :desc) |> Enum.map(& &1.id)

  # The ids of a page, and the path of the next page that its `Link` header names, or nil.
  defp page(person, path) do
    conn = build_conn() |> as(person) |> get(path)
    ids = Enum.map(json_response(conn, 200)["accounts"], & &1["id"])

    case get_resp_header(conn, "link") do
      [] ->
        {ids, nil}

      [link] ->
        [_link, next] =
          Regex.run(
            ~r/^<http[^>]*(\/api\/v1\/me\/github-accounts\?after=[^>]+)>; rel="next"$/,
            link
          )

        {ids, next}
    end
  end
end
