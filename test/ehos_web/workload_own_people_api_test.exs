defmodule EhosWeb.WorkloadOwnPeopleAPITest do
  # D-259, through the endpoints: an application whose ehos.yaml/v9 says whose people it lists
  # takes a credential of its own, as one that asks `people: read` does, and names the list it wants
  # in each request. It is given that list as far as a people manager agreed, or refused, and never
  # given another.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Agents
  alias Ehos.Audit.Event
  alias Ehos.Credentials
  alias Ehos.Deployments
  alias Ehos.EnvironmentLifecycle
  alias Ehos.Environments
  alias Ehos.Environments.Templates
  alias Ehos.Operator.Workload, as: OperatorWorkload
  alias Ehos.People.{Agreements, Parts}
  alias Ehos.Repo
  alias Ehos.Resources
  alias Ehos.RoleBindings
  alias Ehos.SignIn.{ClientsImpl, ClientsMock, Token}
  alias Ehos.TemplateEntries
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

    Environments.ClusterMock
    |> stub(:environment_status, fn _name -> {:error, :not_found} end)
    |> stub(:apply_environment, fn _environment -> :ok end)

    %{admin: Scope.for_person(administrator), target: target}
  end

  for {people, index} <- Enum.with_index(@asked) do
    describe "a workload that asks for #{inspect(people)}" do
      @people people
      @index index

      test "gets its key and a credential, and is refused each reading until it is agreed", c do
        c = deployed(c, @people, @index)
        token = credential(c)

        {:ok, claims} = Credentials.verify(token, "ehos")
        workload = Workloads.get(c.application_id, c.target.id)
        assert {claims["sub"], claims["cap"]} == {workload.id, []}

        assert_reads_nobody(c, token)

        refused = events("person.read", :refused)

        assert Enum.map(refused, &{&1.reason, &1.details["list"], &1.subject_id}) |> Enum.sort() ==
                 [
                   {"forbidden", nil, c.admin.person.id},
                   {"not_agreed", "application", nil},
                   {"not_agreed", "company", nil}
                 ]

        assert Enum.all?(refused, &(&1.actor_id == workload.id))
      end

      test "is given each list that what it asks covers, once agreed, and no other", c do
        c = deployed(c, @people, @index)
        works_here = person_with_role(c)

        assert {:ok, [%{asks: true, asked: asked, agreement: nil}]} = Agreements.requests(c.admin)

        assert {:ok, agreement} =
                 Agreements.agree(c.admin, c.application_id, c.target.id, @people)

        assert Parts.of(agreement) == asked
        token = credential(c)

        assert emails(token, "application") == [works_here.email]

        if @people["list"] == "company" do
          assert Enum.sort([works_here.email, c.admin.person.email]) ==
                   Enum.sort(emails(token, "company"))
        else
          assert refusal(token, ~p"/api/v1/people?in=company", 403) == "not_agreed"
        end

        # The next call after a withdrawal, with the credential it has already.
        {:ok, _} = Agreements.withdraw(c.admin, c.application_id, c.target.id)
        assert_reads_nobody(c, token)
      end
    end
  end

  describe "a list named in the request" do
    test "of the application holds the people with a role in it there, and nobody else", c do
      c = c |> deployed(%{"list" => "application"}, 1) |> agreed(%{"list" => "application"})

      joined = person_with_role(c)
      invited = person_with_role(c, unconfirmed_person_fixture())
      # Two roles, one person.
      bind_role(joined, "ledger.auditor", at(c.application_id, c.target.id))

      # Bound in another environment, in another application, only a role of the platform, only a
      # role that the version in force does not declare, disabled, an agent, and nothing at all.
      elsewhere = environment_fixture()
      bind_role(person_fixture(), "ledger.clerk", at(c.application_id, elsewhere.id))

      other =
        submit_manifest!(c.admin.person, rename_manifest(manifest_fixture(), "other#{unique()}"))

      bind_role(person_fixture(), "ledger.clerk", at(other.application_id, c.target.id))
      bind_role(person_fixture(), "ehos.administrator", at(c.application_id, c.target.id))
      bind_role(person_fixture(), "ledger.gone", at(c.application_id, c.target.id))
      disabled = person_with_role(c)
      {:ok, _} = Accounts.disable_person(c.admin, disabled)
      {:ok, agent} = Agents.create_agent(Scope.for_person(joined), "clerk")
      bind_role(agent, "ledger.clerk", at(c.application_id, c.target.id))
      person_fixture()

      token = credential(c)

      assert people(token, ~p"/api/v1/people?in=application") ==
               Enum.sort_by([listed(joined, "joined"), listed(invited, "invited")], & &1["email"])

      assert people(token, ~p"/api/v1/people?in=application&state=invited") ==
               [listed(invited, "invited")]

      assert people(token, ~p"/api/v1/people?#{%{in: "application", q: joined.email}}") ==
               [listed(joined, "joined")]

      # The disabled need a person who manages people, whichever list is named.
      assert refusal(token, ~p"/api/v1/people?in=application&state=disabled", 403) == "forbidden"
    end

    test "of the application follows a role taken away and given back at the next call", c do
      c = c |> deployed(%{"list" => "application"}, 1) |> agreed(%{"list" => "application"})
      person = person_fixture()
      binding = bind_role(person, "ledger.clerk", at(c.application_id, c.target.id))
      token = credential(c)
      assert emails(token, "application") == [person.email]

      {:ok, _} = RoleBindings.unbind(c.admin, binding.id)
      assert emails(token, "application") == []

      # By id, the application still reads their name.
      assert %{"person" => found} =
               token |> api(~p"/api/v1/people/#{person.id}") |> json_response(200)

      assert found == listed(person, "joined")

      bind_role(person, "ledger.clerk", at(c.application_id, c.target.id))
      assert emails(token, "application") == [person.email]
    end

    test "is the same on each page, up to the last", c do
      c = c |> deployed(%{"list" => "company"}, 1) |> agreed(%{"list" => "company"})

      # Taken in turn, so each page of the company holds people who are not the application's.
      {mine, others} =
        1..14
        |> Enum.map(fn n -> person_fixture(%{email: "page-#{n}-#{unique()}@example.com"}) end)
        |> Enum.split_with(&(:erlang.phash2(&1.id, 2) == 0))

      # Never all of one kind, however the ids fall.
      mine = [person_fixture(%{email: "page-a-#{unique()}@example.com"}) | mine]
      others = [person_fixture(%{email: "page-b-#{unique()}@example.com"}) | others]
      for person <- mine, do: person_with_role(c, person)

      token = credential(c)

      for {list, whole} <- [{"application", mine}, {"company", mine ++ others}] do
        path = ~p"/api/v1/people?#{%{in: list, q: "page-", state: "joined", limit: 2}}"
        pages = pages(token, path)

        assert {list, length(pages)} == {list, div(length(whole) + 1, 2)}
        assert pages |> List.flatten() |> Enum.map(& &1["id"]) |> Enum.sort() == ids(whole)

        # What a person is on the first page, they are on the last.
        keys = if list == "company", do: 5, else: 4
        assert pages |> List.flatten() |> Enum.all?(&(map_size(&1) == keys))
      end
    end

    test "is refused when it is not given, is not one, or is given twice", c do
      c = c |> deployed(%{"list" => "company"}, 1) |> agreed(%{"list" => "company"})
      token = credential(c)

      for query <- [
            "",
            "?limit=10",
            "?in=",
            "?in=everyone",
            "?in[]=company",
            "?in=application&in=company",
            "?in[]=application&in=company",
            "?in=company&%69n=application"
          ] do
        assert {query, refusal(token, "/api/v1/people" <> query, 422)} == {query, "invalid"}
      end

      # A misspelt filter would give more people than it was meant to, and `capability` is not
      # answered yet.
      for name <- ["stat", "Q", "capability", "in_"] do
        path = "/api/v1/people?in=application&#{name}=x"
        body = token |> api(path) |> json_response(422)
        assert %{"error" => "invalid", "message" => message} = body
        assert message =~ name
      end

      # The parser keeps the last, which here is the wider.
      for {query, name} <- [
            {"state=joined&state=invited,joined", "state"},
            {"state[]=joined&state=invited,joined", "state"},
            {"q=anna&q=a", "q"}
          ] do
        body = token |> api("/api/v1/people?in=application&#{query}") |> json_response(422)
        assert body["message"] == "EHOS takes each parameter once: #{name}."
      end

      assert events("person.read", :refused) == []

      # An empty pair names nothing, so two of them repeat nothing.
      assert token |> api("/api/v1/people?in=company&&&limit=1") |> json_response(200)
    end

    test "is refused so whether or not anything is agreed", c do
      c = deployed(c, %{"list" => "company"}, 1)
      assert c |> credential() |> refusal(~p"/api/v1/people", 422) == "invalid"
    end

    test "is not of an application for a person's credential, which names none", c do
      token = person_credential(c.admin.person)

      assert refusal(token, ~p"/api/v1/people?in=application", 422) == "invalid"

      company = people(token, ~p"/api/v1/people?in=company")
      assert company == people(token, ~p"/api/v1/people")
      assert c.admin.person.id in Enum.map(company, & &1["id"])

      # Without ehos.people.read, the list is refused as it is with no name.
      assert person_fixture()
             |> person_credential()
             |> refusal(~p"/api/v1/people?in=company", 403) ==
               "forbidden"
    end
  end

  describe "one person by id" do
    test "is any person under either list, with the second factor only under the company's", c do
      stranger = person_fixture()
      path = ~p"/api/v1/people/#{stranger.id}"

      c = c |> deployed(%{"list" => "company"}, 1) |> agreed(%{"list" => "company"})
      token = credential(c)

      assert %{"person" => found} = token |> api(path) |> json_response(200)
      assert found == Map.put(listed(stranger, "joined"), "second_factor", false)

      agreed(c, %{"list" => "application"})
      assert %{"person" => found} = token |> api(path) |> json_response(200)
      assert found == listed(stranger, "joined")

      missing = ~p"/api/v1/people/#{Ecto.UUID.generate()}"
      assert refusal(token, missing, 404) == "not_found"
    end
  end

  describe "one that asks people: read" do
    test "may name a list, and with none is given the company as before", c do
      c = c |> deployed("read", 1) |> agreed(%{"list" => "company"})
      works_here = person_with_role(c)
      token = credential(c)

      company = people(token, ~p"/api/v1/people")
      assert length(company) == 2
      assert people(token, ~p"/api/v1/people?in=company") == company
      assert people(token, ~p"/api/v1/people?in=application") == [listed(works_here, "joined")]

      # A name EHOS does not know is ignored as before, but not beside a list that is named.
      assert people(token, ~p"/api/v1/people?capability=ledger.flag_entry") == company

      assert refusal(token, ~p"/api/v1/people?in=application&capability=ledger.flag_entry", 422) ==
               "invalid"
    end

    test "is refused the company once the agreement is lowered, and given its own people by name",
         c do
      c = c |> deployed("read", 1) |> agreed(%{"list" => "company"})
      works_here = person_with_role(c)
      token = credential(c)
      assert length(people(token, ~p"/api/v1/people")) == 2

      agreed(c, %{"list" => "application"})

      # Refused, never given the shorter list in place of the company's.
      assert refusal(token, ~p"/api/v1/people", 403) == "forbidden"
      assert refusal(token, ~p"/api/v1/people?in=company", 403) == "not_agreed"
      assert people(token, ~p"/api/v1/people?in=application") == [listed(works_here, "joined")]

      assert %{"person" => found} =
               token |> api(~p"/api/v1/people/#{c.admin.person.id}") |> json_response(200)

      assert found == listed(c.admin.person, "joined")

      agreed(c, %{"list" => "company"})
      assert length(people(token, ~p"/api/v1/people")) == 2
    end

    test "keeps its agreement for the version that asks in parts, as far as that one asks", c do
      c = c |> deployed("read", 5) |> agreed(%{"list" => "company"})
      works_here = person_with_role(c)
      assert c |> credential() |> people(~p"/api/v1/people") |> length() == 2

      c = deployed(c, %{"list" => "application"}, 1)
      token = credential(c)
      assert refusal(token, ~p"/api/v1/people", 422) == "invalid"
      assert refusal(token, ~p"/api/v1/people?in=company", 403) == "not_agreed"
      assert emails(token, "application") == [works_here.email]

      c = deployed(c, "read", 6)
      assert c |> credential() |> people(~p"/api/v1/people") |> length() == 2
    end
  end

  test "one in a preview reads the list that its environment template agrees to", c do
    {:ok, template} =
      Templates.create(c.admin, %{"name" => "previews-#{unique()}"})

    {:ok, _} =
      Resources.bind_template(c.admin, template, resource_fixture(serves: :non_production))

    # The application, which the environment template's agreement names.
    c = deployed(c, %{"list" => "company"}, 1)

    {:ok, _} =
      TemplateEntries.agree_people(c.admin, "ledger", template.name, %{"list" => "application"})

    {:ok, preview} =
      EnvironmentLifecycle.create_ephemeral(c.admin, %{
        "name" => "try-#{unique()}",
        "application" => "ledger",
        "template" => template.name
      })

    c = deployed(%{c | target: preview}, %{"list" => "company"}, 2)
    works_here = person_with_role(c)

    assert {:ok, requests} = Agreements.requests(c.admin)
    given = Enum.find(requests, &(&1.environment.id == preview.id))
    assert {given.from_template, given.agreement.list} == {template.name, :application}

    token = credential(c)
    assert emails(token, "application") == [works_here.email]
    assert refusal(token, ~p"/api/v1/people?in=company", 403) == "not_agreed"

    # By hand, the whole company.
    agreed(c, %{"list" => "company"})
    assert length(people(token, ~p"/api/v1/people?in=company")) == 2
  end

  defp assert_reads_nobody(c, token) do
    assert refusal(token, ~p"/api/v1/people?in=company", 403) == "not_agreed"
    assert refusal(token, ~p"/api/v1/people?in=application", 403) == "not_agreed"
    assert refusal(token, ~p"/api/v1/people/#{c.admin.person.id}", 403) == "forbidden"
  end

  defp person_credential(person) do
    {:ok, %{token: token}} = ehos_credential(person)
    token
  end

  defp at(application_id, environment_id), do: {:application, application_id, environment_id}

  defp unique, do: System.unique_integer([:positive])

  defp agreed(c, parts) do
    {:ok, _} = Agreements.agree(c.admin, c.application_id, c.target.id, parts)
    c
  end

  defp person_with_role(c, person \\ person_fixture()) do
    bind_role(person, "ledger.clerk", at(c.application_id, c.target.id))
    person
  end

  # A person as an application that is given only its own people sees them.
  defp listed(person, state),
    do: %{"id" => person.id, "email" => person.email, "name" => person.name, "state" => state}

  defp ids(people), do: people |> Enum.map(& &1.id) |> Enum.sort()

  defp emails(token, list),
    do: token |> people(~p"/api/v1/people?#{%{in: list}}") |> Enum.map(& &1["email"])

  defp people(token, path), do: (token |> api(path) |> json_response(200))["people"]

  defp refusal(token, path, status), do: (token |> api(path) |> json_response(status))["error"]

  # Each page's people, following `Link` to the last.
  defp pages(token, path) do
    conn = api(token, path)
    %{"people" => people} = json_response(conn, 200)

    case get_resp_header(conn, "link") do
      [] ->
        [people]

      [link] ->
        [_, next] = Regex.run(~r/^<([^>]+)>; rel="next"$/, link)
        %URI{path: path, query: query} = URI.parse(next)
        [people | pages(token, path <> "?" <> query)]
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
