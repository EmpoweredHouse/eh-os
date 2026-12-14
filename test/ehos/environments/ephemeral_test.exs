defmodule Ehos.Environments.EphemeralTest do
  # D-98, D-100: an ephemeral environment belongs to one application, is made from a template by
  # whoever may deploy it, expires, is capped, and is removed only by name; a production one is
  # removed only by whoever holds ehos.environment.remove_production.
  #
  # Not async: templates share a unique default (see Ehos.Environments.TemplatesTest).
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Ehos.ClusterMocks
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Cluster.Quota
  alias Ehos.Environments

  alias Ehos.Environments.{
    ClusterMock,
    Environment,
    Ephemeral,
    Quotas,
    SettingsImpl,
    SettingsMock,
    Templates
  }

  alias Ehos.Resources

  @moduletag evidence: "D-98"

  setup :verify_on_exit!

  setup do
    mock_environment_status_not_found()
    mock_apply_environment_ok()
    mock_delete_environment_ok()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    {:ok, template} = Templates.create(admin, %{"name" => "standard", "default" => true})
    resource = resource_fixture(name: "trials", serves: :non_production)
    {:ok, _} = Resources.bind_template(admin, template, resource)

    ledger = Repo.insert!(%Application{name: "ledger"})
    other = Repo.insert!(%Application{name: "other"})

    deployer = person_fixture()
    bind_role(deployer, "ehos.application_administrator", {:application, ledger.id})

    %{
      admin: admin,
      deployer: Scope.for_person(deployer),
      ledger: ledger,
      other: other,
      resource: resource
    }
  end

  defp events(action),
    do: Repo.all(from e in Event, where: e.action == ^action, order_by: e.occurred_at)

  defp ephemeral!(scope, name, attrs \\ %{}) do
    {:ok, environment} =
      Ehos.EnvironmentLifecycle.create_ephemeral(
        scope,
        Map.merge(%{"name" => name, "application" => "ledger"}, attrs)
      )

    environment
  end

  describe "the settings" do
    test "are read from the chart's JSON, over the defaults" do
      assert {:ok, %{default_hours: 12, per_application: 2}} =
               Ephemeral.settings(
                 ~s({"defaultHours": 12, "perApplication": 2}),
                 production_quota()
               )

      assert {:ok, %{}} = Ephemeral.settings("{}", production_quota())
    end

    test "are configured from EHOS_EPHEMERAL over the defaults, the defaults when it is unset, and refused otherwise" do
      assert [settings: defaults] = Ephemeral.from_env!(%{}, production_quota())

      assert Ephemeral.from_env!(%{"EHOS_EPHEMERAL" => "{}"}, production_quota()) == [
               settings: defaults
             ]

      assert Ephemeral.from_env!(
               %{"EHOS_EPHEMERAL" => ~s({"defaultHours": 12})},
               production_quota()
             ) ==
               [settings: %{defaults | default_hours: 12}]

      assert_raise ArgumentError, ~r/^EHOS_EPHEMERAL: /, fn ->
        Ephemeral.from_env!(%{"EHOS_EPHEMERAL" => "[]"}, production_quota())
      end
    end

    # D-160: the defaults, which hold where the chart gives no EHOS_EPHEMERAL, are the chart's own;
    # its empty ceiling is production's quota, which Ehos.Environments.Quotas holds alone (#1266).
    test "default to the chart's environments.ephemeral" do
      %{"environments" => %{"ephemeral" => chart}} =
        YamlElixir.read_from_file!("deploy/charts/ehos/values.yaml")

      [settings: defaults] = Ephemeral.from_env!(%{}, production_quota())

      assert Map.take(defaults, [:default_hours, :max_hours, :per_application, :per_installation]) ==
               %{
                 default_hours: chart["defaultHours"],
                 max_hours: chart["maxHours"],
                 per_application: chart["perApplication"],
                 per_installation: chart["perInstallation"]
               }

      assert defaults.given_quota == Quota.normalized(chart["quota"])
      assert defaults.quota == Quota.filled(defaults.given_quota, defaults.ceiling)
      assert defaults.limits == Quota.normalized_limits(chart["limits"])
      assert defaults.ceiling == production_quota()
      assert chart["ceiling"] == %{}
    end

    # #1266: a ceiling the chart leaves out follows production's quota, whatever it is.
    test "hold an ephemeral quota to production's quota where they give no ceiling" do
      production = %{
        "requests.cpu" => "8",
        "requests.memory" => "16Gi",
        "limits.memory" => "32Gi",
        "pods" => "40"
      }

      [settings: settings] =
        Ephemeral.from_env!(%{"EHOS_EPHEMERAL" => ~s({"quota": {"pods": "30"}})}, production)

      assert settings.ceiling == production
      assert settings.quota == %{production | "pods" => "30"}

      given = ~s({"ceiling": {"pods": "10"}, "quota": {"pods": "5"}})
      [settings: settings] = Ephemeral.from_env!(%{"EHOS_EPHEMERAL" => given}, production)

      assert settings.ceiling == %{"pods" => "10"}
    end

    # #1266's review: the refusal names where the ceiling came from, which EHOS_EPHEMERAL did not set.
    test "say that a ceiling they leave out is production's quota, when the quota is above it" do
      production = %{
        "requests.cpu" => "2",
        "requests.memory" => "4Gi",
        "limits.memory" => "8Gi",
        "pods" => "1"
      }

      assert Ephemeral.settings("{}", production) ==
               {:error,
                "the ephemeral quota: pods is more than the ceiling's 1; the ceiling, which " <>
                  "EHOS_EPHEMERAL leaves out, is production's quota (EHOS_ENVIRONMENT_QUOTA)"}
    end

    test "refuse what the governance plane must not start on" do
      for {json, said} <- [
            {"[]", "not a JSON object"},
            {~s({"maxHours": 0}), "maxHours must be a whole number from 1"},
            {~s({"maxHours": 2.5}), "maxHours must be a whole number from 1"},
            {~s({"perInstallation": "6"}), "perInstallation must be a whole number from 1"},
            {~s({"maxHours": 10}), "defaultHours must be at most maxHours"},
            {~s({"maxHours": 9000}), "maxHours must be at most 8784"},
            # D-98: the quota held to the ceiling, the limits to the quota, as the chart holds them.
            {~s({"quota": {"pods": "30"}}),
             "the ephemeral quota: pods is more than the ceiling's 20"},
            {~s({"quota": {"requests.storage": "1Gi"}}),
             "the ephemeral quota: requests.storage is not a key the ceiling names"},
            {~s({"ceiling": {"pods": "lots"}}), "the ephemeral ceiling: pods is not a quantity"},
            {~s({"limits": [{"type": "Pod"}]}),
             "the ephemeral limits: holds items of type Container only"},
            {~s({"limits": [{"type": "Container", "defaultRequest": {"cpu": "100m", "memory": "128Mi"}, "default": {"memory": "256Mi"}, "max": {"memory": "3Gi"}}]}),
             "the ephemeral limits: a container's max.memory is more than the quota's limits.memory"}
          ] do
        assert {:error, message} = Ephemeral.settings(json, production_quota())
        assert message =~ said
      end
    end

    @tag evidence: "D-98"
    test "take a quota, limits and a ceiling, each value a string as a quota writes it" do
      json =
        ~s({"ceiling": {"pods": 40, "limits.memory": "8Gi"}, "quota": {"pods": 40}, "limits": [{"type": "Container", "default": {"memory": 1073741824}}]})

      assert {:ok,
              %{
                ceiling: %{"pods" => "40"},
                quota: %{"pods" => "40", "limits.memory" => "8Gi"},
                limits: [%{"default" => %{"memory" => "1073741824"}}]
              }} = Ephemeral.settings(json, production_quota())
    end

    @tag evidence: "D-98"
    test "keep every bound the ceiling sets, a key the quota leaves out at the ceiling's value" do
      json =
        ~s({"ceiling": {"pods": "20", "services.loadbalancers": "0"}, "quota": {"pods": "6"}})

      assert {:ok, %{quota: %{"pods" => "6", "services.loadbalancers" => "0"}}} =
               Ephemeral.settings(json, production_quota())
    end

    @tag evidence: "D-98"
    test "give a template's quota merged over the installation's, held to the ceiling" do
      assert {:ok, quota} = Ephemeral.quota(%{"pods" => 10})

      assert quota == %{
               "requests.cpu" => "500m",
               "requests.memory" => "1Gi",
               "limits.memory" => "2Gi",
               "pods" => "10"
             }

      assert {:ok, %{"pods" => "6"}} = Ephemeral.quota(nil)
      assert Ephemeral.quota(%{"pods" => "21"}) == {:error, "pods is more than the ceiling's 20"}
    end

    # #586: what an environment's spec copies is frozen there, so a key only the ceiling names is
    # left for the operator to fill from the ceiling as it is then; the limits are still held to it.
    test "copy no key only the ceiling names, and hold the limits to it all the same" do
      {:ok, settings} =
        Ephemeral.settings(
          Jason.encode!(%{
            "ceiling" => %{"pods" => "20", "limits.ephemeral-storage" => "20Gi"},
            "quota" => %{"pods" => "6"},
            "limits" => [%{"type" => "Container", "default" => %{"ephemeral-storage" => "1Gi"}}]
          }),
          production_quota()
        )

      mock_ephemeral(settings)

      assert {:ok, quota} = Ephemeral.quota(%{"pods" => "8"})
      assert quota == %{"pods" => "8"}

      assert {:error, "give no default for limits.ephemeral-storage" <> _} =
               Ephemeral.limits(
                 [%{"type" => "Container", "defaultRequest" => %{"ephemeral-storage" => "64Mi"}}],
                 quota
               )

      assert {:ok, _limits} = Ephemeral.limits(nil, quota)
    end

    @tag evidence: "D-98"
    test "give a template's limits, or the installation's, held to the quota" do
      {:ok, quota} = Ephemeral.quota(nil)

      assert {:ok, [%{"type" => "Container", "max" => %{"memory" => "1Gi"}}]} =
               Ephemeral.limits(nil, quota)

      mine = [
        %{
          "type" => "Container",
          "defaultRequest" => %{"cpu" => "200m", "memory" => "128Mi"},
          "default" => %{"memory" => "256Mi"}
        }
      ]

      # #586: a resource the template's limits name nowhere takes the installation's for it.
      assert {:ok,
              [
                %{
                  "defaultRequest" => %{"cpu" => "200m", "ephemeral-storage" => "64Mi"},
                  "default" => %{"memory" => "256Mi", "ephemeral-storage" => "1Gi"},
                  "max" => %{"ephemeral-storage" => "1Gi"}
                }
              ]} = Ephemeral.limits(mine, quota)

      own = [put_in(hd(mine), ["default", "ephemeral-storage"], "512Mi")]
      assert Ephemeral.limits(own, quota) == {:ok, own}

      assert Ephemeral.limits(
               [
                 %{
                   "type" => "Container",
                   "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
                   "default" => %{"memory" => "256Mi"},
                   "max" => %{"memory" => "4Gi"}
                 }
               ],
               quota
             ) ==
               {:error, "a container's max.memory is more than the quota's limits.memory, 2Gi"}
    end

    test "an expiry is the default without one, and refused past the maximum or below a minute" do
      now = ~U[2026-10-13 12:00:00Z]

      assert Ephemeral.expires_at(now) == {:ok, ~U[2026-10-14 12:00:00Z]}
      assert Ephemeral.expires_at(now, 3600) == {:ok, ~U[2026-10-13 13:00:00Z]}
      assert {:ok, _} = Ephemeral.expires_at(now, 168 * 3600)
      assert Ephemeral.expires_at(now, 168 * 3600 + 1) == {:error, :expiry_too_long}
      assert Ephemeral.expires_at(now, 59) == {:error, :invalid_expiry}
      assert Ephemeral.expires_at(now, "3600") == {:error, :invalid_expiry}
    end
  end

  describe "creating an ephemeral environment" do
    test "belongs to its application, takes the template's resources, and expires", c do
      before = DateTime.utc_now(:second)
      environment = ephemeral!(c.deployer, "ledger-pr-1")

      assert %Environment{type: :ephemeral, application_id: application_id} = environment
      assert application_id == c.ledger.id
      assert environment.created_by_id == c.deployer.person.id
      assert environment.template_id == Templates.get_template_by_name("standard").id
      assert DateTime.diff(environment.expires_at, before) in (24 * 3600)..(24 * 3600 + 5)

      assert [%{kind: "postgres", resource_id: resource_id, application_id: nil}] =
               Resources.bindings(environment)

      assert resource_id == c.resource.id

      assert [%Event{outcome: :allowed} = event] = events("environment.create")
      assert event.capability == "ehos.application.deploy"
      assert event.application_id == c.ledger.id
      assert event.details["template"] == "standard"
      assert event.details["bindings"] == [%{"kind" => "postgres", "resource" => "trials"}]
    end

    @tag evidence: "D-161"
    test "takes its template's role entries and people agreement, unless it is made without them",
         c do
      assert ephemeral!(c.deployer, "ledger-pr-1").template_entries

      assert {:ok, %Environment{template_entries: false}} =
               Ehos.EnvironmentLifecycle.create_ephemeral(c.deployer, %{
                 "name" => "ledger-pr-2",
                 "application" => "ledger",
                 "template" => "standard",
                 "template_entries" => false
               })

      assert [_taken, %Event{details: %{"template_entries" => false}}] =
               events("environment.create")

      assert {:error, %Ecto.Changeset{} = changeset} =
               Ehos.EnvironmentLifecycle.create_ephemeral(c.deployer, %{
                 "name" => "ledger-pr-3",
                 "application" => "ledger",
                 "template" => "standard",
                 "template_entries" => "maybe"
               })

      assert errors_on(changeset) == %{template_entries: ["is invalid"]}
    end

    test "a template's later change does not move what an environment was made with", c do
      environment = ephemeral!(c.deployer, "ledger-pr-1")
      template = Templates.get_template_by_name("standard")

      {:ok, _} =
        Resources.bind_template(c.admin, template, resource_fixture(serves: :non_production))

      assert [%{resource_id: resource_id}] = Resources.bindings(environment)
      assert resource_id == c.resource.id
    end

    # D-192: a binding there would hold every upgrade until the environment goes.
    test "does not copy a template's default on a database the chart marks gone", c do
      Repo.update_all(from(r in Ehos.Resources.Resource, where: r.id == ^c.resource.id),
        set: [gone: true]
      )

      environment = ephemeral!(c.deployer, "ledger-pr-2")

      assert Resources.bindings(environment) == []
    end

    test "is refused, and recorded, for an application the person may not deploy", c do
      assert Ehos.EnvironmentLifecycle.create_ephemeral(c.deployer, %{
               "name" => "other-pr-1",
               "application" => "other"
             }) == {:error, :forbidden}

      # Whether a name is an application's is not learnt by asking: the same refusal.
      assert Ehos.EnvironmentLifecycle.create_ephemeral(c.deployer, %{
               "name" => "x-pr-1",
               "application" => "nothing"
             }) == {:error, :forbidden}

      assert Ehos.EnvironmentLifecycle.create_ephemeral(c.admin, %{
               "name" => "x-pr-1",
               "application" => "nothing"
             }) == {:error, :no_application}

      assert Ehos.EnvironmentLifecycle.create_ephemeral(c.deployer, %{"name" => "x-pr-1"}) ==
               {:error, :application_required}

      assert Environments.get_environment_by_name("other-pr-1") == nil

      assert Enum.map(events("environment.create"), & &1.reason) == [
               "forbidden",
               "forbidden",
               "no_application",
               "application_required"
             ]
    end

    test "is refused without a template, and past the longest life", c do
      {:ok, _} = Ehos.Secrets.remove_template(c.admin, Templates.get_template_by_name("standard"))

      assert Ehos.EnvironmentLifecycle.create_ephemeral(c.deployer, %{
               "name" => "ledger-pr-1",
               "application" => "ledger"
             }) == {:error, :no_template}

      {:ok, _} = Templates.create(c.admin, %{"name" => "plain"})

      assert Ehos.EnvironmentLifecycle.create_ephemeral(c.deployer, %{
               "name" => "ledger-pr-1",
               "application" => "ledger",
               "template" => "plain",
               "expires_in" => 8 * 24 * 3600
             }) == {:error, :expiry_too_long}

      assert %Environment{} =
               ephemeral!(c.deployer, "ledger-pr-1", %{
                 "template" => "plain",
                 "expires_in" => 3600
               })
    end

    test "is capped for one application and for the installation", c do
      mock_ephemeral(per_application: 2, per_installation: 3)
      ephemeral!(c.deployer, "ledger-1")
      ephemeral!(c.deployer, "ledger-2")

      assert {:error, {:too_many_for_application, %{cap: 2}}} =
               Ehos.EnvironmentLifecycle.create_ephemeral(c.deployer, %{
                 "name" => "ledger-3",
                 "application" => "ledger"
               })

      ephemeral!(c.admin, "other-1", %{"application" => "other"})

      assert {:error, {:too_many_ephemeral, %{cap: 3}}} =
               Ehos.EnvironmentLifecycle.create_ephemeral(c.admin, %{
                 "name" => "other-2",
                 "application" => "other"
               })

      assert [%{details: %{"cap" => 2}}, %{details: %{"cap" => 3}}] =
               Enum.filter(events("environment.create"), &(&1.outcome == :refused))

      # An ephemeral environment that belongs to no application counts in all as well.
      mock_ephemeral(per_application: 2, per_installation: 4)

      {:ok, _} =
        Ehos.EnvironmentLifecycle.create(Scope.release(), %{name: "older", type: "ephemeral"})

      assert {:error, {:too_many_ephemeral, %{cap: 4}}} =
               Ehos.EnvironmentLifecycle.create_ephemeral(c.admin, %{
                 "name" => "other-2",
                 "application" => "other"
               })

      mock_ephemeral(per_application: 2, per_installation: 5)

      # A removed one no longer counts, and takes its template's default with it.
      ledger_1 = Environments.get_environment_by_name("ledger-1")
      {:ok, _} = Ehos.EnvironmentLifecycle.remove(c.deployer, ledger_1, "ledger-1")
      assert %Environment{} = ephemeral!(c.deployer, "ledger-3")
    end

    test "of no application is refused to a person, and made by the release command" do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      assert Ehos.EnvironmentLifecycle.create(Scope.for_person(operator), %{
               name: "uat",
               type: "ephemeral"
             }) == {:error, :application_required}

      assert {:ok, %Environment{type: :ephemeral, application_id: nil}} =
               Ehos.EnvironmentLifecycle.create(Scope.release(), %{name: "uat", type: "ephemeral"})
    end

    @tag evidence: "D-133"
    test "by the release command, expires within the longest life, and production never does" do
      assert Ehos.EnvironmentLifecycle.create(Scope.release(), %{
               name: "uat",
               type: "ephemeral",
               expires_in: 169 * 3600
             }) == {:error, :expiry_too_long}

      assert Ehos.EnvironmentLifecycle.create(Scope.release(), %{
               name: "eu",
               type: "production",
               expires_in: 3600
             }) == {:error, :not_ephemeral}

      assert {:ok, %Environment{expires_at: nil}} =
               Ehos.EnvironmentLifecycle.create(Scope.release(), %{name: "eu", type: "production"})
    end

    test "the database refuses an owner on a production environment", c do
      assert_raise Ecto.ConstraintError, ~r/production_is_nobodys/, fn ->
        Repo.insert!(%Environment{
          name: "p",
          type: :production,
          expires_at: DateTime.utc_now(:second)
        })
      end

      assert_raise Ecto.ConstraintError, ~r/owned_is_ephemeral_and_expires/, fn ->
        Repo.insert!(%Environment{name: "e", type: :ephemeral, application_id: c.ledger.id})
      end
    end
  end

  describe "an ephemeral environment's quota and limits" do
    test "are its template's over the installation's, copied when it is made, and recorded", c do
      {:ok, large} =
        Templates.create(c.admin, %{
          "name" => "large",
          "quota" => %{"pods" => "10"},
          "limits" => [
            %{
              "type" => "Container",
              "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
              "default" => %{"memory" => "256Mi"},
              "max" => %{"memory" => "512Mi"}
            }
          ]
        })

      {:ok, _} = Resources.bind_template(c.admin, large, c.resource)
      environment = ephemeral!(c.deployer, "ledger-pr-9", %{"template" => "large"})

      assert environment.quota == %{
               "requests.cpu" => "500m",
               "requests.memory" => "1Gi",
               "limits.memory" => "2Gi",
               "pods" => "10"
             }

      # #586: the template names no ephemeral-storage, which takes the installation's.
      assert environment.limits == [
               %{
                 "type" => "Container",
                 "defaultRequest" => %{
                   "cpu" => "100m",
                   "memory" => "128Mi",
                   "ephemeral-storage" => "64Mi"
                 },
                 "default" => %{"memory" => "256Mi", "ephemeral-storage" => "1Gi"},
                 "max" => %{"memory" => "512Mi", "ephemeral-storage" => "1Gi"}
               }
             ]

      # A later change to the template moves no environment made from it.
      {:ok, _} = Templates.update(c.admin, large, %{"quota" => %{"pods" => "12"}})
      assert Repo.reload!(environment).quota["pods"] == "10"

      assert [%{details: %{"quota" => %{"pods" => "10"}}} | _] =
               Enum.reverse(events("environment.create"))

      # One made from a template that names none gets the installation's.
      plain = ephemeral!(c.deployer, "ledger-pr-10")
      assert plain.quota["pods"] == "6"
      assert [%{"type" => "Container"}] = plain.limits
    end

    test "are refused, and recorded, from a template above a ceiling lowered since", c do
      {:ok, large} = Templates.create(c.admin, %{"name" => "large", "quota" => %{"pods" => "10"}})
      {:ok, _} = Resources.bind_template(c.admin, large, c.resource)

      mock_ephemeral(%{
        ceiling: %{
          "pods" => "8",
          "requests.cpu" => "2",
          "requests.memory" => "4Gi",
          "limits.memory" => "8Gi",
          "requests.ephemeral-storage" => "2Gi",
          "limits.ephemeral-storage" => "20Gi"
        }
      })

      assert Ehos.EnvironmentLifecycle.create_ephemeral(c.deployer, %{
               "name" => "ledger-pr-11",
               "application" => "ledger",
               "template" => "large"
             }) == {:error, :template_above_ceiling}

      assert [%{outcome: :refused, reason: "template_above_ceiling", details: details}] =
               events("environment.create")

      assert details["why"] == "pods is more than the ceiling's 8"
      refute Environments.get_environment_by_name("ledger-pr-11")
    end
  end

  describe "extending an ephemeral environment" do
    test "sets its expiry again from now, as often as asked", c do
      environment = ephemeral!(c.deployer, "ledger-pr-1", %{"expires_in" => 3600})

      now = ~U[2026-12-14 12:00:00Z]
      Hammox.stub(Ehos.ClockMock, :utc_now, fn -> now end)

      assert {:ok, extended} = Environments.extend(c.deployer, environment, 72 * 3600)
      # #2369: its life is counted from the extension, which Home reads.
      assert {extended.extended_at, extended.expires_at} == {now, DateTime.add(now, 72, :hour)}
      assert environment.extended_at == nil
      assert {:ok, _again} = Environments.extend(c.deployer, extended, nil)

      assert [%Event{outcome: :allowed} = first, %Event{outcome: :allowed}] =
               events("environment.extend")

      assert first.details["was"] == DateTime.to_iso8601(environment.expires_at)
    end

    test "is refused past the longest life, to another application's deployer, and in production",
         c do
      environment = ephemeral!(c.deployer, "ledger-pr-1")
      stranger = person_fixture()
      bind_role(stranger, "ehos.application_administrator", {:application, c.other.id})

      assert Environments.extend(c.deployer, environment, 169 * 3600) ==
               {:error, :expiry_too_long}

      assert Environments.extend(Scope.for_person(stranger), environment, 3600) ==
               {:error, :forbidden}

      production = environment_fixture(%{type: "production"})
      assert Environments.extend(c.admin, production, 3600) == {:error, :not_ephemeral}
    end

    @tag evidence: "D-133"
    test "of no application, by whoever holds ehos.environment.manage, giving one that had none an expiry",
         c do
      {:ok, uat} =
        Ehos.EnvironmentLifecycle.create(Scope.release(), %{name: "uat", type: "ephemeral"})

      older = Repo.insert!(%Environment{name: "older", type: :ephemeral})
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")
      operator = Scope.for_person(operator)

      refute Environments.extend?(c.deployer, uat)
      assert Environments.extend(c.deployer, uat, 3600) == {:error, :forbidden}

      assert Environments.extend?(operator, uat)
      assert {:ok, extended} = Environments.extend(operator, uat, 72 * 3600)

      assert DateTime.diff(extended.expires_at, DateTime.utc_now()) in (72 * 3600 - 10)..(72 *
                                                                                            3600)

      assert {:ok, %Environment{expires_at: %DateTime{}}} =
               Environments.extend(operator, older, nil)

      assert [
               %Event{outcome: :refused, capability: "ehos.environment.manage"},
               %Event{outcome: :allowed, application_id: nil},
               %Event{outcome: :allowed, details: %{"was" => nil}}
             ] = events("environment.extend")
    end
  end

  describe "removing an environment" do
    @tag evidence: "D-100"
    test "an ephemeral one, by a deployer of its application, once its name is typed", c do
      environment = ephemeral!(c.deployer, "ledger-pr-1")

      assert Ehos.EnvironmentLifecycle.remove(c.deployer, environment, nil) ==
               {:error, :confirmation_required}

      assert Ehos.EnvironmentLifecycle.remove(c.deployer, environment, "ledger-pr-2") ==
               {:error, :confirmation_required}

      assert {:ok, %Environment{removed_at: %DateTime{}}} =
               Ehos.EnvironmentLifecycle.remove(c.deployer, environment, "ledger-pr-1")

      assert [
               %{outcome: :refused, reason: "confirmation_required"},
               %{outcome: :refused, reason: "confirmation_required"},
               %{outcome: :allowed, capability: "ehos.application.deploy"} = allowed
             ] = events("environment.remove")

      # Recorded in its application's scope, as its creation was.
      assert allowed.application_id == c.ledger.id

      # Taken down whole (D-100): the default its template gave it stays until no deployment
      # object names its schema, and the decision names what went.
      assert [_binding] = Resources.bindings(environment)
      assert allowed.details["deleted"] == %{}
      assert allowed.details["withdrawn"] == []

      Ehos.Deployments.settle_teardowns(%{}, DateTime.add(DateTime.utc_now(), 120))
      assert Resources.bindings(environment) == []
    end

    @tag evidence: "D-100"
    test "a production one only by whoever holds ehos.environment.remove_production", c do
      production = environment_fixture(%{type: "production", name: "eu"})
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      assert Ehos.EnvironmentLifecycle.remove(Scope.for_person(operator), production, "eu") ==
               {:error, :forbidden}

      assert Environments.remove?(c.admin, production)
      refute Environments.remove?(Scope.for_person(operator), production)
      assert {:ok, _removed} = Ehos.EnvironmentLifecycle.remove(c.admin, production, "eu")

      assert [
               %{reason: "forbidden", capability: "ehos.environment.remove_production"},
               %{outcome: :allowed}
             ] = events("environment.remove")
    end

    @tag evidence: "D-100"
    test "is refused while a deployment may be in force there", c do
      production = environment_fixture(%{type: "production", name: "eu"})
      version = submit_manifest!(c.admin.person)

      Repo.insert!(%Ehos.Deployments.Deployment{
        application_id: version.application_id,
        manifest_version_id: version.id,
        environment_id: production.id,
        state: :active,
        image: "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64),
        image_digest: "sha256:" <> String.duplicate("a", 64),
        manifest_digest: "sha256:" <> String.duplicate("b", 64),
        authority_digest: "sha256:" <> String.duplicate("c", 64),
        object: "ledger-eu",
        names: [],
        deployed_by_id: c.admin.person.id
      })

      assert Ehos.EnvironmentLifecycle.remove(c.admin, production, "eu") == {:error, :in_use}

      assert [%{details: %{"named_by" => ["deployments"]}}] = events("environment.remove")
    end
  end

  # The installation's ephemeral settings, with `over` in place of what it names.
  defp mock_ephemeral(over),
    do:
      Hammox.stub(SettingsMock, :ephemeral, fn ->
        Map.merge(SettingsImpl.ephemeral(), Map.new(over))
      end)

  # Production's quota where the chart gives none, which an unset ephemeral ceiling is.
  defp production_quota, do: Quotas.from_env!(%{})[:settings].quota

  defp mock_delete_environment_ok,
    do: stub(ClusterMock, :delete_environment, fn _name -> :ok end)
end
