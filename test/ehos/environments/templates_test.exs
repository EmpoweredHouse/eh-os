defmodule Ehos.Environments.TemplatesTest do
  # D-98: the templates ephemeral environments are made from are the installation's, changed only
  # by decisions of whoever holds ehos.environment.manage, and never name a production resource.
  # Not async: a template's name and the default are unique across the installation, and two tests
  # holding their sandbox transactions open on the same name or both on a default wait on each
  # other's index entries until PostgreSQL finds a deadlock. Decisions themselves are short.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Environments.{SettingsImpl, SettingsMock, Template, TemplateBinding, Templates}
  alias Ehos.Resources
  alias Ehos.Secrets

  @moduletag evidence: "D-98"

  setup do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    %{operator: Scope.for_person(operator)}
  end

  defp events(action),
    do: Repo.all(from e in Event, where: e.action == ^action, order_by: e.occurred_at)

  defp template!(operator, attrs) do
    {:ok, template} = Templates.create(operator, attrs)
    template
  end

  describe "creating a template" do
    test "inserts it and records the decision", %{operator: operator} do
      assert {:ok, %Template{name: "standard", seed_profile: "demo", default: true} = template} =
               Templates.create(operator, %{
                 "name" => "standard",
                 "seed_profile" => "demo",
                 "default" => true
               })

      assert template.bindings == []
      assert Templates.get_template_by_name("standard").id == template.id
      assert Templates.default_template().id == template.id

      assert [event] = events("environment_template.create")
      assert event.outcome == :allowed
      assert event.actor_id == operator.person.id
      assert event.capability == "ehos.environment.manage"
      assert event.details["name"] == "standard"
      assert event.details["template_id"] == template.id
    end

    test "is refused, and recorded, to someone without ehos.environment.manage" do
      deployer = person_fixture()
      bind_role(deployer, "ehos.application_administrator")

      assert {:error, :forbidden} =
               Templates.create(Scope.for_person(deployer), %{
                 "name" => "standard",
                 "default" => "true"
               })

      assert Templates.list_templates() == []

      # As an allowed decision records it, whichever way it was sent.
      assert [%Event{outcome: :refused, reason: "forbidden", details: %{"default" => true}}] =
               events("environment_template.create")
    end

    test "is refused for a name that is not a label, or taken", %{operator: operator} do
      for name <- ["Standard", "-a", "a-", "a_b", "", String.duplicate("a", 64)] do
        assert {:error, %Ecto.Changeset{} = changeset} =
                 Templates.create(operator, %{"name" => name}),
               "#{inspect(name)} was accepted"

        assert errors_on(changeset)[:name] != nil
      end

      template!(operator, %{"name" => "standard"})
      assert {:error, changeset} = Templates.create(operator, %{"name" => "standard"})
      assert "is already a template's name" in errors_on(changeset).name

      assert {:error, changeset} = Templates.create(operator, %{"name" => "new"})
      assert "is reserved, the console's page for a new template" in errors_on(changeset).name
    end

    test "a seed profile is a plain word, since an application's seed is given it as a variable",
         %{operator: operator} do
      for profile <- ["Demo", "de mo", "demo;rm", "de-mo", String.duplicate("a", 64)] do
        assert {:error, changeset} =
                 Templates.create(operator, %{"name" => "standard", "seed_profile" => profile}),
               "#{inspect(profile)} was accepted"

        assert errors_on(changeset)[:seed_profile] != nil
      end
    end

    test "made the default, it takes that place from the template that had it, and says so",
         %{operator: operator} do
      first = template!(operator, %{"name" => "first", "default" => true})
      second = template!(operator, %{"name" => "second", "default" => true})

      assert Templates.default_template().id == second.id
      refute Repo.get!(Template, first.id).default

      assert [made_first, made_second] = events("environment_template.create")
      assert made_first.details["default"] == true
      refute Map.has_key?(made_first.details, "default_taken_from")
      assert made_second.details["default_taken_from"] == ["first"]
    end

    test "a default that is not true or false is refused as a field, not a crash",
         %{operator: operator} do
      assert {:error, changeset} =
               Templates.create(operator, %{"name" => "standard", "default" => nil})

      assert errors_on(changeset)[:default]

      template = template!(operator, %{"name" => "other"})
      assert {:error, changeset} = Templates.update(operator, template, %{"default" => nil})
      assert errors_on(changeset)[:default]
    end
  end

  describe "changing a template" do
    test "sets its seed profile and makes it the default", %{operator: operator} do
      other = template!(operator, %{"name" => "other", "default" => true})
      template = template!(operator, %{"name" => "standard"})

      assert {:ok, %Template{seed_profile: "minimal", default: true}} =
               Templates.update(operator, template, %{
                 "seed_profile" => "minimal",
                 "default" => true
               })

      assert Templates.default_template().id == template.id
      refute Repo.get!(Template, other.id).default
      assert [%Event{outcome: :allowed}] = events("environment_template.update")
    end

    test "is refused for a template removed meanwhile", %{operator: operator} do
      template = template!(operator, %{"name" => "standard"})
      {:ok, _} = Secrets.remove_template(operator, template)

      assert {:error, :not_found} = Templates.update(operator, template, %{"seed_profile" => "x"})
    end
  end

  describe "a template's quota and limits" do
    test "are kept as given, values as strings, and recorded", %{operator: operator} do
      limits = [
        %{
          "type" => "Container",
          "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
          "default" => %{"memory" => "256Mi"},
          "max" => %{"memory" => "2Gi"}
        }
      ]

      assert {:ok, %Template{quota: %{"pods" => "10", "limits.memory" => "4Gi"}, limits: ^limits}} =
               Templates.create(operator, %{
                 "name" => "large",
                 "quota" => %{"pods" => 10, "limits.memory" => "4Gi"},
                 "limits" => limits
               })

      assert [%Event{outcome: :allowed, details: details}] =
               events("environment_template.create")

      assert details["quota"] == %{"pods" => "10", "limits.memory" => "4Gi"}
      assert details["limits"] == limits
    end

    test "above the ceiling, or naming a key it does not, are refused as a field, and recorded",
         %{operator: operator} do
      for {attrs, field, why} <- [
            {%{"quota" => %{"pods" => "21"}}, :quota, "pods is more than the ceiling's 20"},
            {%{"quota" => %{"requests.storage" => "1Gi"}}, :quota,
             "requests.storage is not a key the ceiling names"},
            {%{"quota" => "lots"}, :quota, "is invalid"},
            {%{"limits" => [%{"type" => "Pod"}]}, :limits, "holds items of type Container only"},
            # The merged quota's limits.memory is the chart's 2Gi.
            {%{
               "limits" => [
                 %{
                   "type" => "Container",
                   "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
                   "default" => %{"memory" => "256Mi"},
                   "max" => %{"memory" => "3Gi"}
                 }
               ]
             }, :limits, "a container's max.memory is more than the quota's limits.memory, 2Gi"}
          ] do
        assert {:error, %Ecto.Changeset{} = changeset} =
                 Templates.create(operator, Map.put(attrs, "name", "big"))

        assert {^why, _} = changeset.errors[field], "#{inspect(attrs)}"
      end

      assert length(events("environment_template.create")) == 5
      refute Templates.get_template_by_name("big")
    end

    test "changed, or given back to the chart with nil, move no environment made before",
         %{operator: operator} do
      template = template!(operator, %{"name" => "large", "quota" => %{"pods" => "10"}})

      assert {:ok, %Template{quota: %{"pods" => "12"}}} =
               Templates.update(operator, template, %{"quota" => %{"pods" => "12"}})

      assert {:ok, %Template{quota: nil, limits: nil}} =
               Templates.update(operator, Repo.get!(Template, template.id), %{
                 "quota" => nil,
                 "limits" => nil
               })
    end
  end

  describe "a template above a ceiling the chart lowered since" do
    test "still takes a change to anything but its quota, and an empty quota is the installation's",
         %{operator: operator} do
      template = template!(operator, %{"name" => "large", "quota" => %{"pods" => "10"}})

      mock_ephemeral(
        ceiling: %{
          "pods" => "8",
          "requests.cpu" => "2",
          "requests.memory" => "4Gi",
          "limits.memory" => "8Gi"
        },
        quota: %{"pods" => "6"}
      )

      assert {:ok, %Template{default: true}} =
               Templates.update(operator, template, %{"default" => true})

      # Its stored quota sent again, as a number, is no change to it.
      assert {:ok, %Template{quota: %{"pods" => "10"}}} =
               Templates.update(operator, Repo.get!(Template, template.id), %{
                 "seed_profile" => "demo",
                 "quota" => %{"pods" => 10}
               })

      assert {:error, %Ecto.Changeset{errors: [quota: {"pods is more than the ceiling's 8", _}]}} =
               Templates.update(operator, Repo.get!(Template, template.id), %{
                 "quota" => %{"pods" => "9"}
               })

      assert {:ok, %Template{quota: nil, limits: nil}} =
               Templates.update(operator, Repo.get!(Template, template.id), %{
                 "quota" => %{},
                 "limits" => []
               })
    end
  end

  describe "removing a template" do
    test "keeps its row, takes away its default and frees its name", %{operator: operator} do
      template = template!(operator, %{"name" => "standard", "default" => true})

      assert {:ok, %Template{removed_at: %DateTime{}, default: false}} =
               Secrets.remove_template(operator, template)

      assert Templates.get_template_by_name("standard") == nil
      assert Templates.default_template() == nil
      assert Repo.get(Template, template.id)
      assert {:ok, _again} = Templates.create(operator, %{"name" => "standard"})
      assert [%Event{outcome: :allowed} = event] = events("environment_template.remove")
      assert event.details["was_default"] == true
    end

    test "is refused to someone without ehos.environment.manage", %{operator: operator} do
      template = template!(operator, %{"name" => "standard"})

      assert {:error, :forbidden} =
               Secrets.remove_template(Scope.for_person(person_fixture()), template)

      assert Templates.get_template_by_name("standard")
    end
  end

  describe "the checks a caller gives" do
    test "bind/4 asks its check in the decision's transaction, and records its refusal",
         %{operator: operator} do
      template = template!(operator, %{"name" => "standard"})
      resource = resource_fixture(serves: :non_production)
      test_pid = self()

      refusing = fn given ->
        send(test_pid, {:checked, given.id, Repo.in_transaction?()})
        {:error, :across_the_line}
      end

      resource_id = resource.id

      assert {:error, :across_the_line} = Templates.bind(operator, template, resource, refusing)
      assert_received {:checked, ^resource_id, true}
      assert Templates.get_template_by_name("standard").bindings == []

      assert [%{outcome: :refused, reason: "across_the_line"}] =
               events("environment_template.bind")
    end

    test "remove/3 asks held_by with the template's id in its transaction, and records what it names",
         %{operator: operator} do
      template = template!(operator, %{"name" => "standard"})
      test_pid = self()

      held_by = fn id ->
        send(test_pid, {:held_by, id, Repo.in_transaction?()})
        ["secrets"]
      end

      template_id = template.id

      assert {:error, :in_use} = Templates.remove(operator, template, held_by)
      assert_received {:held_by, ^template_id, true}
      assert Templates.get_template_by_name("standard")

      assert [%{reason: "in_use"} = event] = events("environment_template.remove")
      assert event.details["named_by"] == ["secrets"]
    end
  end

  describe "naming a template's resource" do
    test "names one serving non-production, in place of the one it named", %{operator: operator} do
      template = template!(operator, %{"name" => "standard"})
      first = resource_fixture(serves: :non_production)
      second = resource_fixture(serves: :non_production)

      assert {:ok, _} = Resources.bind_template(operator, template, first)
      assert {:ok, binding} = Resources.bind_template(operator, template, second)
      assert binding.resource_id == second.id

      assert [%{kind: "postgres", resource_id: resource_id}] =
               Templates.get_template_by_name("standard").bindings

      assert resource_id == second.id

      assert [_, replaced] = events("environment_template.bind")
      assert replaced.details["replaced"] == first.id
      assert replaced.details["resource"] == second.name
    end

    test "refuses one serving production, so no environment made from it reaches production's data",
         %{operator: operator} do
      template = template!(operator, %{"name" => "standard"})

      assert {:error, :across_the_line} =
               Resources.bind_template(
                 operator,
                 template,
                 resource_fixture(serves: :production)
               )

      assert {:error, :not_classified} =
               Resources.bind_template(operator, template, resource_fixture(serves: nil))

      assert Templates.get_template_by_name("standard").bindings == []

      assert [%{reason: "across_the_line"}, %{reason: "not_classified"}] =
               events("environment_template.bind")
    end

    test "the database keeps one resource per kind of need", %{operator: operator} do
      template = template!(operator, %{"name" => "standard"})

      {:ok, _} =
        Resources.bind_template(
          operator,
          template,
          resource_fixture(serves: :non_production)
        )

      assert {:error, changeset} =
               %TemplateBinding{
                 template_id: template.id,
                 kind: "postgres",
                 resource_id: resource_fixture(serves: :non_production).id
               }
               |> TemplateBinding.changeset(%{})
               |> Repo.insert()

      assert errors_on(changeset)[:template_id]
    end
  end

  describe "removing a template's resource" do
    test "removes the one of that kind, and refuses a kind it does not name",
         %{operator: operator} do
      template = template!(operator, %{"name" => "standard"})

      {:ok, _} =
        Resources.bind_template(
          operator,
          template,
          resource_fixture(serves: :non_production)
        )

      assert {:ok, _} = Templates.unbind(operator, template, "postgres")
      assert Templates.get_template_by_name("standard").bindings == []
      assert {:error, :no_binding} = Templates.unbind(operator, template, "postgres")

      assert [%{outcome: :allowed}, %{outcome: :refused, reason: "no_binding"}] =
               events("environment_template.unbind")

      {:ok, _} = Secrets.remove_template(operator, template)
      assert {:error, :not_found} = Templates.unbind(operator, template, "postgres")
    end
  end

  describe "reading the templates" do
    test "needs one of the platform capabilities, as the environments do", %{operator: operator} do
      template!(operator, %{"name" => "standard"})

      assert {:ok, [%Template{name: "standard"}]} = Templates.list(platform_scope())
      assert {:ok, %Template{name: "standard"}} = Templates.fetch(platform_scope(), "standard")
      assert {:error, :not_found} = Templates.fetch(platform_scope(), "nothing")

      nobody = Scope.for_person(person_fixture())
      assert {:error, :forbidden} = Templates.list(nobody)
      assert {:error, :forbidden} = Templates.fetch(nobody, "standard")
    end
  end

  defp platform_scope, do: Scope.for_person(platform_viewer_fixture())

  # The installation's ephemeral settings, with `over` in place of what it names.
  defp mock_ephemeral(over),
    do:
      Hammox.stub(SettingsMock, :ephemeral, fn ->
        Map.merge(SettingsImpl.ephemeral(), Map.new(over))
      end)
end
