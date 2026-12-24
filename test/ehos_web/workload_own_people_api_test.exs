defmodule EhosWeb.WorkloadOwnPeopleAPITest do
  # D-259, through the endpoints: an application whose ehos.yaml/v9 says whose people it lists
  # takes a credential of its own, as one that asks `people: read` does. An agreement has no parts
  # yet, so it reads nobody, by list or by id, and nobody can agree to it.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Credentials
  alias Ehos.Deployments
  alias Ehos.Operator.Workload, as: OperatorWorkload
  alias Ehos.People.Agreements
  alias Ehos.Repo
  alias Ehos.SignIn.{ClientsImpl, ClientsMock, Token}
  alias Ehos.Workloads

  @moduletag evidence: "D-259"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"

  @asked [
    %{"list" => "application"},
    %{"list" => "application", "capabilities" => "check"},
    %{"list" => "company"},
    %{"list" => "company", "capabilities" => "check"}
  ]

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    mock_apply_application_ok()
    mock_apply_deployment_ok()
    mock_fetch_from_deployments()

    %{admin: Scope.for_person(administrator), target: target}
  end

  for {people, index} <- Enum.with_index(@asked) do
    describe "a workload that asks for #{inspect(people)}" do
      @people people
      @index index

      test "gets its key and a credential, and is refused every reading of the people", c do
        c = deployed(c, @people, @index)
        token = credential(c)

        {:ok, claims} = Credentials.verify(token, "ehos")
        workload = Workloads.get(c.application_id, c.target.id)
        assert {claims["sub"], claims["cap"]} == {workload.id, []}

        assert_reads_nobody(c, token)

        assert [_list, _in, _person] =
                 refused = events("person.read", :refused)

        assert Enum.all?(refused, &(&1.actor_id == workload.id))
      end

      test "is not listed as asking, and an agreement to it is refused", c do
        c = deployed(c, @people, @index)

        assert Agreements.requests(c.admin) == {:ok, []}

        assert Agreements.agree(c.admin, c.application_id, c.target.id) ==
                 {:error, :not_requested}

        assert [%{reason: "not_requested"}] = events("people.agree", :refused)
        # What the console and the API answer: it asks, in a form EHOS does not accept yet.
        assert EhosWeb.PeopleLive.reading_refusal(:not_requested) =~
                 "form of ehos.yaml/v9 for now"

        assert_reads_nobody(c, credential(c))
      end
    end
  end

  for {people, index} <- Enum.with_index(@asked, 1) do
    @people people
    @index index

    test "an agreement to the old form opens nothing to one that asks for #{inspect(people)}",
         c do
      c = deployed(c, "read", 5)
      {:ok, _agreement} = Agreements.agree(c.admin, c.application_id, c.target.id)
      assert c |> credential() |> api(~p"/api/v1/people") |> json_response(200)

      c = deployed(c, @people, @index)
      assert_reads_nobody(c, credential(c))

      # The agreement stands, asked for no longer, so a people manager still sees it and can
      # withdraw it.
      assert {:ok, [%{asks: false, agreement: %{}}]} = Agreements.requests(c.admin)

      # A deployment in the old form reads again, as before.
      c = deployed(c, "read", 6)
      assert c |> credential() |> api(~p"/api/v1/people") |> json_response(200)
    end
  end

  defp assert_reads_nobody(c, token) do
    for path <- [
          ~p"/api/v1/people",
          ~p"/api/v1/people?in=application",
          ~p"/api/v1/people/#{c.admin.person.id}"
        ] do
      assert %{"error" => "forbidden"} = token |> api(path) |> json_response(403)
    end
  end

  # Deployed, and active with the key the operator reports for the spec it was given.
  defp deployed(c, people, index) do
    {schema, ehos_yaml} =
      if people == "read",
        do: {"ehos.manifest/v3", "ehos.yaml/v3"},
        else: {"ehos.manifest/v11", "ehos.yaml/v9"}

    document =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> Map.delete("sign_in")
      |> Map.merge(%{"schema" => schema, "ehos_yaml" => ehos_yaml})
      |> put_in(["needs", "people"], people)
      |> Jason.encode!()

    image =
      "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate(Integer.to_string(index), 64)

    {:ok, deployment} = Deployments.deploy(c.admin, c.target, image, document)
    {private, public} = key(deployment.spec)
    reconcile(deployment, public)

    Map.merge(c, %{
      application_id: deployment.application_id,
      private: private,
      client_id: "ledger/#{c.target.name}"
    })
  end

  # A key as the operator makes it for `spec`: its private JWK, and the public half it reports.
  defp key(spec) do
    {:ok, workload} =
      OperatorWorkload.from_deployment(%{
        "spec" => Map.drop(spec, ["data", "migrate", "seed"])
      })

    assert OperatorWorkload.client?(workload)
    json = OperatorWorkload.sign_in_key(workload)["stringData"]["client.jwk"]
    {:ok, public} = OperatorWorkload.public_key(json)
    {Jason.decode!(json), public}
  end

  defp reconcile(deployment, public) do
    Deployments.reconcile(
      %{
        deployment.object => %{
          "metadata" => %{"name" => deployment.object, "generation" => 1},
          "spec" => deployment.spec,
          "status" => %{
            "deployment" => deployment.id,
            "image" => deployment.image_digest,
            "clientKey" => public,
            "conditions" => [
              %{"type" => "Available", "status" => "True", "reason" => "Available"},
              %{"type" => "Progressing", "status" => "True", "reason" => "Done", "message" => "."}
            ]
          }
        }
      },
      pending_after: 30_000
    )
  end

  defp credential(c) do
    now = System.os_time(:second)

    claims = %{
      "iss" => c.client_id,
      "sub" => c.client_id,
      "aud" => Credentials.issuer() <> Token.path(),
      "jti" => Ecto.UUID.generate(),
      "iat" => now,
      "exp" => now + 60
    }

    {_modules, assertion} =
      c.private
      |> JOSE.JWK.from_map()
      |> JOSE.JWT.sign(%{"alg" => "Ed25519", "kid" => c.private["kid"]}, claims)
      |> JOSE.JWS.compact()

    form = %{
      "grant_type" => "client_credentials",
      "client_assertion_type" => @assertion_type,
      "client_assertion" => assertion
    }

    body =
      build_conn()
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> post(~p"/oauth/token", URI.encode_query(form))
      |> json_response(200)

    body["access_token"]
  end

  defp api(token, path),
    do: build_conn() |> put_req_header("authorization", "Bearer #{token}") |> get(path)

  defp events(action, outcome),
    do: Repo.all(from e in Event, where: e.action == ^action and e.outcome == ^outcome)

  # The clients of sign-in are those the deployments make, as in a release.
  defp mock_fetch_from_deployments,
    do: stub(ClientsMock, :fetch, &ClientsImpl.fetch/1)
end
