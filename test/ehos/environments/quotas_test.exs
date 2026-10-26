defmodule Ehos.Environments.QuotasTest do
  # D-143: the quota and limits the governance plane counts a deployment against: production's from
  # EHOS_ENVIRONMENT_QUOTA, as the operator holds them, and an ephemeral environment's own, filled
  # with the chart's ephemeral ceiling and limits.
  use Ehos.DataCase, async: true

  alias Ehos.Environments.{Environment, Quotas}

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
    assert Quotas.from_env!(%{}) == []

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

  # #1006's review: the defaults, which hold before a chart gives EHOS_ENVIRONMENT_QUOTA, are the
  # chart's own.
  test "the defaults are the chart's environments.quota and environments.limits" do
    %{"environments" => environments} =
      YamlElixir.read_from_file!("deploy/charts/ehos/values.yaml")

    assert Quotas.settings().quota == Ehos.Cluster.Quota.normalized(environments["quota"])

    assert Quotas.settings().limits ==
             Ehos.Cluster.Quota.normalized_limits(environments["limits"])
  end
end
