defmodule Ehos.Environments.QuotasTest do
  # D-143: the quota and limits the governance plane counts a deployment against: production's from
  # EHOS_ENVIRONMENT_QUOTA, as the operator holds them, and an ephemeral environment's own, filled
  # with the chart's ephemeral ceiling and limits.
  use Ehos.DataCase, async: true

  alias Ehos.Cluster.Quota
  alias Ehos.Environments.{Environment, Ephemeral, Quotas, SettingsImpl, SettingsMock, Template}

  @moduletag evidence: "D-143"

  @limits [
    %{
      "type" => "Container",
      "defaultRequest" => %{"cpu" => "100m", "memory" => "256Mi"},
      "default" => %{"memory" => "512Mi"}
    }
  ]

  test "EHOS_ENVIRONMENT_QUOTA is read as the operator holds a quota and its limits" do
    json =
      Jason.encode!(%{
        "quota" => %{"requests.memory" => "8Gi", "pods" => 30},
        "limits" => @limits
      })

    assert {:ok, %{quota: %{"requests.memory" => "8Gi", "pods" => "30"}, limits: @limits}} =
             Quotas.settings(json)

    assert Quotas.from_env!(%{"EHOS_ENVIRONMENT_QUOTA" => json})[:settings].quota["pods"] == "30"

    for {json, why} <- [
          {"[]", "not a JSON object of quota and limits"},
          {~s({"quota": {"requests.memory": "lots"}, "limits": []}),
           "quota: requests.memory is not a quantity"},
          {Jason.encode!(%{"quota" => %{"limits.memory" => "1Gi"}, "limits" => []}),
           "limits: give no default for limits.memory"}
        ] do
      assert {:error, message} = Quotas.settings(json)
      assert message =~ why, json
    end

    assert_raise ArgumentError, ~r/EHOS_ENVIRONMENT_QUOTA/, fn ->
      Quotas.from_env!(%{"EHOS_ENVIRONMENT_QUOTA" => "[]"})
    end
  end

  test "an environment that is not ephemeral holds production's quota and limits" do
    production = %Environment{type: :production, name: "production"}

    assert %{quota: %{"requests.memory" => "4Gi"}, limits: [_item], whose: whose} =
             Quotas.of(production)

    assert whose ==
             "the quota of production, the installation's for every environment that is not ephemeral"
  end

  test "an ephemeral environment's own quota is filled with the ceiling's keys, as the operator fills it" do
    environment = %Environment{
      type: :ephemeral,
      name: "try",
      quota: %{"requests.memory" => "3Gi", "pods" => "6"},
      limits: []
    }

    assert %{quota: quota, limits: [_item]} = Quotas.of(environment)
    assert quota["requests.memory"] == "3Gi"
    assert quota["limits.memory"] == "8Gi"
  end

  test "an ephemeral environment of no quota of its own holds the chart's ephemeral one" do
    assert %{quota: %{"requests.memory" => "1Gi"}, whose: whose} =
             Quotas.of(%Environment{type: :ephemeral, name: "try"})

    assert whose == "the quota of try, the installation's for ephemeral environments"
  end

  # #1524: where a quota comes from says who can change it, and the ceiling how far.
  test "each environment's quota names where it comes from and the ceiling it is held to" do
    template = Repo.insert!(%Template{name: "sandbox"})
    production = Quotas.settings()
    ephemeral = Ephemeral.settings()

    for {environment, source, ceiling} <- [
          {%Environment{type: :production, name: "p"}, :installation, production.ceiling},
          {%Environment{type: :production, name: "p", quota: %{"pods" => "8"}}, :own,
           production.ceiling},
          {%Environment{
             type: :ephemeral,
             name: "e",
             template_id: template.id,
             quota: %{"pods" => "6"}
           }, {:template, "sandbox"}, ephemeral.ceiling},
          {%Environment{type: :ephemeral, name: "e", template_id: template.id, quota: %{}},
           {:template, "sandbox"}, ephemeral.ceiling},
          {%Environment{type: :ephemeral, name: "e"}, :ephemeral_installation, ephemeral.ceiling},
          {%Environment{type: :ephemeral, name: "e", template_id: template.id},
           :ephemeral_installation, ephemeral.ceiling}
        ] do
      assert %{source: ^source, ceiling: ^ceiling} = Quotas.of(environment)
    end

    # The quota as its source sets it: an own quota over the chart's, before the ceiling holds it.
    own = %Environment{type: :production, name: "p", quota: %{"requests.memory" => "16Gi"}}
    assert Quotas.of(own).set == Map.put(production.quota, "requests.memory", "16Gi")
  end

  # #1006's review: the defaults, which hold before a chart gives EHOS_ENVIRONMENT_QUOTA, are the
  # chart's own.
  test "the defaults are the chart's environments.quota and environments.limits" do
    %{"environments" => environments} =
      YamlElixir.read_from_file!("deploy/charts/ehos/values.yaml")

    assert [settings: defaults] = Quotas.from_env!(%{})
    assert defaults.quota == Quota.normalized(environments["quota"])
    assert defaults.ceiling == defaults.quota
    assert defaults.limits == Quota.normalized_limits(environments["limits"])
  end

  # #1006's review: the operator clamps a quota above a lowered ceiling (#1013), and the governance
  # plane counts what the namespace then holds.
  test "a quota above a lowered ceiling is counted at the ceiling's, as the operator clamps it" do
    mock_ephemeral(ceiling: %{"requests.memory" => "2Gi", "pods" => "20"})

    environment = %Environment{
      type: :ephemeral,
      name: "try",
      quota: %{"requests.memory" => "3Gi"}
    }

    assert %{quota: quota, whose: whose} = Quotas.of(environment)
    assert quota == %{"requests.memory" => "2Gi", "pods" => "20"}
    assert whose =~ "held to the installation's ceiling"
  end

  describe "an environment's own quota (#1013)" do
    test "is merged over the chart's, its limits over the chart's for what they name" do
      production = %Environment{
        type: :production,
        name: "production",
        quota: %{"pods" => "8"},
        limits: [%{"type" => "Container", "default" => %{"memory" => "1Gi"}}]
      }

      assert %{quota: quota, limits: [item], whose: "the quota of production, its own"} =
               Quotas.of(production)

      assert quota["pods"] == "8"
      assert quota["requests.memory"] == "4Gi"
      assert item["default"]["memory"] == "1Gi"
      assert item["defaultRequest"]["cpu"] == "100m"
    end

    test "above the ceiling is counted at the ceiling's" do
      mock_quotas(ceiling: Map.put(Quotas.settings().quota, "requests.memory", "6Gi"))

      production = %Environment{
        type: :production,
        name: "production",
        quota: %{"requests.memory" => "16Gi"}
      }

      assert %{quota: %{"requests.memory" => "6Gi"}, whose: whose} = Quotas.of(production)
      assert whose == "the quota of production, its own, held to the installation's ceiling"
    end
  end

  test "EHOS_ENVIRONMENT_QUOTA's ceiling is the quota's where it says nothing, and holds the quota" do
    json = fn ceiling ->
      Jason.encode!(%{
        "quota" => %{"requests.memory" => "4Gi", "pods" => "20"},
        "limits" => @limits,
        "ceiling" => ceiling
      })
    end

    assert {:ok, %{ceiling: %{"requests.memory" => "16Gi", "pods" => "20"}}} =
             Quotas.settings(json.(%{"requests.memory" => "16Gi"}))

    assert {:ok, %{ceiling: %{"requests.memory" => "4Gi"}}} =
             Quotas.settings(
               Jason.encode!(%{"quota" => %{"requests.memory" => "4Gi"}, "limits" => @limits})
             )

    assert Quotas.settings(json.(%{"requests.memory" => "2Gi"})) ==
             {:error, "the environments' quota: requests.memory is more than the ceiling's 2Gi"}

    assert Quotas.settings(json.([])) == {:error, "the environments' ceiling: is not an object"}

    # #1013's second review: the limits give a default for each key only the ceiling names.
    assert {:error,
            "the environments' limits: give no default for requests.ephemeral-storage" <> _} =
             Quotas.settings(json.(%{"requests.ephemeral-storage" => "2Gi"}))
  end

  # The installation's ephemeral settings, with `over` in place of what it names.
  defp mock_ephemeral(over),
    do:
      Hammox.stub(SettingsMock, :ephemeral, fn ->
        Map.merge(SettingsImpl.ephemeral(), Map.new(over))
      end)

  # Production's quota settings, with `over` in place of what it names.
  defp mock_quotas(over),
    do:
      Hammox.stub(SettingsMock, :quotas, fn ->
        Map.merge(SettingsImpl.quotas(), Map.new(over))
      end)
end
