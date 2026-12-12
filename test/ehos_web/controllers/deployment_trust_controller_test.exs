defmodule EhosWeb.DeploymentTrustControllerTest do
  # #530: an application's trusts of GitHub repositories through EHOS's API (D-110), by the
  # functions the console calls: set, list and remove, and the refusals.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.DeploymentIdentities.{DeploymentIdentity, GitHubApp, GitHubAppMock}
  alias Ehos.Repo

  @moduletag evidence: "D-110"

  @trust %{
    "repository" => "EmpoweredHouse/ledger",
    "repository_owner_id" => 101,
    "repository_id" => 2002,
    "refs" => ["refs/pull/*/merge"]
  }

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)
    %{administrator: administrator, application: application}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  defp path(application), do: "/api/v1/applications/#{application.name}/deployment-trusts"

  test "an administrator sets a trust, sees it with its warnings, and removes it", c do
    mock_app()
    conn = c.conn |> as(c.administrator) |> post(path(c.application), Jason.encode!(@trust))

    assert %{"trust" => trust} = json_response(conn, 201)
    assert trust["repository"] == "EmpoweredHouse/ledger"
    assert trust["repository_id"] == 2002
    assert trust["warnings"] == ["pull_requests"]
    assert trust["created_by_id"] == c.administrator.id
    assert is_nil(trust["removed_at"])

    conn = build_conn() |> as(c.administrator) |> get(path(c.application))
    assert %{"trusts" => [%{"id" => id}]} = json_response(conn, 200)
    assert id == trust["id"]

    conn = build_conn() |> as(c.administrator) |> delete(path(c.application) <> "/#{id}")
    assert %{"trust" => %{"removed_at" => removed_at}} = json_response(conn, 200)
    assert removed_at

    conn = build_conn() |> as(c.administrator) |> get(path(c.application))
    assert json_response(conn, 200) == %{"application" => "office", "trusts" => []}

    conn = build_conn() |> as(c.administrator) |> get(path(c.application) <> "?removed=true")
    assert %{"trusts" => [%{"id" => ^id}]} = json_response(conn, 200)
  end

  test "fields that do not fit are named", c do
    body = Jason.encode!(%{@trust | "refs" => ["main"], "repository_id" => 0})
    conn = c.conn |> as(c.administrator) |> post(path(c.application), body)

    assert %{"error" => "invalid", "fields" => fields} = json_response(conn, 422)
    assert Map.keys(fields) |> Enum.sort() == ["refs", "repository_id"]
    assert Repo.aggregate(DeploymentIdentity, :count) == 0
  end

  test "a null inside a list is told as a field that does not fit, never a crash", c do
    for body <- [%{@trust | "refs" => [nil]}, Map.put(@trust, "environments", [nil])] do
      conn = build_conn() |> as(c.administrator) |> post(path(c.application), Jason.encode!(body))
      assert %{"error" => "invalid", "fields" => fields} = json_response(conn, 422)
      assert [_field] = Map.keys(fields)
    end
  end

  test "a trust past the application's fifty in force is refused as a conflict", c do
    for id <- 1..50 do
      body = Jason.encode!(%{@trust | "repository_id" => id})
      conn = build_conn() |> as(c.administrator) |> post(path(c.application), body)
      assert json_response(conn, 201)
    end

    body = Jason.encode!(%{@trust | "repository_id" => 51})
    conn = build_conn() |> as(c.administrator) |> post(path(c.application), body)
    assert %{"error" => "too_many_trusts", "message" => message} = json_response(conn, 409)
    assert message =~ "remove one first"
  end

  test "an id or an application the caller cannot set is refused", c do
    deployer = person_fixture()
    bind_role(deployer, "ehos.platform_operator", {:application, c.application.id})

    conn = c.conn |> as(deployer) |> post(path(c.application), Jason.encode!(@trust))

    assert json_response(conn, 403) == %{
             "error" => "forbidden",
             "message" =>
               "Setting and removing office's trusts needs ehos.role_binding.manage and ehos.application.deploy on it; seeing them needs either."
           }

    conn = build_conn() |> as(deployer) |> get(path(c.application))
    assert json_response(conn, 200) == %{"application" => "office", "trusts" => []}

    conn =
      build_conn() |> as(c.administrator) |> get("/api/v1/applications/nothing/deployment-trusts")

    assert json_response(conn, 404) == %{
             "error" => "not_found",
             "message" => "No application is named nothing, or it has no such trust in force."
           }

    conn =
      build_conn()
      |> as(c.administrator)
      |> delete(path(c.application) <> "/#{Ecto.UUID.generate()}")

    assert json_response(conn, 404) == %{
             "error" => "not_found",
             "message" => "No application is named office, or it has no such trust in force."
           }
  end

  test "no field the server sets can be sent", c do
    body =
      @trust
      |> Map.merge(%{"id" => Ecto.UUID.generate(), "created_by_id" => Ecto.UUID.generate()})
      |> Jason.encode!()

    conn = c.conn |> as(c.administrator) |> post(path(c.application), body)
    assert %{"trust" => trust} = json_response(conn, 201)
    assert trust["created_by_id"] == c.administrator.id
  end

  # D-222 (#2349): `ehosctl trust` warns as the console does: no run deploys until the
  # installation has a GitHub App to link the accounts that start them.
  @tag evidence: "D-222"
  test "a trust warns when the installation has no GitHub App", c do
    Hammox.stub(GitHubAppMock, :app, fn -> :none end)

    conn = c.conn |> as(c.administrator) |> post(path(c.application), Jason.encode!(@trust))

    assert %{"trust" => %{"warnings" => ["pull_requests", "no_github_app"]}} =
             json_response(conn, 201)

    conn = build_conn() |> as(c.administrator) |> get(path(c.application))

    assert %{"trusts" => [%{"warnings" => ["pull_requests", "no_github_app"]}]} =
             json_response(conn, 200)
  end

  defp mock_app do
    Hammox.stub(GitHubAppMock, :app, fn ->
      %GitHubApp{client_id: "Iv23liTrial0001", client_secret: "the-app-secret-0001"}
    end)
  end
end
