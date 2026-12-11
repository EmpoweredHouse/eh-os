defmodule EhosWeb.GitHubAccountControllerTest do
  # D-110 (#530): GitHub accounts through EHOS's API, by the functions the console calls: a link
  # with when it was made and how it was proved (D-222), removed by its person, and the claim and
  # confirmation D-222 ended, refused.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.DeploymentIdentities.GitHubAccount
  alias Ehos.Repo

  @moduletag evidence: "D-110"

  @no_claims "EHOS no longer takes or confirms claims of GitHub accounts. A person links their " <>
               "own account by signing in with GitHub."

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
             ],
             "claimable" => []
           }

    conn = build_conn() |> as(c.grace) |> delete("/api/v1/me/github-accounts/#{link.id}")
    assert %{"account" => %{"removed_at" => removed}} = json_response(conn, 200)
    assert removed
  end

  @tag evidence: "D-222"
  test "a claim and a confirmation are refused, and no claim waits", c do
    conn =
      build_conn()
      |> as(c.grace)
      |> post("/api/v1/me/github-accounts", Jason.encode!(%{exchange: Ecto.UUID.generate()}))

    assert json_response(conn, 403) == %{"error" => "forbidden", "message" => @no_claims}

    conn =
      build_conn()
      |> as(c.administrator)
      |> post(
        "/api/v1/github-accounts/#{Ecto.UUID.generate()}/confirm",
        Jason.encode!(%{github_id: 1})
      )

    assert json_response(conn, 403) == %{"error" => "forbidden", "message" => @no_claims}

    conn = build_conn() |> as(c.administrator) |> get("/api/v1/github-accounts")
    assert json_response(conn, 200) == %{"accounts" => []}
  end

  test "the refusals of listing and removing are said", c do
    conn = build_conn() |> as(c.grace) |> get("/api/v1/github-accounts")

    assert json_response(conn, 403) == %{
             "error" => "forbidden",
             "message" =>
               "You cannot see the claims that wait. Ask a person who manages role bindings " <>
                 "for a role that grants ehos.people.manage."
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
end
