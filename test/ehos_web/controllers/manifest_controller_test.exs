defmodule EhosWeb.ManifestControllerTest do
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Credentials
  alias Ehos.Credentials.Keys
  alias Ehos.Repo

  @moduletag evidence: "D-32"

  @path "/api/v1/applications/manifests"

  defp credential(person, audience \\ :ehos) do
    # D-131: EHOS's API is for someone let in, as an invitation lets them in.
    Ehos.Authority.bind_member(person)
    {:ok, %{token: token}} = Credentials.issue(Scope.for_person(person), audience)
    token
  end

  defp submit(conn, token, document) do
    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
    # D-250: a body past 64 KiB says its length, as a client's does.
    |> put_req_header("content-length", Integer.to_string(byte_size(document)))
    |> post(@path, document)
  end

  defp registrar do
    person = person_fixture()
    bind_role(person, "ehos.administrator")
    person
  end

  defp latest_submission do
    Repo.one(
      from e in Event,
        where: e.action == "manifest.submit",
        order_by: [desc: e.occurred_at],
        limit: 1
    )
  end

  describe "with a credential for EHOS's API" do
    # D-175: the route applications use registers a utility service, from a manifest that offers
    # nothing, and the versions it lists say its kind.
    @tag evidence: "D-175"
    test "registers a utility service, and refuses a manifest of the other kind under its name",
         %{conn: conn} do
      person = registrar()
      name = "invoice-pdf-#{System.unique_integer([:positive])}"

      service =
        Jason.encode!(%{
          "schema" => "ehos.manifest/v9",
          "ehos_yaml" => "ehos.yaml/v8",
          "kind" => "service",
          "application" => name,
          "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
        })

      assert %{"application" => ^name, "outcome" => "created"} =
               conn |> submit(credential(person), service) |> json_response(201)

      assert %{"application" => ^name, "kind" => "service", "versions" => [%{"roles" => []}]} =
               build_conn()
               |> put_req_header("authorization", "Bearer #{credential(person)}")
               |> get(~p"/api/v1/applications/#{name}/versions")
               |> json_response(200)

      application = manifest_fixture() |> rename_manifest(name) |> Jason.encode!()

      assert build_conn() |> submit(credential(person), application) |> json_response(422) == %{
               "error" => "invalid",
               "message" => "The manifest is refused.",
               "reasons" => [
                 "kind: #{name} is registered as a utility service, and the manifest is an " <>
                   "application's. A registered name never changes its kind"
               ]
             }
    end

    test "records a new version, and the same document again creates nothing", %{conn: conn} do
      person = registrar()
      document = Jason.encode!(manifest_fixture())

      conn = submit(conn, credential(person), document)

      assert %{"application" => "office", "digest" => "sha256:" <> _, "outcome" => "created"} =
               json_response(conn, 201)

      again = submit(build_conn(), credential(person), document)
      assert %{"outcome" => "known"} = json_response(again, 200)

      assert %Event{outcome: :allowed, via: :api, actor_id: actor} = latest_submission()
      assert actor == person.id
    end

    test "is refused, and recorded, without ehos.application.register", %{conn: conn} do
      grace = person_fixture()

      conn = submit(conn, credential(grace), Jason.encode!(manifest_fixture()))

      assert %{"error" => "forbidden", "message" => detail} = json_response(conn, 403)
      assert detail =~ "ehos.application.register"

      assert %Event{outcome: :refused, reason: "forbidden", via: :api, actor_id: actor} =
               latest_submission()

      assert actor == grace.id
    end

    @tag evidence: "D-50"
    test "refuses a caller without ehos.application.register anywhere before reading the document",
         %{conn: conn} do
      grace = person_fixture()
      chosen = String.duplicate("x", 100_000)
      document = Jason.encode!(Map.put(manifest_fixture(), chosen, true))

      conn = submit(conn, credential(grace), document)

      assert %{"error" => "forbidden", "message" => detail} = json_response(conn, 403)
      assert detail =~ "ehos.application.register"

      assert %Event{outcome: :refused, reason: "forbidden", details: details} =
               latest_submission()

      refute Map.has_key?(details, "refusals")
      refute Jason.encode!(details) =~ "xxxx"
    end

    @tag evidence: "D-50"
    test "refuses before reading the document a caller who holds the capability in one environment only",
         %{conn: conn} do
      version = submit_manifest!(registrar())
      environment = environment_fixture()
      grace = person_fixture()

      bind_role(
        grace,
        "ehos.application_administrator",
        {:application, version.application_id, environment.id}
      )

      conn = submit(conn, credential(grace), "{not json")

      assert json_response(conn, 403)
      assert %Event{reason: "forbidden", details: details} = latest_submission()
      refute Map.has_key?(details, "refusals")
    end

    test "refuses, and records, a document that is not a manifest, naming why", %{conn: conn} do
      conn = submit(conn, credential(registrar()), "{not json")

      assert %{"error" => "invalid", "reasons" => [reason]} = json_response(conn, 422)
      assert reason =~ "not JSON"
      assert %Event{outcome: :refused, reason: "invalid", via: :api} = latest_submission()
    end

    # D-49: a refusal's reasons quote the manifest, and its row is jsonb, which cannot hold a NUL.
    @tag evidence: "FM-21"
    test "refuses, and records, a manifest whose refused value holds a NUL", %{conn: conn} do
      document =
        manifest_fixture()
        |> put_in(["capabilities", Access.at(0), "principals"], ["x\u0000"])
        |> Jason.encode!()

      conn = submit(conn, credential(registrar()), document)

      assert %{"error" => "invalid", "reasons" => [reason]} = json_response(conn, 422)
      assert reason =~ "NUL character"

      assert %Event{outcome: :refused, reason: "invalid", via: :api, details: details} =
               latest_submission()

      assert details["refusals"] == [reason]
    end

    test "takes the document whatever content type it is sent as", %{conn: conn} do
      conn =
        conn
        |> put_req_header("authorization", "Bearer #{credential(registrar())}")
        |> put_req_header("content-type", "multipart/form-data; boundary=x")
        |> post(@path, Jason.encode!(manifest_fixture()))

      assert %{"outcome" => "created"} = json_response(conn, 201)
      assert %Event{outcome: :allowed, via: :api} = latest_submission()
    end

    test "refuses a body larger than a manifest may be", %{conn: conn} do
      too_large = String.duplicate(" ", Ehos.Applications.max_manifest_bytes() + 1)

      conn = submit(conn, credential(registrar()), too_large)

      assert json_response(conn, 413) == %{
               "error" => "too_large",
               "message" => "The document is larger than 1048576 bytes."
             }
    end
  end

  describe "without an acceptable credential" do
    test "asks for one when none is sent", %{conn: conn} do
      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> post(@path, Jason.encode!(manifest_fixture()))

      assert json_response(conn, 401)
      assert get_resp_header(conn, "www-authenticate") == [~s(Bearer realm="ehos")]
      assert latest_submission() == nil
    end

    test "refuses a credential for an application, which proves nothing to EHOS", %{conn: conn} do
      administrator = registrar()
      version = submit_manifest!(administrator)
      staging = environment_fixture()
      {:ok, _} = put_in_force(Scope.for_person(administrator), version, staging)
      grace = person_fixture()
      bind_role(grace, "office.accountant", {:application, version.application_id, staging.id})

      token = credential(grace, {:application, version.application_id, staging.id})
      conn = submit(conn, token, Jason.encode!(manifest_fixture()))

      assert json_response(conn, 401)

      assert get_resp_header(conn, "www-authenticate") == [
               ~s(Bearer realm="ehos", error="invalid_token", error_description="wrong_audience")
             ]
    end

    test "refuses a credential signed by a key EHOS does not hold", %{conn: conn} do
      %{kid: kid, jwk: jwk} = Keys.generate().current
      {_modules, map} = JOSE.JWK.to_map(jwk)
      now = System.os_time(:second)

      claims = %{
        "iss" => Credentials.issuer(),
        "sub" => registrar().id,
        "aud" => "ehos",
        "exp" => now + 600
      }

      {:ok, forged, _claims} =
        Joken.encode_and_sign(claims, Joken.Signer.create("Ed25519", map, %{"kid" => kid}))

      conn = submit(conn, forged, Jason.encode!(manifest_fixture()))

      assert json_response(conn, 401)
      assert [challenge] = get_resp_header(conn, "www-authenticate")
      assert challenge =~ ~s(error_description="unknown_key")
    end

    @tag evidence: "FM-21"
    test "refuses, and records, the credential of a person disabled since it was issued", %{
      conn: conn
    } do
      person = registrar()
      token = credential(person)
      {:ok, %{"jti" => jti}} = Joken.peek_claims(token)

      person
      |> Ecto.Changeset.change(disabled_at: DateTime.utc_now(:second))
      |> Repo.update!()

      conn = submit(conn, token, Jason.encode!(manifest_fixture()))

      assert json_response(conn, 401)
      assert [challenge] = get_resp_header(conn, "www-authenticate")
      assert challenge =~ ~s(error_description="disabled")

      assert [%Event{outcome: :refused, reason: "disabled", via: :api} = row] =
               Repo.all(from e in Event, where: e.action == "api.call")

      assert {row.actor_id, row.subject_id} == {person.id, person.id}
      assert row.details == %{"jti" => jti, "request" => "POST #{@path}"}

      assert latest_submission() == nil
    end

    @tag evidence: "D-39"
    test "keeps a disabled person's request path only as far as an id would go", %{conn: conn} do
      person = registrar()
      token = credential(person)

      person
      |> Ecto.Changeset.change(disabled_at: DateTime.utc_now(:second))
      |> Repo.update!()

      # The router matches the path whatever its empty segments; the request's path keeps them.
      padded = "/api/v1" <> String.duplicate("/", 10_000) <> "applications/manifests"

      conn =
        conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> put_req_header("content-type", "application/json")
        |> post(padded, Jason.encode!(manifest_fixture()))

      assert json_response(conn, 401)

      assert [%Event{details: %{"request" => request}}] =
               Repo.all(from e in Event, where: e.action == "api.call")

      assert String.starts_with?(request, "POST /api/v1//")
      assert String.length(request) <= 64
    end

    test "refuses a credential whose subject is nobody, as unknown_principal, with no row", %{
      conn: conn
    } do
      {:ok, claims} = registrar() |> credential() |> Joken.peek_claims()
      %{current: %{signer: signer}} = Keys.get()

      {:ok, token, _claims} =
        Joken.encode_and_sign(%{claims | "sub" => Ecto.UUID.generate()}, signer)

      conn = submit(conn, token, Jason.encode!(manifest_fixture()))

      assert json_response(conn, 401)
      assert [challenge] = get_resp_header(conn, "www-authenticate")
      assert challenge =~ ~s(error_description="unknown_principal")
      assert Repo.all(from e in Event, where: e.action in ["api.call", "manifest.submit"]) == []
    end

    test "refuses another scheme and a malformed header", %{conn: conn} do
      for header <- ["Basic dXNlcjpwYXNz", "Bearer", "Bearer "] do
        conn =
          conn
          |> put_req_header("authorization", header)
          |> put_req_header("content-type", "application/json")
          |> post(@path, "{}")

        assert get_resp_header(conn, "www-authenticate") == [~s(Bearer realm="ehos")]
        assert json_response(conn, 401)
      end
    end
  end
end
