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
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Environments.{TemplateServiceEntry, Templates}
  alias Ehos.TemplateEntries

  @moduletag evidence: "D-188"

  @hosts [
    %{"host" => "api.office.example.org", "port" => 443},
    %{"host" => "files.office.example.org", "port" => 443}
  ]
  @shown ["api.office.example.org:443", "files.office.example.org:443"]

  setup :verify_on_exit!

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

    test "refuses a service that is not a utility service, and a caller that is one", c do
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
             ) == {:error, :not_a_caller}
    end

    test "is refused to an agent that deploys the service", c do
      {:ok, agent} = Ehos.Agents.create_agent(c.deployer, "entries")
      # Bound directly, past what its owner holds, so only the person rule can refuse it.
      bind_role(agent, "ehos.administrator")

      assert set(c, %Scope{person: agent, via: :api}) == {:error, :not_a_person}
    end

    test "tells a name that is none only to someone who deploys at the whole platform", c do
      none = "nope-#{System.unique_integer([:positive])}"

      assert TemplateEntries.set_service_entry(
               c.admin,
               none,
               c.template.name,
               c.service,
               c.production.name
             ) == {:error, :not_found}

      assert TemplateEntries.set_service_entry(
               c.deployer,
               none,
               c.template.name,
               c.service,
               c.production.name
             ) == {:error, :forbidden}

      # A template alone that is none is told to whoever deploys the service.
      assert TemplateEntries.set_service_entry(
               c.deployer,
               c.caller,
               none,
               c.service,
               c.production.name
             ) == {:error, :not_found}
    end
  end

  describe "the application's side" do
    setup c do
      service_in_production(c, @hosts)
      :ok
    end

    test "is needed where the source's version names hosts, and keeps the hosts agreed to", c do
      assert {:ok, %{application_side: :waiting, hosts: @shown}} = set(c, c.deployer)

      assert {:ok, agreed} = agree(c, c.owner, Enum.reverse(@shown))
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

      assert [%{outcome: :allowed}, %{outcome: :refused, reason: "not_found"}] =
               events_of(c, "environment_template.remove_service_entry")
    end

    test "is refused to the application's side", c do
      {:ok, _listed} = set(c, c.deployer)

      assert TemplateEntries.remove_service_entry(
               c.owner,
               c.caller,
               c.template.name,
               c.service
             ) == {:error, :forbidden}
    end
  end

  describe "reading the service entries" do
    test "shows the application's people every entry, and a service's deployer theirs", c do
      {:ok, _listed} = set(c, c.deployer)

      assert {:ok, [_entry]} = TemplateEntries.service_entries(c.owner, c.caller, c.template.name)

      other = person_fixture()
      other_service = service_app_fixture(c)
      bind_role(other, "ehos.application_administrator", {:application, other_service.id})

      assert TemplateEntries.service_entries(Scope.for_person(other), c.caller, c.template.name) ==
               {:error, :forbidden}

      assert [%{outcome: :refused}] =
               Enum.filter(
                 events("environment_template.read_entries"),
                 &(&1.details["application"] == c.caller)
               )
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
  end

  # Another utility service, registered and deployed nowhere.
  defp service_app_fixture(c) do
    name = "other-#{System.unique_integer([:positive])}"

    {:ok, _version, _created} =
      Ehos.Applications.submit_manifest(c.admin, service_manifest(name, []))

    Ehos.Applications.get_application_by_name(name)
  end
end
