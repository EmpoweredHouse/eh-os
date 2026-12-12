defmodule EhosWeb.GitHubAccountControllerTest do
  # D-110 (#530): GitHub accounts through EHOS's API, by the functions the console calls: a link
  # with when it was made and how it was proved (D-222), removed by its person, and every link
  # listed for a people manager.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.DeploymentIdentities.GitHubAccount
  alias Ehos.Repo

  @moduletag evidence: "D-110"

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
end
