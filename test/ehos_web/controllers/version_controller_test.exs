defmodule EhosWeb.VersionControllerTest do
  # Stage 7, step 9 (#340): an application's versions and a review through EHOS's API, with the
  # application page's checks, records and sentences; and the activation route D-154 retired.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Environments.Environment
  alias Ehos.Environments.Templates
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
    test "shows what a version changes against what is in force", c do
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
      assert review["diff"]["roles_added"] == ["office.accountant"]
      assert [%{"name" => "office.accountant"}] = review["described"]["roles_added"]

      {:ok, _in_force} =
        put_in_force(Scope.for_person(c.administrator), c.version, c.staging)

      later = grown(c.administrator)

      assert %{"review" => %{"in_force" => in_force, "diff" => diff}} =
               c.conn |> review(c.administrator, later, c.staging.name) |> json_response(200)

      assert in_force == c.version.digest
      assert diff["roles_grown"] == %{"office.accountant" => ["office.close_month"]}
      assert diff["grants_widened"] == %{} and diff["grants_narrowed"] == %{}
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
      {:ok, _} = put_in_force(Scope.for_person(c.administrator), in_force, c.staging)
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

    test "refuses someone who may not review there, recorded, whatever the names", c do
      unknown = %{c.version | digest: "sha256:" <> String.duplicate("0", 64)}

      for {version, environment} <- [{c.version, c.staging.name}, {unknown, "nowhere"}] do
        assert %{"error" => "forbidden", "message" => message} =
                 c.conn |> review(c.nobody, version, environment) |> json_response(403)

        assert message == EhosWeb.VersionController.refusal(:forbidden)
      end

      # The record keeps what was given, a digest that names no version included.
      assert [known, given] = rows("manifest.review", :refused)
      assert known.via == :api and known.environment_id == c.staging.id
      assert given.details["digest"] == unknown.digest
      assert given.details["environment"] == "nowhere"
    end

    # D-98, #647: another application's ephemeral environment, whatever digest is given.
    @tag evidence: "D-98"
    test "refuses another application's ephemeral environment, recorded", c do
      other = submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), "payroll8"))
      theirs = environment_fixture()

      {:ok, template} =
        Templates.create(Scope.for_person(c.administrator), %{
          "name" => "sandbox-#{System.unique_integer([:positive])}"
        })

      Repo.update_all(from(e in Environment, where: e.id == ^theirs.id),
        set: [
          application_id: other.application_id,
          expires_at: DateTime.add(DateTime.utc_now(:second), 3600),
          template_id: template.id
        ]
      )

      unknown = %{c.version | digest: "sha256:" <> String.duplicate("0", 64)}

      for version <- [c.version, unknown] do
        assert c.conn |> review(c.administrator, version, theirs.name) |> json_response(409) ==
                 %{
                   "error" => "not_its_environment",
                   "message" => EhosWeb.VersionController.refusal(:not_its_environment)
                 }
      end

      assert [_, _] = rows("manifest.review", :refused)
    end

    test "answers a version or an environment that does not exist, to someone allowed", c do
      unknown = %{c.version | digest: "sha256:" <> String.duplicate("0", 64)}

      # An environment's id is not its name.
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

  # D-154: nobody puts a version in force by hand; the route answers so for one release.
  describe "activating" do
    @tag evidence: "D-154"
    test "is refused to anyone, names the deployment and the promotion, and changes nothing", c do
      for person <- [c.administrator, c.nobody] do
        body = %{environment: c.staging.name, replacing: nil}

        assert c.conn |> activate(person, c.version, body) |> json_response(410) == %{
                 "error" => "deployment_required",
                 "message" => EhosWeb.VersionController.deployment_required()
               }
      end

      assert EhosWeb.VersionController.deployment_required() =~ "ehosctl deploy"
      refute Applications.version_in_force(c.application, c.staging)

      assert rows("manifest.activate", :allowed) == [] and
               rows("manifest.activate", :refused) == []
    end
  end
end
