defmodule EhosWeb.GitHubAccountControllerTest do
  # D-110 (#530): GitHub accounts through EHOS's API, by the functions the console calls: claimed
  # by a person from a run of theirs, confirmed by a people manager (or, D-152, by themselves as the
  # only one), and the refusals.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GitHubTokenFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.DeploymentIdentities
  alias Ehos.Repo
  alias Ehos.SignIn

  @moduletag evidence: "D-110"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)
    repository_id = System.unique_integer([:positive])

    {:ok, _trust} =
      DeploymentIdentities.trust(Scope.for_person(administrator), application.name, %{
        "repository" => "EmpoweredHouse/ledger",
        "repository_owner_id" => 101,
        "repository_id" => repository_id,
        "refs" => ["refs/pull/*/merge"]
      })

    grace = person_fixture()
    bind_role(grace, "ehos.platform_operator", {:application, application.id})

    # A run of grace's, refused because her account is linked to nobody.
    {:error, 400, _, _} =
      SignIn.token(%{
        "grant_type" => "urn:ietf:params:oauth:grant-type:token-exchange",
        "client_id" => "github-actions",
        "subject_token" => token(claims(%{"repository_id" => to_string(repository_id)})),
        "subject_token_type" => "urn:ietf:params:oauth:token-type:id_token",
        "audience" => "ehos"
      })

    %{administrator: administrator, grace: grace}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  test "a person claims, a people manager confirms, either sees it", c do
    conn = build_conn() |> as(c.grace) |> get("/api/v1/me/github-accounts")

    assert %{"accounts" => [], "claimable" => [%{"exchange" => exchange, "login" => "grace"}]} =
             json_response(conn, 200)

    conn =
      build_conn()
      |> as(c.grace)
      |> post("/api/v1/me/github-accounts", Jason.encode!(%{exchange: exchange}))

    assert %{"account" => %{"id" => id, "github_id" => github_id, "confirmed_at" => nil}} =
             json_response(conn, 201)

    conn = build_conn() |> as(c.administrator) |> get("/api/v1/github-accounts")

    assert %{"accounts" => [%{"id" => ^id, "person" => %{"email" => email}}]} =
             json_response(conn, 200)

    assert email == c.grace.email

    conn =
      build_conn()
      |> as(c.administrator)
      |> post(
        "/api/v1/github-accounts/#{id}/confirm",
        Jason.encode!(%{github_id: github_id})
      )

    assert %{"account" => %{"confirmed_at" => confirmed}} = json_response(conn, 200)
    assert confirmed

    conn = build_conn() |> as(c.grace) |> delete("/api/v1/me/github-accounts/#{id}")
    assert %{"account" => %{"removed_at" => removed}} = json_response(conn, 200)
    assert removed
  end

  test "the refusals are said", c do
    conn =
      build_conn()
      |> as(c.grace)
      |> post("/api/v1/me/github-accounts", Jason.encode!(%{exchange: Ecto.UUID.generate()}))

    assert json_response(conn, 422) == %{
             "error" => "not_claimable",
             "message" =>
               "You cannot claim from this run now. List the runs that you can claim, and choose one."
           }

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
      |> post(
        "/api/v1/github-accounts/#{Ecto.UUID.generate()}/confirm",
        Jason.encode!(%{github_id: 1})
      )

    assert json_response(conn, 404) == %{
             "error" => "not_found",
             "message" =>
               "EHOS does not find this GitHub account. Somebody removed it, or no account has this id."
           }
  end

  # D-152 (#1092): one's own claim is confirmed by another people manager while there is one, and
  # by oneself when there is none.
  @tag evidence: "D-152"
  test "one's own claim is refused as self while another people manager may confirm it", c do
    conn = build_conn() |> as(c.administrator) |> get("/api/v1/me/github-accounts")
    assert %{"claimable" => [%{"exchange" => exchange}]} = json_response(conn, 200)

    conn =
      build_conn()
      |> as(c.administrator)
      |> post("/api/v1/me/github-accounts", Jason.encode!(%{exchange: exchange}))

    assert %{"account" => %{"id" => id, "github_id" => github_id}} = json_response(conn, 201)

    conn = build_conn() |> as(c.administrator) |> get("/api/v1/github-accounts")
    assert %{"accounts" => [%{"id" => ^id, "confirmable" => true}]} = json_response(conn, 200)

    bind_role(c.grace, "ehos.administrator")
    conn = build_conn() |> as(c.administrator) |> get("/api/v1/github-accounts")
    assert %{"accounts" => [%{"id" => ^id, "confirmable" => false}]} = json_response(conn, 200)

    confirm = fn ->
      build_conn()
      |> as(c.administrator)
      |> post("/api/v1/github-accounts/#{id}/confirm", Jason.encode!(%{github_id: github_id}))
    end

    # The page's sentence.
    assert %{"error" => "self", "message" => message} = json_response(confirm.(), 409)
    assert message == EhosWeb.GitHubAccountsLive.refusal(:self)

    {:ok, _disabled} = Ehos.Accounts.disable_person(Scope.for_person(c.administrator), c.grace)
    assert %{"account" => %{"confirmed_by_id" => by}} = json_response(confirm.(), 200)
    assert by == c.administrator.id
  end
end
