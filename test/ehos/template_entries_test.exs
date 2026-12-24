defmodule Ehos.TemplateEntriesTest do
  # D-161: an environment template holds, per application, role entries and a standing people
  # agreement, each set by whoever could give what it stands for. Each test names its template and
  # application uniquely, so the modules run at once without meeting on a name.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Environments.{Environment, TemplatePeopleAgreement, TemplateRoleEntry, Templates}
  alias Ehos.People.{Agreement, Agreements}
  alias Ehos.{RateLimits, TemplateEntries}

  @moduletag evidence: "D-161"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    name = "tryout#{System.unique_integer([:positive])}"
    version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), name))

    {:ok, template} =
      Templates.create(Scope.for_person(administrator), %{
        "name" => "previews-#{System.unique_integer([:positive])}"
      })

    binder = person_fixture()
    bind_role(binder, "ehos.application_administrator", {:application, version.application_id})

    %{
      application: name,
      application_id: version.application_id,
      template: template,
      administrator: Scope.for_person(administrator),
      binder: Scope.for_person(binder),
      tester: person_fixture()
    }
  end

  describe "setting a role entry" do
    test "keeps the person, the role and its setter, and records the decision", context do
      %{application: app, template: template, binder: binder, tester: tester} = context

      assert {:ok, %TemplateRoleEntry{} = entry} =
               TemplateEntries.set_role_entry(
                 binder,
                 app,
                 template.name,
                 tester.id,
                 "#{app}.accountant"
               )

      assert {entry.person_id, entry.role, entry.set_by_id, entry.template_id} ==
               {tester.id, "#{app}.accountant", binder.person.id, template.id}

      assert {:ok, [listed]} = TemplateEntries.role_entries(binder, app, template.name)
      assert listed == %{entry: entry, person: tester.email, set_by: binder.person.email}

      assert [event] = events("environment_template.set_role_entry", context.application_id)

      assert {event.outcome, event.actor_id, event.subject_id} ==
               {:allowed, binder.person.id, tester.id}

      assert event.capability == "ehos.role_binding.manage"
      assert event.details["role"] == "#{app}.accountant"
      assert event.details["template"] == template.name
    end

    test "is refused to a person who manages the template but not the application's role bindings",
         context do
      %{application: app, template: template, tester: tester} = context
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      assert TemplateEntries.set_role_entry(
               Scope.for_person(operator),
               app,
               template.name,
               tester.id,
               "#{app}.accountant"
             ) == {:error, :forbidden}

      assert Repo.all(TemplateRoleEntry) |> Enum.filter(&(&1.template_id == template.id)) == []

      assert [%Event{outcome: :refused, reason: "missing_capability"}] =
               events("environment_template.set_role_entry", context.application_id)
    end

    test "is refused to a person who manages the role bindings of another application only",
         context do
      %{application: app, template: template, tester: tester} = context
      other = platform_viewer_fixture()

      assert TemplateEntries.set_role_entry(
               Scope.for_person(other),
               app,
               template.name,
               tester.id,
               "#{app}.accountant"
             ) == {:error, :forbidden}
    end

    test "refuses a platform role, another application's role and what is no role name",
         context do
      %{application: app, template: template, binder: binder, tester: tester} = context

      for {role, refusal} <- [
            {"ehos.administrator", :platform_role},
            {"ehos.member", :platform_role},
            {"office.accountant", :wrong_application},
            {"accountant", :unknown_role},
            # No manifest can declare these, so no version would ever bind them.
            {"#{app}.", :unknown_role},
            {"#{app}.Has Space", :unknown_role},
            {"#{app}.a.b", :unknown_role},
            {"#{app}.1st", :unknown_role},
            {"#{app}." <> String.duplicate("a", 300), :unknown_role},
            {nil, :unknown_role},
            {7, :unknown_role}
          ] do
        assert TemplateEntries.set_role_entry(binder, app, template.name, tester.id, role) ==
                 {:error, refusal},
               "#{inspect(role)} was not refused #{refusal}"
      end

      assert TemplateEntries.role_entries(binder, app, template.name) == {:ok, []}
    end

    test "refuses an agent, a disabled person and an id that names no one", context do
      %{application: app, template: template, binder: binder} = context
      disabled = person_fixture()
      Repo.update!(Person.disabled_changeset(disabled, DateTime.utc_now(:second)))
      agent = agent_principal()

      for id <- [disabled.id, agent.id, Ecto.UUID.generate(), "nobody", nil] do
        assert TemplateEntries.set_role_entry(binder, app, template.name, id, "#{app}.accountant") ==
                 {:error, :unknown_principal},
               "#{inspect(id)} was not refused"
      end
    end

    # D-145: a person looping on a change they may not make is refused, unrecorded past the bound.
    test "does not record a refused change past the bound of the person refused", context do
      %{application: app, template: template, tester: tester} = context
      set = "environment_template.set_role_entry_refused:principal:#{tester.id}"
      agree = "environment_template.agree_people_refused:principal:#{tester.id}"
      RateLimits.stub_hits(%{set => {:deny, 0}, agree => {:deny, 0}})
      as_tester = Scope.for_person(tester)

      assert TemplateEntries.set_role_entry(
               as_tester,
               app,
               template.name,
               tester.id,
               "#{app}.reader"
             ) ==
               {:error, :forbidden}

      assert TemplateEntries.agree_people(as_tester, app, template.name) == {:error, :forbidden}
      assert_received {:hit, ^set, 60_000, 60, 1}
      assert_received {:hit, ^agree, 60_000, 60, 1}
      assert events_named("environment_template.set_role_entry") == []
      assert events_named("environment_template.agree_people") == []
    end

    @tag evidence: "FM-21"
    test "does not record a change refused to a person who may make it, past their bound",
         context do
      %{application: app, template: template, binder: binder, tester: tester} = context
      %{administrator: administrator} = context

      set =
        "environment_template.set_role_entry_refused_in_decision:principal:#{binder.person.id}"

      remove =
        "environment_template.remove_role_entry_refused_in_decision:principal:#{binder.person.id}"

      withdraw =
        "environment_template.withdraw_people_refused_in_decision:principal:#{administrator.person.id}"

      RateLimits.stub_hits(%{set => {:deny, 0}, remove => {:deny, 0}, withdraw => {:deny, 0}})

      assert TemplateEntries.set_role_entry(binder, app, template.name, tester.id, "accountant") ==
               {:error, :unknown_role}

      assert TemplateEntries.remove_role_entry(binder, app, template.name, Ecto.UUID.generate()) ==
               {:error, :not_found}

      assert TemplateEntries.withdraw_people(administrator, app, template.name) ==
               {:error, :not_found}

      assert_received {:hit, ^set, 60_000, 60, 1}
      assert_received {:hit, ^remove, 60_000, 60, 1}
      assert_received {:hit, ^withdraw, 60_000, 60, 1}
      assert events_named("environment_template.set_role_entry") == []
      assert events_named("environment_template.remove_role_entry") == []
      assert events_named("environment_template.withdraw_people") == []
    end

    @tag evidence: "FM-21"
    test "records a missing capability of an action while the person's refusals of it in a decision are past their bound",
         context do
      %{application: app, template: template, binder: binder, tester: tester} = context

      set =
        "environment_template.set_role_entry_refused_in_decision:principal:#{binder.person.id}"

      RateLimits.stub_hits(%{set => {:deny, 0}})

      assert TemplateEntries.set_role_entry(binder, app, template.name, tester.id, "accountant") ==
               {:error, :unknown_role}

      Repo.delete_all(from b in RoleBinding, where: b.principal_id == ^binder.person.id)

      assert TemplateEntries.set_role_entry(
               binder,
               app,
               template.name,
               tester.id,
               "#{app}.reader"
             ) ==
               {:error, :forbidden}

      assert [%Event{outcome: :refused, reason: "missing_capability"}] =
               events_named("environment_template.set_role_entry")
    end

    test "is refused to an agent, even one that holds the capability, and recorded as such",
         context do
      %{application: app, template: template, binder: binder, tester: tester} = context
      # An administrator's agent, bound as one, holds every capability, so only the person rule
      # can refuse it. An agent that holds none is refused as anyone else is (#1689).
      {:ok, agent} = Ehos.Agents.create_agent(context.administrator, "entries")
      bind_role(agent, "ehos.administrator")
      as_agent = %Scope{person: agent, via: :api}

      {:ok, entry} =
        TemplateEntries.set_role_entry(binder, app, template.name, tester.id, "#{app}.reader")

      assert TemplateEntries.set_role_entry(
               as_agent,
               app,
               template.name,
               tester.id,
               "#{app}.accountant"
             ) ==
               {:error, :not_a_person}

      assert TemplateEntries.remove_role_entry(as_agent, app, template.name, entry.id) ==
               {:error, :not_a_person}

      assert TemplateEntries.agree_people(as_agent, app, template.name) == {:error, :not_a_person}

      assert TemplateEntries.withdraw_people(as_agent, app, template.name) ==
               {:error, :not_a_person}

      assert {:ok, [%{entry: ^entry}]} = TemplateEntries.role_entries(binder, app, template.name)

      assert [%Event{outcome: :refused, reason: "not_a_person"}] =
               events("environment_template.agree_people", context.application_id)
    end

    test "takes a person who has not joined yet", context do
      %{application: app, template: template, binder: binder} = context
      invited = unconfirmed_person_fixture()

      assert {:ok, %TemplateRoleEntry{}} =
               TemplateEntries.set_role_entry(
                 binder,
                 app,
                 template.name,
                 invited.id,
                 "#{app}.accountant"
               )
    end

    test "refuses the same entry twice", context do
      %{application: app, template: template, binder: binder, tester: tester} = context
      role = "#{app}.accountant"

      assert {:ok, _entry} =
               TemplateEntries.set_role_entry(binder, app, template.name, tester.id, role)

      assert TemplateEntries.set_role_entry(binder, app, template.name, tester.id, role) ==
               {:error, :already_set}
    end

    test "refuses one past 200 for the application, and records the limit", context do
      %{application: app, template: template, binder: binder, tester: tester} = context
      now = DateTime.utc_now(:second)

      Repo.insert_all(
        TemplateRoleEntry,
        for n <- 1..200 do
          %{
            id: Ecto.UUID.generate(),
            template_id: template.id,
            application_id: context.application_id,
            person_id: tester.id,
            role: "#{app}.role#{n}",
            set_by_id: binder.person.id,
            inserted_at: now,
            updated_at: now
          }
        end
      )

      assert TemplateEntries.set_role_entry(
               binder,
               app,
               template.name,
               tester.id,
               "#{app}.one_more"
             ) ==
               {:error, :too_many_entries}

      assert [%Event{outcome: :refused, reason: "too_many_entries", details: %{"limit" => 200}}] =
               events("environment_template.set_role_entry", context.application_id)
    end

    test "tells an unknown template only to someone who manages the application's role bindings",
         context do
      %{application: app, binder: binder, tester: tester} = context

      assert TemplateEntries.set_role_entry(
               binder,
               app,
               "nothing",
               tester.id,
               "#{app}.accountant"
             ) ==
               {:error, :not_found}

      assert TemplateEntries.set_role_entry(
               Scope.for_person(tester),
               app,
               "nothing",
               tester.id,
               "#{app}.accountant"
             ) == {:error, :forbidden}

      assert TemplateEntries.set_role_entry(binder, "nothing", "nothing", tester.id, "a.b") ==
               {:error, :forbidden}
    end
  end

  describe "removing a role entry" do
    test "removes it from the template and records the decision", context do
      %{application: app, template: template, binder: binder, tester: tester} = context

      {:ok, entry} =
        TemplateEntries.set_role_entry(binder, app, template.name, tester.id, "#{app}.accountant")

      assert {:ok, %TemplateRoleEntry{id: id}} =
               TemplateEntries.remove_role_entry(binder, app, template.name, entry.id)

      assert id == entry.id
      assert TemplateEntries.role_entries(binder, app, template.name) == {:ok, []}

      assert [%Event{outcome: :allowed, subject_id: subject}] =
               events("environment_template.remove_role_entry", context.application_id)

      assert subject == tester.id
    end

    test "refuses an entry the template does not hold for the application", context do
      %{application: app, template: template, binder: binder} = context

      for id <- [Ecto.UUID.generate(), "nothing"] do
        assert TemplateEntries.remove_role_entry(binder, app, template.name, id) ==
                 {:error, :not_found}
      end
    end

    test "is refused to someone who does not manage the application's role bindings", context do
      %{application: app, template: template, binder: binder, tester: tester} = context

      {:ok, entry} =
        TemplateEntries.set_role_entry(binder, app, template.name, tester.id, "#{app}.accountant")

      assert TemplateEntries.remove_role_entry(
               Scope.for_person(tester),
               app,
               template.name,
               entry.id
             ) ==
               {:error, :forbidden}

      assert Repo.get(TemplateRoleEntry, entry.id)
    end
  end

  describe "reading the role entries" do
    test "is refused, and recorded, to someone who does not manage the application's role bindings",
         context do
      %{application: app, template: template, tester: tester} = context

      assert TemplateEntries.role_entries(Scope.for_person(tester), app, template.name) ==
               {:error, :forbidden}

      assert [%Event{outcome: :refused}] = events_named("environment_template.read_entries")
    end

    # D-145: a reader looping on what they may not read is refused, unrecorded past the bound.
    test "does not record a refused read past the bound of the person refused", context do
      %{application: app, template: template, tester: tester} = context
      key = "environment_template.read_entries_refused:principal:#{tester.id}"
      RateLimits.stub_hits(%{key => {:deny, 0}})

      assert TemplateEntries.role_entries(Scope.for_person(tester), app, template.name) ==
               {:error, :forbidden}

      assert TemplateEntries.role_entries(Scope.for_person(tester), "nothing", template.name) ==
               {:error, :forbidden}

      assert_received {:hit, ^key, 60_000, 60, 1}
      assert events_named("environment_template.read_entries") == []
    end
  end

  describe "the standing people agreement" do
    test "is set and withdrawn by a person who holds ehos.people.manage at the whole platform",
         context do
      %{application: app, template: template, administrator: administrator} = context

      assert TemplateEntries.people_agreement(administrator, app, template.name) == {:ok, nil}

      assert {:ok, %{agreement: %TemplatePeopleAgreement{} = agreement, agreed_by: email} = given} =
               TemplateEntries.agree_people(administrator, app, template.name)

      assert {agreement.agreed_by_id, email} ==
               {administrator.person.id, administrator.person.email}

      assert TemplateEntries.people_agreement(administrator, app, template.name) == {:ok, given}

      # Set again without a change, as D-81's agreement is, by another people manager too.
      other = person_fixture()
      bind_role(other, "ehos.administrator")

      assert TemplateEntries.agree_people(Scope.for_person(other), app, template.name) ==
               {:ok, given}

      assert {:ok, %{agreement: %TemplatePeopleAgreement{id: id}, agreed_by: ^email}} =
               TemplateEntries.withdraw_people(administrator, app, template.name)

      assert id == agreement.id

      assert TemplateEntries.people_agreement(administrator, app, template.name) == {:ok, nil}

      assert TemplateEntries.withdraw_people(administrator, app, template.name) ==
               {:error, :not_found}

      assert [%Event{outcome: :allowed}, %Event{outcome: :allowed}] =
               events("environment_template.agree_people", context.application_id)
    end

    test "is refused to a person who manages the application's role bindings but not people",
         context do
      %{application: app, template: template, binder: binder} = context

      assert TemplateEntries.agree_people(binder, app, template.name) == {:error, :forbidden}
      assert TemplateEntries.people_agreement(binder, app, template.name) == {:error, :forbidden}

      assert [%Event{outcome: :refused, reason: "missing_capability"}] =
               events("environment_template.agree_people", context.application_id)
    end

    test "is refused to a person who manages people only within one application", context do
      %{application: app, template: template, application_id: application_id} = context
      local = person_fixture()
      bind_role(local, "ehos.administrator", {:application, application_id})

      assert TemplateEntries.agree_people(Scope.for_person(local), app, template.name) ==
               {:error, :forbidden}
    end
  end

  describe "the agreement an environment gets from its template" do
    # What the deployment asks bounds what it reads, not what the environment gets (D-259).
    @tag evidence: "D-259"
    test "is given to a deployment that asks for the people, in either form, and to no other",
         context do
      %{application: app, template: template, administrator: administrator} = context
      {:ok, _standing} = TemplateEntries.agree_people(administrator, app, template.name)

      environment =
        Repo.insert!(%Environment{
          name: "own#{System.unique_integer([:positive])}",
          type: :ephemeral,
          application_id: context.application_id,
          template_id: template.id,
          created_by_id: administrator.person.id,
          expires_at: DateTime.add(DateTime.utc_now(:second), 1, :day)
        })

      deployment = fn spec ->
        %{
          application_id: context.application_id,
          environment_id: environment.id,
          deployed_through_id: nil,
          spec: spec
        }
      end

      # One that asks nothing of the people gets nothing.
      assert TemplateEntries.give_people_agreement(administrator, deployment.(%{})) == {:ok, nil}
      refute Agreements.any?(context.application_id, environment.id)

      in_parts = %{
        "people" => "read",
        "peopleAccess" => %{"list" => "application", "capabilities" => "check"}
      }

      # The template's parts, whatever the deployment asks.
      assert {:ok, %Agreement{list: :company, checks_capabilities: false}} =
               TemplateEntries.give_people_agreement(administrator, deployment.(in_parts))
    end

    @tag evidence: "D-259"
    test "takes both parts, and setting them again changes both and who set them", context do
      %{application: app, template: template, administrator: administrator} = context
      other = person_fixture()
      bind_role(other, "ehos.administrator")
      other = Scope.for_person(other)

      for {scope, named, parts} <- [
            {administrator, %{"list" => "application", "capabilities" => "check"},
             {:application, true}},
            {other, %{"list" => "company"}, {:company, false}},
            {administrator, %{"list" => "company", "capabilities" => "check"}, {:company, true}},
            {other, %{"list" => "application"}, {:application, false}}
          ] do
        assert {:ok, %{agreement: agreement, agreed_by: by}} =
                 TemplateEntries.agree_people(scope, app, template.name, named)

        assert {agreement.list, agreement.checks_capabilities} == parts
        assert {agreement.agreed_by_id, by} == {scope.person.id, scope.person.email}

        assert {:ok, %{agreement: ^agreement}} =
                 TemplateEntries.people_agreement(administrator, app, template.name)
      end

      # An older ehosctl, which names no part, changes neither, nor who set them.
      assert {:ok, %{agreement: kept}} =
               TemplateEntries.agree_people(administrator, app, template.name, %{})

      assert {kept.list, kept.checks_capabilities, kept.agreed_by_id} ==
               {:application, false, other.person.id}

      {:ok, _} = TemplateEntries.withdraw_people(administrator, app, template.name)

      assert "environment_template.agree_people"
             |> events(context.application_id)
             |> Enum.frequencies_by(&{&1.details["list"], &1.details["capabilities"]}) ==
               %{
                 {"application", "check"} => 1,
                 {"application", nil} => 2,
                 {"company", "check"} => 1,
                 {"company", nil} => 1
               }

      assert [%{details: %{"list" => "application", "capabilities" => nil}}] =
               events("environment_template.withdraw_people", context.application_id)
    end

    @tag evidence: "D-259"
    test "with no part named is for the whole company with no check, and is refused with others",
         context do
      %{application: app, template: template, administrator: administrator} = context

      for named <- [
            %{"list" => "everyone"},
            %{"capabilities" => "check"},
            %{"lists" => "company"}
          ] do
        assert TemplateEntries.agree_people(administrator, app, template.name, named) ==
                 {:error, :invalid}
      end

      assert {:ok, %{agreement: agreement}} =
               TemplateEntries.agree_people(administrator, app, template.name, %{})

      assert {agreement.list, agreement.checks_capabilities} == {:company, false}
    end
  end

  describe "removing a template" do
    test "is refused while it holds a role entry or a standing agreement, and then allowed",
         context do
      %{application: app, template: template, binder: binder, tester: tester} = context
      administrator = context.administrator

      {:ok, entry} =
        TemplateEntries.set_role_entry(binder, app, template.name, tester.id, "#{app}.accountant")

      {:ok, _agreement} = TemplateEntries.agree_people(administrator, app, template.name)

      assert Ehos.Secrets.remove_template(administrator, template) == {:error, :in_use}

      assert [%Event{reason: "in_use", details: %{"named_by" => named_by}}] =
               Repo.all(
                 from e in Event,
                   where:
                     e.action == "environment_template.remove" and
                       fragment("?->>'template_id' = ?", e.details, ^template.id)
               )

      assert named_by == ["role_entries", "people_agreements"]

      # What another context holds of it is named first.
      assert Templates.remove(administrator, template, fn _id -> ["secrets"] end) ==
               {:error, :in_use}

      named =
        Repo.all(
          from e in Event,
            where:
              e.action == "environment_template.remove" and
                fragment("?->>'template_id' = ?", e.details, ^template.id),
            select: e.details["named_by"]
        )

      assert Enum.sort(named) == [
               ["role_entries", "people_agreements"],
               ["secrets", "role_entries", "people_agreements"]
             ]

      {:ok, _removed} = TemplateEntries.remove_role_entry(binder, app, template.name, entry.id)
      {:ok, _withdrawn} = TemplateEntries.withdraw_people(administrator, app, template.name)

      assert {:ok, _removed} = Ehos.Secrets.remove_template(administrator, template)
    end
  end

  defp events(action, application_id) do
    Repo.all(
      from e in Event,
        where: e.action == ^action and e.application_id == ^application_id,
        order_by: e.occurred_at
    )
  end

  defp events_named(action) do
    Repo.all(from e in Event, where: e.action == ^action, order_by: e.occurred_at)
  end

  defp agent_principal do
    Repo.insert!(%Ehos.Authority.Principal{kind: :agent})
  end
end
