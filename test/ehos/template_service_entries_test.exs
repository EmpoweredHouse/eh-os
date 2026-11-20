defmodule Ehos.TemplateServiceEntriesTest do
  # D-188, rules 1 and 2 (#1744): an environment template names, for an application, a utility
  # service to copy into its ephemeral environments from a production environment. The service's
  # side sets and removes the entry; where the service's version in force there names hosts
  # outside, the application's side agrees to them. Each change is a decision, recorded allowed or
  # refused. Not async: `Ehos.ServiceCopiesFixtures` makes ephemeral environments.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ServiceCopiesFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Environments.{Template, Templates, TemplateServiceEntry}
  alias Ehos.TemplateEntries

  @moduletag evidence: "D-188"

  @hosts [
    %{"host" => "api.office.example.org", "port" => 443},
    %{"host" => "files.office.example.org", "port" => 443}
  ]
  @shown ["api.office.example.org:443", "files.office.example.org:443"]

  setup do
    c = service_copies()
    service = service_in_production(c)
    caller = caller(c)

    # Who may deploy the service at its scope, and nothing for the application.
    deployer = person_fixture()
    bind_role(deployer, "ehos.application_administrator", {:application, service.id})

    # Who may approve the application's releases, and nothing for the service.
    owner = person_fixture()
    bind_role(owner, "ehos.process_owner", {:application, caller.id})

    Map.merge(c, %{
      service_app: service,
      caller_app: caller,
      deployer: Scope.for_person(deployer),
      owner: Scope.for_person(owner)
    })
  end

  defp set(c, scope, source \\ nil),
    do:
      TemplateEntries.set_service_entry(
        scope,
        c.caller,
        c.template.name,
        c.service,
        source || c.production.name
      )

  defp agree(c, scope, shown \\ @shown),
    do: TemplateEntries.agree_service_entry(scope, c.caller, c.template.name, c.service, shown)

  defp events(action) do
    Repo.all(
      from e in Event,
        where: e.action == ^action,
        order_by: e.occurred_at,
        select: %{
          outcome: e.outcome,
          reason: e.reason,
          actor_id: e.actor_id,
          capability: e.capability,
          details: e.details
        }
    )
  end

  defp events_of(c, action),
    do: Enum.filter(events(action), &(&1.details["application"] == c.caller))

  describe "setting a service entry" do
    test "keeps the service, the source and its setter, and records the decision", c do
      assert {:ok, listed} = set(c, c.deployer)

      assert %TemplateServiceEntry{} = listed.entry

      assert {listed.entry.service_id, listed.entry.source_id, listed.entry.set_by_id} ==
               {c.service_app.id, c.production.id, c.deployer.person.id}

      assert Map.delete(listed, :entry) == %{
               service: c.service,
               source: c.production.name,
               set_by: c.deployer.person.email,
               application_agreed_by: nil,
               hosts: [],
               application_side: :not_needed
             }

      assert {:ok, [read]} =
               TemplateEntries.service_entries(c.deployer, c.caller, c.template.name)

      assert read.entry.id == listed.entry.id

      assert [event] = events_of(c, "environment_template.set_service_entry")

      assert {event.outcome, event.actor_id, event.capability} ==
               {:allowed, c.deployer.person.id, "ehos.application.deploy"}

      assert Map.take(event.details, ["service", "source", "template", "hosts"]) == %{
               "service" => c.service,
               "source" => c.production.name,
               "template" => c.template.name,
               "hosts" => []
             }
    end

    test "is refused, and recorded, to whoever does not deploy the service at its scope", c do
      # The application's administrator deploys the application, not the service.
      app_admin = person_fixture()
      bind_role(app_admin, "ehos.application_administrator", {:application, c.caller_app.id})

      # A platform operator bound for the application manages environments there, and does not
      # deploy the service.
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator", {:application, c.caller_app.id})

      # Deploying the service in one environment is not deploying it at its scope.
      one_environment = person_fixture()

      bind_role(
        one_environment,
        "ehos.application_administrator",
        {:application, c.service_app.id, c.production.id}
      )

      for person <- [app_admin, operator, one_environment, c.owner.person] do
        assert set(c, Scope.for_person(person)) == {:error, :forbidden}
      end

      refused = events_of(c, "environment_template.set_service_entry")
      assert length(refused) == 4
      assert Enum.all?(refused, &(&1.outcome == :refused and &1.reason == "missing_capability"))
      assert Repo.aggregate(TemplateServiceEntry, :count) == 0
    end

    test "is set by a person who deploys at the whole platform", c do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      assert {:ok, %{entry: %{set_by_id: id}}} = set(c, Scope.for_person(operator))
      assert id == operator.id
    end

    test "refuses a source that is not a production environment, or is none", c do
      ephemeral = environment_fixture()

      for source <- [ephemeral.name, "nowhere-#{System.unique_integer([:positive])}"] do
        assert set(c, c.deployer, source) == {:error, :not_production}
      end

      assert [%{reason: "not_production"}, %{reason: "not_production"}] =
               events_of(c, "environment_template.set_service_entry")
    end

    test "refuses a service that is not a utility service, and tells a caller that is one as none",
         c do
      assert TemplateEntries.set_service_entry(
               c.admin,
               c.caller,
               c.template.name,
               c.caller,
               c.production.name
             ) == {:error, :not_a_service}

      assert TemplateEntries.set_service_entry(
               c.admin,
               c.service,
               c.template.name,
               c.service,
               c.production.name
             ) == {:error, :not_found}
    end

    test "is refused to an agent that deploys the service", c do
      {:ok, agent} = Ehos.Agents.create_agent(c.deployer, "entries")
      # Bound directly, past what its owner holds, so only the person rule can refuse it.
      bind_role(agent, "ehos.administrator")

      assert set(c, %Scope{person: agent, via: :api}) == {:error, :not_a_person}
    end

    # #1689: an agent that holds nothing reads the same answer for a service that exists and one
    # that is none.
    test "answers an agent that holds nothing the same for a name that is none", c do
      {:ok, agent} = Ehos.Agents.create_agent(c.deployer, "nothing")
      as_agent = %Scope{person: agent, via: :api}
      none = "nope-#{System.unique_integer([:positive])}"
      set_as = &TemplateEntries.set_service_entry(as_agent, c.caller, c.template.name, &1, "x")

      assert set_as.(c.service) == set_as.(none)
      assert set_as.(none) == {:error, :forbidden}
    end

    test "tells a service that is none only to someone who deploys at the whole platform", c do
      none = "nope-#{System.unique_integer([:positive])}"
      set_none = &TemplateEntries.set_service_entry(&1, c.caller, c.template.name, none, "x")

      assert set_none.(c.admin) == {:error, :not_found}
      assert set_none.(c.deployer) == {:error, :forbidden}
    end

    # #1689: the service's side learns whether an application of a name exists only from a change
    # it may make; a refusal reads the same for a name that is none and one that holds no entry.
    test "answers the service's side the same for an application that is none and one with no entry",
         c do
      none = "nope-#{System.unique_integer([:positive])}"
      other = caller_app_fixture(c)

      remove = &TemplateEntries.remove_service_entry(c.deployer, &1, c.template.name, c.service)
      assert remove.(none) == remove.(other.name)
      assert remove.(none) == {:error, :not_found}

      set_without_template = fn application ->
        TemplateEntries.set_service_entry(
          c.deployer,
          application,
          none,
          c.service,
          c.production.name
        )
      end

      assert set_without_template.(none) == set_without_template.(c.caller)
      assert set_without_template.(none) == {:error, :not_found}

      # A source that is no production environment reads the same for either name.
      set_bad_source =
        &TemplateEntries.set_service_entry(c.deployer, &1, c.template.name, c.service, "nowhere")

      assert set_bad_source.(none) == set_bad_source.(c.caller)
      assert set_bad_source.(none) == {:error, :not_production}
    end
  end

  describe "the application's side" do
    setup c do
      service_in_production(c, @hosts)
      :ok
    end

    test "is needed where the source's version names hosts, and keeps the hosts agreed to", c do
      assert {:ok, %{application_side: :waiting, hosts: @shown}} = set(c, c.deployer)

      {:ok, %{entry: %{set_at: set_at}}} =
        TemplateEntries.service_entries(c.owner, c.caller, c.template.name)
        |> then(fn {:ok, [one]} -> {:ok, one} end)

      assert {:ok, agreed} = agree(c, c.owner, Enum.reverse(@shown))
      # The application's side leaves when the service's side set it.
      assert agreed.entry.set_at == set_at
      assert agreed.application_side == :agreed
      assert agreed.application_agreed_by == c.owner.person.email
      assert agreed.entry.application_hosts == @shown

      assert [event] = events_of(c, "environment_template.agree_service_entry")

      assert {event.outcome, event.capability, event.details["hosts"]} ==
               {:allowed, "ehos.release.approve", @shown}

      assert {:ok, withdrawn} =
               TemplateEntries.withdraw_service_entry(
                 c.owner,
                 c.caller,
                 c.template.name,
                 c.service
               )

      assert {withdrawn.application_side, withdrawn.entry.application_hosts} == {:waiting, []}
    end

    test "is refused for hosts that are not those in force, and to the service's side", c do
      {:ok, _listed} = set(c, c.deployer)

      assert agree(c, c.owner, ["api.office.example.org:443"]) == {:error, :hosts_changed}
      assert agree(c, c.deployer) == {:error, :forbidden}

      assert [%{reason: "hosts_changed"}, %{reason: "missing_capability"}] =
               events_of(c, "environment_template.agree_service_entry")
    end

    test "is cleared when the entry takes another source", c do
      {:ok, _listed} = set(c, c.deployer)
      {:ok, _agreed} = agree(c, c.owner)
      other = environment_fixture(%{type: "production"})

      assert {:ok, listed} = set(c, c.deployer, other.name)
      assert {listed.entry.application_agreed_at, listed.entry.application_hosts} == {nil, []}
      # The service has no version in force in the new source, so nothing is waited for yet.
      assert listed.application_side == :not_needed
    end

    test "is kept when the entry is set again with the same source", c do
      {:ok, _listed} = set(c, c.deployer)
      {:ok, _agreed} = agree(c, c.owner)

      assert {:ok, %{application_side: :agreed}} = set(c, c.admin)
    end

    test "is not withdrawn where it is not given, nor agreed to for a service that is none", c do
      {:ok, _listed} = set(c, c.deployer)
      none = "nope-#{System.unique_integer([:positive])}"

      assert TemplateEntries.withdraw_service_entry(c.owner, c.caller, c.template.name, c.service) ==
               {:error, :not_found}

      # #1689: as for a service that holds no entry here.
      other = service_app_fixture(c)

      agree_to =
        &TemplateEntries.agree_service_entry(c.owner, c.caller, c.template.name, &1, @shown)

      assert agree_to.(none) == agree_to.(other.name)
      assert agree_to.(none) == {:error, :not_found}
    end
  end

  test "the application's side is refused where the source's version names no host", c do
    {:ok, _listed} = set(c, c.deployer)

    assert agree(c, c.owner, []) == {:error, :no_hosts}
  end

  describe "removing a service entry" do
    test "removes it and records the decision; one that is not held is not found", c do
      {:ok, _listed} = set(c, c.deployer)

      assert {:ok, %TemplateServiceEntry{}} =
               TemplateEntries.remove_service_entry(
                 c.deployer,
                 c.caller,
                 c.template.name,
                 c.service
               )

      assert Repo.aggregate(TemplateServiceEntry, :count) == 0

      assert TemplateEntries.remove_service_entry(
               c.deployer,
               c.caller,
               c.template.name,
               c.service
             ) == {:error, :not_found}

      assert [allowed, refused] = removals()
      assert allowed == allowed_removal(c, c.deployer, "service")

      assert Map.take(refused, [:outcome, :reason, :capability, :actor_id]) == %{
               outcome: :refused,
               reason: "not_found",
               capability: "ehos.application.deploy",
               actor_id: c.deployer.person.id
             }
    end
  end

  # D-190: the application's side removes an entry too, so that an entry whose copy cannot be made
  # never holds its previews up.
  describe "removing a service entry as the application's side" do
    test "removes it, recorded once under its own capability and naming its side", c do
      {:ok, _listed} = set(c, c.deployer)

      assert {:ok, %TemplateServiceEntry{}} = remove(c, c.owner)
      assert Repo.aggregate(TemplateServiceEntry, :count) == 0

      assert removals() == [allowed_removal(c, c.owner, "application")]
    end

    test "names the application's side for a person who holds both", c do
      {:ok, _listed} = set(c, c.deployer)

      assert {:ok, %TemplateServiceEntry{}} = remove(c, c.admin)

      assert removals() == [allowed_removal(c, c.admin, "application")]
    end

    test "is refused, as the service's side, to whoever approves in one environment or another application",
         c do
      {:ok, _listed} = set(c, c.deployer)

      one_environment = person_fixture()

      bind_role(
        one_environment,
        "ehos.process_owner",
        {:application, c.caller_app.id, c.production.id}
      )

      other_application = person_fixture()
      other = caller_app_fixture(c)
      bind_role(other_application, "ehos.process_owner", {:application, other.id})

      for person <- [one_environment, other_application] do
        assert remove(c, Scope.for_person(person)) == {:error, :forbidden}
      end

      assert Enum.map(removals(), &Map.take(&1, [:outcome, :reason, :capability, :actor_id])) ==
               for(
                 person <- [one_environment, other_application],
                 do: %{
                   outcome: :refused,
                   reason: "missing_capability",
                   capability: "ehos.application.deploy",
                   actor_id: person.id
                 }
               )

      assert Repo.aggregate(TemplateServiceEntry, :count) == 1
    end

    test "is refused to an agent that approves the application's releases", c do
      {:ok, _listed} = set(c, c.deployer)
      {:ok, agent} = Ehos.Agents.create_agent(c.owner, "entries")
      bind_role(agent, "ehos.process_owner", {:application, c.caller_app.id})

      assert remove(c, %Scope{person: agent, via: :api}) == {:error, :not_a_person}

      assert Enum.map(removals(), &Map.take(&1, [:outcome, :reason, :capability])) == [
               %{outcome: :refused, reason: "not_a_person", capability: "ehos.release.approve"}
             ]

      assert Repo.aggregate(TemplateServiceEntry, :count) == 1
    end

    # #1689: each side reads the name of the other side's party, and the template, as no entry.
    test "answers the application's side the same for a service or a template that is none", c do
      {:ok, _listed} = set(c, c.deployer)
      none = "nope-#{System.unique_integer([:positive])}"
      other_service = service_app_fixture(c)

      assert remove(c, c.owner, nil, nil, none) == {:error, :not_found}
      assert remove(c, c.owner, nil, nil, other_service.name) == {:error, :not_found}
      assert remove(c, c.owner, nil, none) == {:error, :not_found}

      assert Enum.map(removals(), &Map.take(&1, [:outcome, :reason, :capability])) ==
               List.duplicate(
                 %{outcome: :refused, reason: "not_found", capability: "ehos.release.approve"},
                 3
               )

      assert Repo.aggregate(TemplateServiceEntry, :count) == 1
    end

    test "tells an application that is none to someone who approves at the whole platform", c do
      none = "nope-#{System.unique_integer([:positive])}"
      platform = person_fixture()
      bind_role(platform, "ehos.process_owner")

      assert remove(c, Scope.for_person(platform), none) == {:error, :not_found}
      assert removals() == []
    end

    test "answers someone who holds neither side the same whatever names it sends", c do
      {:ok, _listed} = set(c, c.deployer)
      nobody = Scope.for_person(person_fixture())
      none = "nope-#{System.unique_integer([:positive])}"

      answers =
        for application <- [c.caller, none],
            service <- [c.service, none],
            do: remove(c, nobody, application, nil, service)

      assert answers == List.duplicate({:error, :forbidden}, 4)

      # One refusal recorded for each call, as the service's side.
      assert Enum.map(removals(), &Map.take(&1, [:outcome, :reason, :capability])) ==
               List.duplicate(
                 %{
                   outcome: :refused,
                   reason: "missing_capability",
                   capability: "ehos.application.deploy"
                 },
                 4
               )
    end
  end

  describe "reading the service entries" do
    test "shows the application's people every entry, and a service's deployer theirs alone", c do
      {:ok, ours} = set(c, c.deployer)
      other_service = service_app_fixture(c)
      _service = promote_other(c, other_service)

      {:ok, theirs} =
        TemplateEntries.set_service_entry(
          c.admin,
          c.caller,
          c.template.name,
          other_service.name,
          c.production.name
        )

      assert {:ok, every} = TemplateEntries.service_entries(c.owner, c.caller, c.template.name)

      assert Enum.map(every, & &1.entry.id) |> Enum.sort() ==
               Enum.sort([ours.entry.id, theirs.entry.id])

      assert {:ok, [only]} =
               TemplateEntries.service_entries(c.deployer, c.caller, c.template.name)

      assert only.entry.id == ours.entry.id

      stranger = person_fixture()
      unrelated = service_app_fixture(c)
      bind_role(stranger, "ehos.application_administrator", {:application, unrelated.id})

      assert TemplateEntries.service_entries(
               Scope.for_person(stranger),
               c.caller,
               c.template.name
             ) == {:error, :forbidden}

      assert [%{outcome: :refused, reason: "missing_capability"}] =
               Enum.filter(
                 events("environment_template.read_entries"),
                 &(&1.details["application"] == c.caller)
               )
    end

    test "tells a name that is none to whoever may read it, and refuses anyone else", c do
      none = "nope-#{System.unique_integer([:positive])}"

      assert TemplateEntries.service_entries(c.owner, c.caller, none) == {:error, :not_found}

      assert TemplateEntries.service_entries(c.admin, none, c.template.name) ==
               {:error, :not_found}

      assert TemplateEntries.service_entries(c.deployer, none, c.template.name) ==
               {:error, :forbidden}

      assert TemplateEntries.service_entries(c.deployer, c.caller, none) == {:error, :forbidden}

      # Approving releases at the whole platform reads every entry, so a name that is none is told.
      approver = person_fixture()
      bind_role(approver, "ehos.process_owner")

      assert TemplateEntries.service_entries(Scope.for_person(approver), none, c.template.name) ==
               {:error, :not_found}
    end
  end

  test "a template that holds a service entry is not removed until the entry is", c do
    {:ok, _listed} = set(c, c.deployer)

    assert Ehos.Secrets.remove_template(c.admin, c.template) == {:error, :in_use}

    assert [%{details: %{"named_by" => named_by}}] =
             Enum.filter(
               events("environment_template.remove"),
               &(&1.details["template_id"] == c.template.id)
             )

    assert "service_entries" in named_by
    assert Templates.holds_entries?(c.template)
    assert MapSet.member?(Templates.holding_entries(), c.template.id)

    {:ok, _removed} =
      TemplateEntries.remove_service_entry(c.deployer, c.caller, c.template.name, c.service)

    refute Templates.holds_entries?(c.template)

    assert {:ok, %Template{removed_at: %DateTime{}}} =
             Ehos.Secrets.remove_template(c.admin, c.template)
  end

  defp remove(c, scope, application \\ nil, template \\ nil, service \\ nil),
    do:
      TemplateEntries.remove_service_entry(
        scope,
        application || c.caller,
        template || c.template.name,
        service || c.service
      )

  defp removals, do: events("environment_template.remove_service_entry")

  defp allowed_removal(c, scope, side),
    do: %{
      outcome: :allowed,
      reason: nil,
      actor_id: scope.person.id,
      capability: side_capability(side),
      details: %{
        "application" => c.caller,
        "template" => c.template.name,
        "template_id" => c.template.id,
        "service" => c.service,
        "source" => c.production.name,
        "side" => side
      }
    }

  defp side_capability("application"), do: "ehos.release.approve"
  defp side_capability("service"), do: "ehos.application.deploy"

  # Another application that calls the service, registered with no entry.
  defp caller_app_fixture(c) do
    name = "ledger-#{System.unique_integer([:positive])}"

    {:ok, _version, _created} =
      Ehos.Applications.submit_manifest(c.admin, caller_manifest(name, [c.service]))

    Ehos.Applications.get_application_by_name(name)
  end

  # Another utility service in force in production, under the name of `service`.
  defp promote_other(c, service),
    do: service_in_production(%{c | service: service.name})

  # Another utility service, registered and deployed nowhere.
  defp service_app_fixture(c) do
    name = "other-#{System.unique_integer([:positive])}"

    {:ok, _version, _created} =
      Ehos.Applications.submit_manifest(c.admin, service_manifest(name, []))

    Ehos.Applications.get_application_by_name(name)
  end
end
