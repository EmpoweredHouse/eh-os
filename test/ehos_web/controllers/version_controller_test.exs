defmodule EhosWeb.VersionControllerTest do
  # Stage 7, step 9 (#340): an application's versions, a review and an activation through EHOS's
  # API, with the application page's checks, records and sentences.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Repo

  @moduletag evidence: "D-32"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)

    %{
      administrator: administrator,
      version: version,
      application: Applications.get_application_by_name("office"),
      staging: environment_fixture(),
      nobody: person_fixture()
    }
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  defp rows(action, outcome) do
    Repo.all(
      from e in Event,
        where: e.action == ^action and e.outcome == ^outcome,
        order_by: e.occurred_at
    )
  end

  # A later version of office: its accountant may also do what a new capability does.
  defp grown(administrator) do
    document = manifest_fixture()
    [first | _] = document["capabilities"]
    added = %{first | "name" => "office.close_month", "command" => "close_month"}

    document
    |> Map.update!("capabilities", &[added | &1])
    |> Map.update!("roles", fn [role] ->
      [%{role | "capabilities" => ["office.close_month" | role["capabilities"]]}]
    end)
    |> then(&submit_manifest!(administrator, &1))
  end

  defp review(conn, person, version, environment) do
    conn
    |> as(person)
    |> get(
      ~p"/api/v1/applications/office/versions/#{version.digest}/review?environment=#{environment}"
    )
  end

  defp activate(conn, person, version, body) do
    conn
    |> as(person)
    |> post(~p"/api/v1/applications/office/versions/#{version.digest}/activate", body)
  end

  # A deployment in force in staging that reaches a host office's version does not name (D-135).
  defp reaching_a_host(c) do
    Repo.insert!(%Ehos.Deployments.Deployment{
      application_id: c.application.id,
      environment_id: c.staging.id,
      manifest_version_id: c.version.id,
      image: "ghcr.io/empoweredhouse/office@sha256:" <> String.duplicate("a", 64),
      image_digest: "sha256:" <> String.duplicate("a", 64),
      manifest_digest: c.version.digest,
      authority_digest: c.version.authority_digest,
      names: [],
      object: "office-" <> c.staging.name,
      deployed_by_id: c.administrator.id,
      state: :active,
      spec: %{"egress" => [%{"host" => "registry.example.org", "port" => 443}]}
    })
  end

  describe "listing the versions" do
    test "lists the versions with their roles, and each environment with what is in force", c do
      assert %{"application" => "office", "versions" => [listed], "environments" => envs} =
               c.conn
               |> as(c.administrator)
               |> get(~p"/api/v1/applications/office/versions")
               |> json_response(200)

      assert listed["digest"] == c.version.digest

      assert [%{"name" => "office.accountant", "capabilities" => [_ | _], "may_grant" => []}] =
               listed["roles"]

      assert %{"name" => c.staging.name, "in_force" => nil} in envs
    end

    @tag evidence: "D-135"
    test "gives each version's hosts outside the installation, empty for none", c do
      {:ok, _ledger, _} =
        Applications.submit_manifest(
          Scope.for_person(c.administrator),
          File.read!("test/support/fixtures/manifests/ledger.v2.json")
          |> Jason.decode!()
          |> Map.merge(%{"schema" => "ehos.manifest/v6", "ehos_yaml" => "ehos.yaml/v5"})
          |> put_in(["needs", "egress"], [%{"host" => "registry.example.org"}])
          |> rename_manifest_v2("registry-user")
          |> Jason.encode!()
        )

      assert %{"versions" => [listed]} =
               c.conn
               |> as(c.administrator)
               |> get(~p"/api/v1/applications/registry-user/versions")
               |> json_response(200)

      assert listed["egress"] == ["registry.example.org:443"]

      assert %{"versions" => [office]} =
               c.conn
               |> as(c.administrator)
               |> get(~p"/api/v1/applications/office/versions")
               |> json_response(200)

      assert office["egress"] == []
    end

    test "tells an unknown application only to someone who could see every application", c do
      assert %{"error" => "not_found"} =
               c.conn
               |> as(c.administrator)
               |> get(~p"/api/v1/applications/nothing-here/versions")
               |> json_response(404)

      for name <- ["nothing-here", "office"] do
        assert %{"error" => "forbidden"} =
                 c.conn
                 |> as(c.nobody)
                 |> get(~p"/api/v1/applications/#{name}/versions")
                 |> json_response(403)
      end

      assert [unknown, known] = rows("manifest.read", :refused)
      assert unknown.details["application"] == "nothing-here"
      assert known.application_id == c.application.id
      assert known.reason == "missing_capability" and known.via == :api
    end
  end

  describe "reviewing" do
    test "shows what activating a version would change against what is in force", c do
      assert %{"review" => review} =
               c.conn |> review(c.administrator, c.version, c.staging.name) |> json_response(200)

      assert %{
               "application" => "office",
               "environment" => environment,
               "version" => digest,
               "in_force" => nil,
               "authority" => "changed"
             } = review

      assert environment == c.staging.name and digest == c.version.digest
      assert review["hosts_kept"] == true
      assert review["diff"]["roles_added"] == ["office.accountant"]
      assert [%{"name" => "office.accountant"}] = review["described"]["roles_added"]

      {:ok, _in_force} =
        Applications.activate(Scope.for_person(c.administrator), c.version, c.staging)

      later = grown(c.administrator)

      assert %{"review" => %{"in_force" => in_force, "diff" => diff}} =
               c.conn |> review(c.administrator, later, c.staging.name) |> json_response(200)

      assert in_force == c.version.digest
      assert diff["roles_grown"] == %{"office.accountant" => ["office.close_month"]}
      assert diff["grants_widened"] == %{} and diff["grants_narrowed"] == %{}
    end

    # D-135 (#902): only a deployment changes the hosts an application reaches there.
    @tag evidence: "D-135"
    test "says when the version would change the hosts of the deployment in force", c do
      reaching_a_host(c)

      assert %{"review" => %{"hosts_kept" => false}} =
               c.conn |> review(c.administrator, c.version, c.staging.name) |> json_response(200)
    end

    # #722: the accountant's rule, unchanged, names a client role that grows.
    @tag evidence: "D-112"
    test "says who may grant a role that grows under a rule that does not change", c do
      ruled = fn client_capabilities ->
        manifest_fixture()
        |> update_in(["roles"], fn roles ->
          roles ++
            [
              %{
                "name" => "office.client",
                "label" => "Klient",
                "capabilities" => client_capabilities
              }
            ]
        end)
        |> put_in(["roles", Access.at(0), "may_grant"], ["office.client"])
        |> as_v5()
        |> then(&submit_manifest!(c.administrator, &1))
      end

      in_force = ruled.(["office.open_month"])
      {:ok, _} = Applications.activate(Scope.for_person(c.administrator), in_force, c.staging)
      grown = ruled.(["office.open_month", "office.retrigger_verification"])

      assert %{"review" => %{"diff" => diff, "described" => described}} =
               c.conn |> review(c.administrator, grown, c.staging.name) |> json_response(200)

      assert diff["grants_widened"] == %{}

      assert described["grantable_grown"] == [
               %{
                 "role" => "office.client",
                 "granted_by" => ["office.accountant"],
                 "gains" => ["office.retrigger_verification"],
                 "may_grant" => []
               }
             ]
    end

    test "refuses someone who may not activate there, recorded, whatever the names", c do
      unknown = %{c.version | digest: "sha256:" <> String.duplicate("0", 64)}

      for {version, environment} <- [{c.version, c.staging.name}, {unknown, "nowhere"}] do
        assert %{"error" => "forbidden", "message" => message} =
                 c.conn |> review(c.nobody, version, environment) |> json_response(403)

        assert message == EhosWeb.ApplicationLive.refusal({:forbidden, "review"})
      end

      # The record keeps what was given, a digest that names no version included.
      assert [known, given] = rows("manifest.review", :refused)
      assert known.via == :api and known.environment_id == c.staging.id
      assert given.details["digest"] == unknown.digest
      assert given.details["environment"] == "nowhere"
    end

    test "answers a version or an environment that does not exist, to someone allowed", c do
      unknown = %{c.version | digest: "sha256:" <> String.duplicate("0", 64)}

      # An environment's id is not its name, here as in an activation.
      for {version, environment} <- [
            {unknown, c.staging.name},
            {c.version, "nowhere"},
            {c.version, c.staging.id}
          ] do
        assert %{"error" => "not_found"} =
                 c.conn |> review(c.administrator, version, environment) |> json_response(404)
      end

      assert %{"error" => "invalid"} =
               c.conn
               |> as(c.administrator)
               |> get(~p"/api/v1/applications/office/versions/#{c.version.digest}/review")
               |> json_response(422)
    end
  end

  describe "activating" do
    test "puts the version in force where the one reviewed is still in force, recorded", c do
      body = %{environment: c.staging.name, replacing: nil}

      assert %{"in_force" => %{"version" => digest, "environment" => environment}} =
               c.conn |> activate(c.administrator, c.version, body) |> json_response(200)

      assert digest == c.version.digest and environment == c.staging.name
      assert Applications.version_in_force(c.application, c.staging).id == c.version.id

      assert [%Event{via: :api, details: %{"digest" => ^digest}}] =
               rows("manifest.activate", :allowed)

      later = grown(c.administrator)
      body = %{environment: c.staging.name, replacing: c.version.digest}

      assert %{"in_force" => _} =
               c.conn |> activate(c.administrator, later, body) |> json_response(200)
    end

    test "refuses an activation after the version in force changed since the review", c do
      {:ok, _in_force} =
        Applications.activate(Scope.for_person(c.administrator), c.version, c.staging)

      later = grown(c.administrator)

      body = %{environment: c.staging.name, replacing: nil}

      assert %{"error" => "changed", "message" => message} =
               c.conn |> activate(c.administrator, later, body) |> json_response(409)

      assert message =~ "changed after the review"

      assert Applications.version_in_force(c.application, c.staging).id == c.version.id
    end

    # D-135 (#902): only a deployment changes the hosts an application reaches there.
    @tag evidence: "D-135"
    test "refuses an activation that would change the hosts of the deployment in force", c do
      reaching_a_host(c)

      body = %{environment: c.staging.name, replacing: nil}

      assert %{"error" => "hosts_not_deployed", "message" => message} =
               c.conn |> activate(c.administrator, c.version, body) |> json_response(409)

      assert message =~ "deploy that version instead"
      refute Applications.version_in_force(c.application, c.staging)
    end

    test "needs replacing, so an activation says what it replaces", c do
      # A digest of no version, such as the short one the console shows, was never in force:
      # `changed` would send the caller to review again, which would not change it.
      short = String.slice(c.version.digest, 0, 19)

      for body <- [
            %{environment: c.staging.name},
            %{environment: c.staging.name, replacing: 1},
            %{environment: c.staging.name, replacing: short},
            %{replacing: nil}
          ] do
        assert %{"error" => "invalid"} =
                 c.conn |> activate(c.administrator, c.version, body) |> json_response(422)
      end

      assert rows("manifest.activate", :allowed) == []

      # The short digest reached the decision: it is recorded refused, with what was given.
      assert [%Event{reason: "unknown_replacing", details: details}] =
               rows("manifest.activate", :refused)

      assert details["replacing"] == short and details["digest"] == c.version.digest
    end

    test "refuses someone who may not activate there before the version is looked up", c do
      unknown = %{c.version | digest: "sha256:" <> String.duplicate("0", 64)}

      for version <- [c.version, unknown] do
        body = %{environment: c.staging.name, replacing: nil}

        assert %{"error" => "forbidden"} =
                 c.conn |> activate(c.nobody, version, body) |> json_response(403)
      end

      assert [first, second] = rows("manifest.activate", :refused)
      assert first.details["digest"] == c.version.digest
      assert second.details["digest"] == unknown.digest
      assert first.environment_id == c.staging.id
    end

    test "answers a version or an environment that does not exist, to someone allowed", c do
      unknown = %{c.version | digest: "sha256:" <> String.duplicate("0", 64)}

      for {version, environment} <- [{unknown, c.staging.name}, {c.version, "nowhere"}] do
        body = %{environment: environment, replacing: nil}

        assert %{"error" => "not_found"} =
                 c.conn |> activate(c.administrator, version, body) |> json_response(404)
      end
    end
  end
end
