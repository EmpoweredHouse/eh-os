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
  import Ehos.RateLimits, only: [stub_hits: 1]
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Agents
  alias Ehos.Audit.Event
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding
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

  @checks %{"list" => "application", "capabilities" => "check"}
  @flag "ledger.flag_entry"
  @record "ledger.record_entry"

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

      # A misspelt filter would give more people than it was meant to.
      for name <- ["stat", "Q", "capabilities", "in_"] do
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
      assert people(token, ~p"/api/v1/people?stat=joined") == company
      assert refusal(token, ~p"/api/v1/people?in=application&stat=joined", 422) == "invalid"
    end

    test "is told whose people each answer lists, also when it names no list", c do
      c = c |> deployed("read", 1) |> agreed(%{"list" => "company"})
      token = credential(c)

      assert said(token, ~p"/api/v1/people") == {"company", []}
      assert said(token, ~p"/api/v1/people?in=company") == {"company", []}
      assert said(token, ~p"/api/v1/people?in=application") == {"application", []}
    end

    test "is refused the check and the filter, which it cannot ask for", c do
      c = c |> deployed("read", 1) |> agreed(%{"list" => "company"})
      works_here = person_with_role(c)
      token = credential(c)

      assert refusal(token, filtered([@record]), 403) == "not_agreed"
      assert check_refusal(token, [works_here.id], [@record], 403) == "not_agreed"

      # With no list named it is for the company, which takes no such filter: never ignored, as
      # the answer would then be everyone.
      assert refusal(token, ~p"/api/v1/people?capability=#{@record}", 422) == "invalid"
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

  describe "the list of those who may do it" do
    setup c do
      %{c: c |> deployed(@checks, 1) |> agreed(@checks)}
    end

    test "holds the joined people who hold every capability, through any of their roles", %{c: c} do
      people = people_of_each_kind(c)
      token = credential(c)

      assert people(token, filtered([@flag, @record])) == [listed(people.both, "joined")]

      assert ids_of(people(token, filtered([@record]))) == ids([people.both, people.last])
      assert ids_of(people(token, filtered([@flag]))) == ids([people.both, people.first])

      # The answer says what it was filtered by, so a reader can tell it from a longer list.
      assert said(token, filtered([@flag, @record, @flag])) == {"application", [@flag, @record]}

      # A capability named twice is one, and the other filter still narrows.
      assert people(token, filtered([@flag, @record, @flag])) == [listed(people.both, "joined")]
      assert people(token, filtered([@flag, @record], %{q: people.first.email})) == []
    end

    test "is the same on each page, up to the last", %{c: c} do
      # Taken in turn by email, so that a filter after the cut would leave short pages.
      both =
        for n <- 1..15, reduce: [] do
          both ->
            person = person_fixture(%{email: "page-#{10 + n}-#{unique()}@example.com"})
            if rem(n, 3) != 1, do: bind(c, person, "ledger.auditor")
            if rem(n, 3) != 2, do: bind(c, person, "ledger.clerk")
            if rem(n, 3) == 0, do: [person | both], else: both
        end

      pages = c |> credential() |> pages(filtered([@flag, @record], %{limit: 2}))

      assert Enum.map(pages, &length/1) == [2, 2, 1]
      assert pages |> List.flatten() |> ids_of() == ids(both)
    end

    test "is refused when the filter is not one EHOS can answer", %{c: c} do
      token = credential(c)
      many = Enum.map_join(1..21, ",", &"ledger.c#{&1}")

      for query <- [
            "in=application&capability=",
            "in=application&capability=,",
            "in=application&capability[]=#{@flag}",
            "in=application&capability=#{many}",
            # The parser would keep the last, and answer a wider question.
            "in=application&capability=#{@flag}&capability=#{@record}",
            "in=application&capability=#{@flag}&state=joined",
            "in=application&capability=#{@flag}&state=",
            "in=company&capability=#{@flag}",
            "capability=#{@flag}"
          ] do
        assert {query, refusal(token, "/api/v1/people?" <> query, 422)} == {query, "invalid"}
      end

      for unknown <- ["ledger.gone", "ehos.people.read", "Ledger.flag_entry"] do
        body = token |> api(filtered([@flag, unknown])) |> json_response(422)
        assert %{"error" => "unknown_capability", "message" => message} = body
        assert message =~ unknown
        refute message =~ @flag
      end

      assert events("person.read", :refused) == []
    end

    test "is refused where the check is not agreed, and recorded as the list it is", %{c: c} do
      works_here = person_with_role(c)
      agreed(c, %{"list" => "application"})
      token = credential(c)

      assert emails(token, "application") == [works_here.email]
      body = token |> api(filtered([@record])) |> json_response(403)
      assert %{"error" => "not_agreed", "message" => message} = body
      assert message =~ "check"

      # Before what the version declares, so an application with no check learns nothing of it.
      assert refusal(token, filtered(["ledger.gone"]), 403) == "not_agreed"

      assert [%{details: details}, _] = events("person.read", :refused)
      assert %{"list" => "application", "capabilities" => "check"} = details
    end

    test "is not for a person's credential", %{c: c} do
      token = person_credential(c.admin.person)
      assert refusal(token, filtered([@flag]), 422) == "invalid"
      assert refusal(token, ~p"/api/v1/people?capability=#{@flag}", 422) == "invalid"
    end
  end

  describe "a check of named people" do
    setup c do
      %{c: c |> deployed(@checks, 1) |> agreed(@checks)}
    end

    test "is true only for a joined person who holds every capability there", %{c: c} do
      people = people_of_each_kind(c)
      token = credential(c)
      asked = Map.values(people)

      answered = checked(token, Enum.map(asked, & &1.id), [@flag, @record])

      # In the order asked, and nothing but the answer.
      assert answered ==
               Enum.map(asked, &%{"person" => &1.id, "holds_all" => &1.id == people.both.id})

      assert holders(token, asked, [@record]) == ids([people.both, people.last])
      assert holders(token, asked, [@flag]) == ids([people.both, people.first])

      # The list filtered by the same capabilities holds the same people.
      for capabilities <- [[@flag], [@record], [@flag, @record]] do
        assert token |> people(filtered(capabilities)) |> ids_of() ==
                 holders(token, asked, capabilities)
      end
    end

    test "answers an id given twice once, however it is written", %{c: c} do
      %{id: id} = person_with_role(c)

      assert c |> credential() |> checked([id, String.upcase(id), id], [@record, @record]) ==
               [%{"person" => id, "holds_all" => true}]
    end

    test "is answered under the list of the company too", %{c: c} do
      wide = %{"list" => "company", "capabilities" => "check"}
      c = c |> deployed(wide, 2) |> agreed(wide)
      person = person_with_role(c)
      token = credential(c)

      assert holders(token, [person, c.admin.person], [@record]) == [person.id]
      assert people(token, filtered([@record])) == [listed(person, "joined")]
    end

    test "follows a role taken away and given back, and a person disabled and enabled", %{c: c} do
      person = person_fixture()
      binding = bind(c, person, "ledger.clerk")
      token = credential(c)
      assert_may(token, person, true)

      {:ok, _} = RoleBindings.unbind(c.admin, binding.id)
      assert_may(token, person, false)
      assert token |> api(~p"/api/v1/people/#{person.id}") |> json_response(200)

      bind(c, person, "ledger.clerk")
      assert_may(token, person, true)

      {:ok, {disabled, _tokens}} = Accounts.disable_person(c.admin, person)
      assert_may(token, person, false)

      {:ok, _} = Accounts.enable_person(c.admin, disabled)
      assert_may(token, person, true)
    end

    test "agrees with the credential issued to a joined person at that moment", %{c: c} do
      roles = ["ledger.auditor", "ledger.clerk", "ledger.gone"]
      asks = [[@flag], [@record], [@flag, @record]]

      people =
        for held <- subsets(roles) do
          person = person_fixture()
          Enum.each(held, &bind(c, person, &1))
          person
        end

      # The next version changes what the same roles grant.
      moved = [
        %{"name" => "ledger.auditor", "label" => "Auditor", "capabilities" => [@record]},
        %{"name" => "ledger.clerk", "label" => "Clerk", "capabilities" => [@flag, @record]}
      ]

      for {index, offers} <- [{1, %{}}, {3, %{"roles" => moved}}] do
        c = deployed(c, @checks, index, offers: offers)
        token = credential(c)
        caps = Map.new(people, &{&1.id, issued(c, &1)})

        # Not all alike, or the comparison would show nothing.
        assert caps |> Map.values() |> Enum.uniq() |> length() > 1

        for asked <- asks do
          expected = for {id, cap} <- caps, asked -- cap == [], do: id
          assert holders(token, people, asked) == Enum.sort(expected)
          assert token |> people(filtered(asked)) |> ids_of() == Enum.sort(expected)
        end
      end
    end

    test "is refused for what EHOS cannot answer, and never answered false", %{c: c} do
      person = person_with_role(c)
      {:ok, agent} = Agents.create_agent(Scope.for_person(person), "clerk")
      token = credential(c)
      nobody = Ecto.UUID.generate()

      for unknown <- [nobody, agent.id, Workloads.get(c.application_id, c.target.id).id] do
        body = token |> check([person.id, unknown], [@record]) |> json_response(422)
        assert %{"error" => "unknown_person", "message" => message} = body
        assert message =~ unknown
        refute message =~ person.id
      end

      for unknown <- ["ledger.gone", "ehos.people.read", "office.open_month", " #{@record}"] do
        body = token |> check([person.id], [@record, unknown]) |> json_response(422)
        assert %{"error" => "unknown_capability", "message" => message} = body
        assert message =~ unknown
        refute body["checks"]
      end

      # Nothing was decided about anyone.
      assert events("person.check_capabilities", :refused) == []
    end

    test "is refused when it is not well formed, whatever is agreed", %{c: c} do
      person = person_with_role(c)
      token = credential(c)
      ids = fn count -> for _ <- 1..count, do: Ecto.UUID.generate() end
      names = fn count -> for n <- 1..count, do: "ledger.c#{n}" end

      malformed = [
        %{},
        %{people: [person.id]},
        %{capabilities: [@record]},
        %{people: [], capabilities: [@record]},
        %{people: [person.id], capabilities: []},
        %{people: person.id, capabilities: [@record]},
        %{people: [person.id], capabilities: @record},
        %{people: %{"0" => person.id}, capabilities: [@record]},
        %{people: ["ada@example.com"], capabilities: [@record]},
        %{people: [Ecto.UUID.dump!(person.id) |> Base.encode16()], capabilities: [@record]},
        %{people: [person.id, 7], capabilities: [@record]},
        %{people: [person.id], capabilities: [7]},
        %{people: [person.id], capabilities: [""]},
        %{people: ids.(101), capabilities: [@record]},
        %{people: [person.id], capabilities: names.(21)},
        # A scope EHOS does not read would make `true` say more than it does.
        %{people: [person.id], capabilities: [@record], scope: %{branch: "1"}},
        [person.id]
      ]

      for body <- malformed do
        answer = token |> check_body(body) |> json_response(422)
        assert {body, answer["error"]} == {body, "invalid"}
      end

      # The ids stay out of addresses.
      query = URI.encode_query(%{"people[]" => person.id, "capabilities[]" => @record})
      conn = api_post(token, "/api/v1/people/capability-checks?" <> query, %{})
      assert json_response(conn, 422)["error"] == "invalid"

      # Up to each limit it is a question, here about people and capabilities EHOS does not know.
      assert check_refusal(token, ids.(100), [@record], 422) == "unknown_person"
      assert check_refusal(token, [person.id], names.(20), 422) == "unknown_capability"

      # Before what is agreed, and recorded nowhere.
      {:ok, _} = Agreements.withdraw(c.admin, c.application_id, c.target.id)
      assert token |> check_body(%{}) |> json_response(422)
      assert events("person.check_capabilities", :refused) == []
    end

    test "is refused with no agreement, without the check in it, and after a withdrawal", %{c: c} do
      person = person_with_role(c)
      token = credential(c)
      assert_may(token, person, true)

      agreed(c, %{"list" => "application"})
      assert check_refusal(token, [person.id], [@record], 403) == "not_agreed"

      agreed(c, @checks)
      assert_may(token, person, true)

      {:ok, _} = Agreements.withdraw(c.admin, c.application_id, c.target.id)
      assert check_refusal(token, [person.id], [@record], 403) == "not_agreed"

      # Whom and what it names is not looked up first, so the refusal tells nothing of them.
      assert check_refusal(token, [Ecto.UUID.generate()], ["ledger.gone"], 403) == "not_agreed"

      workload = Workloads.get(c.application_id, c.target.id)
      refused = events("person.check_capabilities", :refused)
      assert length(refused) == 3
      assert Enum.all?(refused, &({&1.actor_id, &1.reason} == {workload.id, "not_agreed"}))
    end

    test "is refused where the active deployment does not ask, whatever is agreed", %{c: c} do
      person = person_with_role(c)
      c = deployed(c, %{"list" => "application"}, 2)
      assert c |> credential() |> check_refusal([person.id], [@record], 403) == "not_agreed"
    end

    test "is refused to a person's credential", %{c: c} do
      person = person_with_role(c)

      for caller <- [c.admin.person, person] do
        token = person_credential(caller)
        assert check_refusal(token, [person.id], [@record], 403) == "forbidden"
      end

      assert length(events("person.check_capabilities", :refused)) == 2
    end

    test "refused past the bound is not recorded, and does not hide the refused reads", %{c: c} do
      person = person_with_role(c)
      token = credential(c)
      {:ok, _} = Agreements.withdraw(c.admin, c.application_id, c.target.id)
      workload = Workloads.get(c.application_id, c.target.id)

      stub_hits(%{
        "person.check_capabilities_refused:workload:#{workload.id}" => {:deny, 30_000}
      })

      assert check_refusal(token, [person.id], [@record], 403) == "not_agreed"
      assert events("person.check_capabilities", :refused) == []

      assert refusal(token, ~p"/api/v1/people?in=application", 403) == "not_agreed"
      assert [_] = events("person.read", :refused)
    end

    test "counts in the calls that the reads of the people have", %{c: c} do
      person = person_with_role(c)
      token = credential(c)
      key = "people_api:#{Workloads.get(c.application_id, c.target.id).id}"
      stub_hits(%{key => {:deny, 59_000}})

      conn = check(token, [person.id], [@record])
      assert json_response(conn, 429)["error"] == "too_many_calls"
      assert get_resp_header(conn, "retry-after") == ["60"]
      assert_received {:hit, ^key, 60_000, 600, 1}
    end

    test "is not served at the deprecated address", %{c: c} do
      body = %{people: [person_with_role(c).id], capabilities: [@record]}
      conn = c |> credential() |> api_post("/api/people/capability-checks", body)
      assert json_response(conn, 404)["error"] == "no_route"
    end

    test "gives nothing, and leaves no row", %{c: c} do
      people = people_of_each_kind(c)
      token = credential(c)
      before = {Repo.all(RoleBinding), Repo.aggregate(Event, :count)}

      assert length(checked(token, Enum.map(Map.values(people), & &1.id), [@flag])) ==
               map_size(people)

      assert [_ | _] = people(token, filtered([@flag]))

      assert {Repo.all(RoleBinding), Repo.aggregate(Event, :count)} == before
    end

    # D-259, point 9: a version is in force from the decision to deploy it, also when the
    # deployment fails and the pods of the one before go on.
    test "is refused for a capability that a failed deployment dropped", %{c: c} do
      clerk = person_with_role(c)
      auditor = person_fixture()
      bind(c, auditor, "ledger.auditor")
      token = credential(c)
      assert holders(token, [clerk, auditor], [@flag]) == [auditor.id]

      kept = fn offers ->
        %{
          "capabilities" => Enum.filter(offers["capabilities"], &(&1["name"] == @record)),
          "roles" => Enum.filter(offers["roles"], &(&1["name"] == "ledger.clerk"))
        }
      end

      deployed(c, @checks, 4, offers: kept, fails: true)

      assert check_refusal(token, [auditor.id], [@flag], 422) == "unknown_capability"
      assert refusal(token, filtered([@flag]), 422) == "unknown_capability"

      # What it kept is answered, and whoever held only the role it dropped is off the list.
      assert holders(token, [clerk, auditor], [@record]) == [clerk.id]
      assert emails(token, "application") == [clerk.email]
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
    bind(c, person, "ledger.clerk")
    person
  end

  defp bind(c, person, role), do: bind_role(person, role, at(c.application_id, c.target.id))

  # Someone who holds both capabilities through two roles, and everyone who does not hold both
  # there: only the first, only the last, both elsewhere, both while invited or disabled, only a
  # role that is gone, only a role of the platform, and none.
  defp people_of_each_kind(c) do
    elsewhere = environment_fixture()
    both = ["ledger.auditor", "ledger.clerk"]

    people = %{
      both: person_fixture(),
      first: person_fixture(),
      last: person_fixture(),
      elsewhere: person_fixture(),
      invited: unconfirmed_person_fixture(),
      disabled: person_fixture(),
      gone: person_fixture(),
      platform: person_fixture(),
      none: person_fixture()
    }

    for person <- [people.both, people.invited, people.disabled],
        role <- both,
        do: bind(c, person, role)

    for role <- both, do: bind_role(people.elsewhere, role, at(c.application_id, elsewhere.id))

    bind(c, people.first, "ledger.auditor")
    bind(c, people.last, "ledger.clerk")
    bind(c, people.gone, "ledger.gone")
    bind_role(people.platform, "ehos.administrator")
    {:ok, _} = Accounts.disable_person(c.admin, people.disabled)
    people
  end

  defp subsets([]), do: [[]]
  defp subsets([one | rest]), do: Enum.flat_map(subsets(rest), &[&1, [one | &1]])

  # The `cap` of a credential issued to the person now for the application, empty when EHOS issues
  # none because they hold nothing. Its page is the console's, which a member may open.
  defp issued(c, person) do
    _ = Authority.bind_member(person)
    audience = {:application, c.application_id, c.target.id}

    case Credentials.issue(Scope.for_person(person), audience) do
      {:ok, %{token: token}} ->
        {:ok, %{"cap" => cap}} = Credentials.verify(token, "ledger/#{c.target.name}")
        cap

      {:error, :no_capability} ->
        []
    end
  end

  # The address of the application's list, filtered by capabilities.
  defp filtered(capabilities, more \\ %{}) do
    query = Map.merge(%{in: "application", capability: Enum.join(capabilities, ",")}, more)
    ~p"/api/v1/people?#{query}"
  end

  defp check(token, people, capabilities),
    do: check_body(token, %{people: people, capabilities: capabilities})

  defp check_body(token, body), do: api_post(token, ~p"/api/v1/people/capability-checks", body)

  defp checked(token, people, capabilities),
    do: (token |> check(people, capabilities) |> json_response(200))["checks"]

  defp check_refusal(token, people, capabilities, status),
    do: (token |> check(people, capabilities) |> json_response(status))["error"]

  # The ids of those a check says hold every capability.
  defp holders(token, people, capabilities) do
    answers = checked(token, Enum.map(people, & &1.id), capabilities)
    for(%{"person" => id, "holds_all" => true} <- answers, do: id) |> Enum.sort()
  end

  # The check and the filtered list say the same of the person.
  defp assert_may(token, person, may?) do
    assert checked(token, [person.id], [@record]) ==
             [%{"person" => person.id, "holds_all" => may?}]

    assert person.id in ids_of(people(token, filtered([@record]))) == may?
  end

  # A person as an application that is given only its own people sees them.
  defp listed(person, state),
    do: %{"id" => person.id, "email" => person.email, "name" => person.name, "state" => state}

  defp ids(people), do: people |> Enum.map(& &1.id) |> Enum.sort()
  defp ids_of(people), do: people |> Enum.map(& &1["id"]) |> Enum.sort()

  defp emails(token, list),
    do: token |> people(~p"/api/v1/people?#{%{in: list}}") |> Enum.map(& &1["email"])

  defp people(token, path), do: (token |> api(path) |> json_response(200))["people"]

  # Whose people an answer says it lists, and the capabilities it is filtered by.
  defp said(token, path) do
    %{"list" => list, "capabilities" => names} = token |> api(path) |> json_response(200)
    {list, names}
  end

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

  # Deployed, and active with the key the operator reports for the spec it was given. `offers` is
  # what the version offers in place of the fixture's, or a function of the fixture's. With
  # `fails: true` the rollout fails, and the deployment before stays active.
  defp deployed(c, people, index, opts \\ []) do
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
      |> Map.update!("offers", &offered(&1, opts[:offers]))
      |> Jason.encode!()

    image =
      "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate(Integer.to_string(index), 64)

    {:ok, deployment} = Deployments.deploy(c.admin, c.target, image, document)
    {private, public} = key(deployment.spec)

    if opts[:fails] do
      reconcile(deployment, stalled())
      c
    else
      reconcile(deployment, available(deployment, public))

      Map.merge(c, %{
        application_id: deployment.application_id,
        private: private,
        client_id: "ledger/#{c.target.name}"
      })
    end
  end

  defp offered(offers, nil), do: offers

  defp offered(offers, offered) when is_function(offered, 1),
    do: offered(offers, offered.(offers))

  defp offered(offers, offered), do: Map.merge(offers, offered)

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

  defp reconcile(deployment, status) do
    Deployments.reconcile(
      %{
        deployment.object => %{
          "metadata" => %{"name" => deployment.object, "generation" => 1},
          "spec" => deployment.spec,
          "status" => Map.put(status, "deployment", deployment.id)
        }
      },
      pending_after: 30_000
    )
  end

  defp available(deployment, public) do
    %{
      "image" => deployment.image_digest,
      "clientKey" => public,
      "conditions" => conditions({"True", "Available"}, {"True", "Done"})
    }
  end

  # As the operator writes it once the rollout did not progress.
  defp stalled do
    %{
      "stalled" => 1,
      "conditions" => conditions({"False", "RollingOut"}, {"False", "ProgressDeadlineExceeded"})
    }
  end

  defp conditions({available, why}, {progressing, reason}) do
    [
      %{"type" => "Available", "status" => available, "reason" => why},
      %{"type" => "Progressing", "status" => progressing, "reason" => reason, "message" => "."}
    ]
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

  defp api_post(token, path, body) do
    build_conn()
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
    |> post(path, Jason.encode!(body))
  end

  defp events(action, outcome),
    do: Repo.all(from e in Event, where: e.action == ^action and e.outcome == ^outcome)

  # The clients of sign-in are those the deployments make, as in a release.
  defp mock_fetch_from_deployments,
    do: stub(ClientsMock, :fetch, &ClientsImpl.fetch/1)
end
