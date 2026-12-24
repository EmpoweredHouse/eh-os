defmodule EhosWeb.AgreementControllerTest do
  # P-4 (#374): the console's two agreements, an application's pages getting credentials for another
  # (D-70) and an application reading the people (D-81), through EHOS's API, decided and recorded
  # as the console decides and records them.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.People
  alias Ehos.Repo
  alias Ehos.SignIn

  @moduletag evidence: "P-4"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    mock_apply_application_ok()

    mock_apply_deployment_ok()

    %{admin: admin, administrator: administrator, target: target}
  end

  defp credential(person) do
    {:ok, %{token: token}} = ehos_credential(person)
    token
  end

  defp call(conn, person, method, path, body \\ nil) do
    conn
    |> put_req_header("authorization", "Bearer #{credential(person)}")
    |> put_req_header("content-type", "application/json")
    |> dispatch(@endpoint, method, path, body && Jason.encode!(body))
  end

  # Through the endpoint with these headers alone: Phoenix's `dispatch/5` needs a content type.
  defp unparsed(person, path, body, headers) do
    conn = Plug.Test.conn(:post, path, body)
    headers = [{"authorization", "Bearer #{credential(person)}"} | headers]
    @endpoint.call(%{conn | req_headers: headers}, @endpoint.init([]))
  end

  defp v2(name) do
    @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2(name)
  end

  defp deploy!(c, document),
    do: {:ok, _} = Deployments.deploy(c.admin, c.target, @image, Jason.encode!(document))

  defp refusals(action),
    do: Repo.all(from e in Event, where: e.action == ^action and e.outcome == :refused)

  defp allowed(action),
    do: Repo.all(from e in Event, where: e.action == ^action and e.outcome == :allowed)

  # The record of a decision, as either surface leaves it; `via` is the surface itself.
  defp kept(event),
    do:
      Map.take(event, [
        :actor_id,
        :action,
        :capability,
        :outcome,
        :reason,
        :application_id,
        :environment_id,
        :subject_id,
        :details
      ])

  describe "sign-in (D-70)" do
    setup c do
      deploy!(c, v2("tax") |> Map.put("ehos_yaml", "ehos.yaml/v2"))

      deploy!(
        c,
        v2("ledger")
        |> Map.put("ehos_yaml", "ehos.yaml/v2")
        |> Map.put("sign_in", %{"applications" => ["tax"]})
      )

      tax = Applications.get_application_by_name("tax")
      tax_side = person_fixture()

      bind_role(
        tax_side,
        "ehos.application_administrator",
        {:application, tax.id, c.target.id}
      )

      %{tax: tax, tax_side: tax_side}
    end

    test "lists a request, agrees to it and withdraws it, as the environment tab does", c do
      base = "/api/v1/applications/tax/environments/#{c.target.name}/sign-in"

      assert %{"requests" => [%{"client" => "ledger", "asks" => true, "agreed" => false}]} =
               c.conn |> call(c.tax_side, :get, base) |> json_response(200)

      assert %{"client" => "ledger", "agreed" => true} =
               build_conn() |> call(c.tax_side, :post, base <> "/ledger") |> json_response(200)

      assert %{"requests" => [%{"agreed" => true, "by" => by}]} =
               build_conn() |> call(c.tax_side, :get, base) |> json_response(200)

      assert by == c.tax_side.email

      assert %{"agreed" => false} =
               build_conn() |> call(c.tax_side, :delete, base <> "/ledger") |> json_response(200)

      assert [%Event{via: :api, outcome: :allowed}] =
               Repo.all(from e in Event, where: e.action == "sign_in.agree")
    end

    test "is refused and recorded as the environment tab refuses and records it", c do
      stranger = person_fixture()

      assert SignIn.Agreements.agree(Scope.for_person(stranger), "ledger", c.tax, c.target) ==
               {:error, :forbidden}

      [console] = refusals("sign_in.agree")

      conn =
        call(
          c.conn,
          stranger,
          :post,
          "/api/v1/applications/tax/environments/#{c.target.name}/sign-in/ledger"
        )

      assert %{
               "error" => "forbidden",
               "message" => "You cannot change the sign-in agreements of tax in " <> _
             } =
               json_response(conn, 403)

      [api] = refusals("sign_in.agree") -- [console]
      assert api.via == :api
      assert kept(api) == kept(console)
    end

    test "is 409 not_requested for a client that does not ask, 404 for an agreement not given, both recorded",
         c do
      base = "/api/v1/applications/tax/environments/#{c.target.name}/sign-in"

      assert %{"error" => "not_requested"} =
               c.conn |> call(c.tax_side, :post, base <> "/nobody") |> json_response(409)

      assert build_conn() |> call(c.tax_side, :delete, base <> "/ledger") |> json_response(404) ==
               %{
                 "error" => "not_found",
                 "message" => "The agreement or the environment does not exist."
               }

      assert [%Event{reason: "not_requested"}] = refusals("sign_in.agree")
      assert [%Event{reason: "not_found"}] = refusals("sign_in.withdraw")
    end

    # A name is not learnt by trying it: refused as one that exists, unrecorded, but for someone
    # who may deploy across the platform.
    test "a name that is none is refused as one that exists, and 404 only for a platform deployer",
         c do
      stranger = person_fixture()

      for path <- [
            "/api/v1/applications/nothing/environments/#{c.target.name}/sign-in/ledger",
            "/api/v1/applications/tax/environments/nowhere/sign-in/ledger"
          ] do
        assert %{
                 "error" => "forbidden",
                 "message" => "You cannot change the sign-in agreements of " <> _
               } =
                 build_conn() |> call(stranger, :post, path) |> json_response(403)

        assert %{"error" => "not_found"} =
                 build_conn() |> call(c.administrator, :post, path) |> json_response(404)
      end

      real = "/api/v1/applications/tax/environments/#{c.target.name}/sign-in/ledger"
      made_up = "/api/v1/applications/taz/environments/#{c.target.name}/sign-in/ledger"

      real_message = build_conn() |> call(stranger, :post, real) |> json_response(403)
      made_up_message = build_conn() |> call(stranger, :post, made_up) |> json_response(403)

      assert String.replace(real_message["message"], "tax", "taz") == made_up_message["message"]

      assert %{"error" => "forbidden", "message" => "Reading taz's sign-in" <> _} =
               build_conn()
               |> call(
                 stranger,
                 :get,
                 "/api/v1/applications/taz/environments/#{c.target.name}/sign-in"
               )
               |> json_response(403)
    end
  end

  describe "the people (D-81)" do
    setup c do
      deploy!(
        c,
        v2("ledger")
        |> Map.merge(%{"schema" => "ehos.manifest/v3", "ehos_yaml" => "ehos.yaml/v3"})
        |> put_in(["needs", "people"], "read")
      )

      :ok
    end

    test "lists a request, agrees to it and withdraws it, as the people page does", c do
      path = "/api/v1/applications/ledger/environments/#{c.target.name}/people"

      assert %{"requests" => [%{"application" => "ledger", "asks" => true, "agreed" => false}]} =
               c.conn
               |> call(c.administrator, :get, "/api/v1/people-agreements")
               |> json_response(200)

      assert %{"agreed" => true} =
               build_conn() |> call(c.administrator, :post, path) |> json_response(200)

      assert %{"requests" => [%{"agreed" => true}]} =
               build_conn()
               |> call(c.administrator, :get, "/api/v1/people-agreements")
               |> json_response(200)

      assert %{"agreed" => false} =
               build_conn() |> call(c.administrator, :delete, path) |> json_response(200)
    end

    @tag evidence: "D-259"
    test "takes both parts, up and down, with the record of the people page", c do
      deploy!(
        c,
        v2("ledger")
        |> Map.merge(%{"schema" => "ehos.manifest/v11", "ehos_yaml" => "ehos.yaml/v9"})
        |> put_in(["needs", "people"], %{"list" => "application", "capabilities" => "check"})
      )

      ledger = Applications.get_application_by_name("ledger")
      path = "/api/v1/applications/ledger/environments/#{c.target.name}/people"
      manager = Scope.for_person(c.administrator)

      # Each deployment in force there counts: one lists the company, the other checks.
      for {list, capabilities} <- [
            {"company", "check"},
            {"application", nil},
            {"application", "check"},
            {"company", nil}
          ] do
        assert build_conn()
               |> call(c.administrator, :post, path, %{list: list, capabilities: capabilities})
               |> json_response(200) == %{
                 "application" => "ledger",
                 "environment" => c.target.name,
                 "agreed" => true,
                 "list" => list,
                 "capabilities" => capabilities
               }

        assert %{
                 "requests" => [
                   %{
                     "asks" => true,
                     "asked" => %{"list" => "company", "capabilities" => "check"},
                     "agreed" => true,
                     "agreement" => %{"list" => ^list, "capabilities" => ^capabilities}
                   }
                 ]
               } =
                 build_conn()
                 |> call(c.administrator, :get, "/api/v1/people-agreements")
                 |> json_response(200)
      end

      # What an ehosctl older than the parts sends, which keeps them.
      assert %{"agreed" => true, "list" => "company", "capabilities" => nil} =
               build_conn() |> call(c.administrator, :post, path, %{}) |> json_response(200)

      made = allowed("people.agree")
      assert Enum.all?(made, &(&1.via == :api))

      {:ok, _} = People.Agreements.agree(manager, ledger.id, c.target.id, %{"list" => "company"})
      [console] = allowed("people.agree") -- made
      assert kept(console) in Enum.map(made, &kept/1)

      assert %{"agreed" => false, "list" => nil, "capabilities" => nil} =
               build_conn() |> call(c.administrator, :delete, path) |> json_response(200)
    end

    @tag evidence: "D-259"
    test "refuses a part wider than asked, and a request that is not the two parts", c do
      path = "/api/v1/applications/ledger/environments/#{c.target.name}/people"

      assert %{"error" => "wider_than_asked", "message" => wider} =
               c.conn
               |> call(c.administrator, :post, path, %{list: "company", capabilities: "check"})
               |> json_response(409)

      assert wider =~ "asks for less"

      for body <- [%{list: "all"}, %{lists: "application"}, %{capabilities: "check"}] do
        assert %{"error" => "invalid", "message" => invalid} =
                 build_conn()
                 |> call(c.administrator, :post, path, body)
                 |> json_response(422)

        assert invalid =~ "company or application"
      end

      # In the address too, where a part would otherwise be missed.
      assert build_conn()
             |> call(c.administrator, :post, path <> "?lists=application")
             |> json_response(422)

      # A body no parser read is not a request that names no part, which agrees to the company.
      for headers <- [[{"content-type", "text/plain"}], []] do
        conn = unparsed(c.administrator, path, ~s({"list": "application"}), headers)
        assert %{"error" => "invalid"} = json_response(conn, 422)
      end

      assert %{"requests" => [%{"agreed" => false, "agreement" => nil}]} =
               build_conn()
               |> call(c.administrator, :get, "/api/v1/people-agreements")
               |> json_response(200)
    end

    test "is refused and recorded as the people page refuses and records it", c do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")
      ledger = Applications.get_application_by_name("ledger")

      assert People.Agreements.agree(Scope.for_person(operator), ledger.id, c.target.id) ==
               {:error, :forbidden}

      [console] = refusals("people.agree")

      conn =
        call(
          c.conn,
          operator,
          :post,
          "/api/v1/applications/ledger/environments/#{c.target.name}/people"
        )

      assert %{
               "error" => "forbidden",
               "message" => "You cannot give or withdraw a people agreement." <> _
             } =
               json_response(conn, 403)

      [api] = refusals("people.agree") -- [console]
      assert api.via == :api
      assert kept(api) == kept(console)

      assert build_conn()
             |> call(operator, :get, "/api/v1/people-agreements")
             |> json_response(403) == %{
               "error" => "forbidden",
               "message" =>
                 "Reading which applications may read the people needs ehos.people.manage."
             }
    end

    # As the people page does: checked first, then every refusal recorded, a name that is none too.
    test "a name that is none is refused 403 to a stranger and 404 to a manager, both recorded",
         c do
      stranger = person_fixture()
      path = "/api/v1/applications/nothing/environments/#{c.target.name}/people"

      assert c.conn |> call(stranger, :post, path) |> json_response(403) == %{
               "error" => "forbidden",
               "message" =>
                 "You cannot give or withdraw a people agreement. Ask a person who manages role bindings for a role that grants ehos.people.manage."
             }

      assert build_conn() |> call(c.administrator, :post, path) |> json_response(404) == %{
               "error" => "not_found",
               "message" => "That application, environment or people agreement no longer exists."
             }

      assert [%Event{reason: "forbidden"}, %Event{reason: "not_found"}] =
               refusals("people.agree") |> Enum.sort_by(& &1.reason)

      assert build_conn()
             |> call(
               c.administrator,
               :delete,
               "/api/v1/applications/ledger/environments/#{c.target.name}/people"
             )
             |> json_response(404) == %{
               "error" => "not_found",
               "message" => "That application, environment or people agreement no longer exists."
             }

      assert [%Event{reason: "not_found"}] = refusals("people.withdraw")
    end
  end

  # D-98, #654: another application's preview holds nothing of this one, so it is answered as an
  # environment that is none, as the console never offers it.
  test "another application's preview is none of this one's, for its sign-in and its people", c do
    # #771: an application of this module's own beside ledger, whose module group this is.
    office =
      submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), "office2")).application_id

    submit_manifest!(c.administrator, v2("ledger"))

    {:ok, template} = Templates.create(c.admin, %{"name" => "sandbox"})
    preview = environment_fixture()
    expires = DateTime.utc_now() |> DateTime.add(3600) |> DateTime.truncate(:second)

    Repo.update_all(from(e in Environment, where: e.id == ^preview.id),
      set: [application_id: office, expires_at: expires, template_id: template.id]
    )

    base = "/api/v1/applications/ledger/environments/#{preview.name}"

    assert %{"error" => "not_found"} =
             c.conn |> call(c.administrator, :get, base <> "/sign-in") |> json_response(404)

    assert build_conn() |> call(c.administrator, :post, base <> "/people") |> json_response(404) ==
             %{
               "error" => "not_found",
               "message" => "That application, environment or people agreement no longer exists."
             }
  end
end
