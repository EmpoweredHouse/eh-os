defmodule Ehos.OperatorSettings do
  @moduledoc """
  What the operator makes for every environment in tests: the chart's defaults, as the chart hands
  them to the operator's pod (`EHOS_ENVIRONMENT_SETTINGS`), read from
  `deploy/charts/ehos/values.yaml` once and kept. `Ehos.SettingsStubs.real/0` stubs
  `Ehos.Operator.SettingsMock` with them.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  alias Ehos.Operator.Environment

  @doc "The chart's settings for environments, as the operator reads them."
  @spec environment() :: Ehos.Operator.Environment.t()
  def environment do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        settings = read()
        :persistent_term.put(__MODULE__, settings)
        settings

      settings ->
        settings
    end
  end

  defp read do
    environments =
      "deploy/charts/ehos/values.yaml"
      |> YamlElixir.read_from_file!()
      |> Map.fetch!("environments")

    ephemeral = environments["ephemeral"]

    {:ok, settings} =
      environments
      |> Map.take([
        "quota",
        "limits",
        "ingressController",
        "dns",
        "databaseRoles",
        "ingress",
        "tmpSizeLimit"
      ])
      # What the chart derives from governance.host, governance.url and environments.caCertificate,
      # and the ephemeral settings, whose empty ceiling is production's quota (D-98).
      |> Map.merge(%{
        "domain" => "ehos.localhost",
        "issuer" => "https://ehos.localhost",
        "ehosCa" => true,
        # D-155 (#1250): one domain of the company's own, under which a test maps an entry.
        "domains" => %{"allowed" => ["client.example"]},
        # D-113: the chart's defaults, D-66's limits.
        "signIn" => %{"absolute" => 43_200, "idle" => 3_600},
        # D-143 (#1039): the chart's classes, templates/priority-classes.yaml.
        "priorityClasses" => %{"production" => "ehos-production", "ephemeral" => "ehos-ephemeral"},
        # D-143: each key the ceiling leaves out at the quota's value, as the chart renders it.
        "ceiling" => Map.merge(environments["quota"], environments["ceiling"] || %{}),
        "ephemeral" => %{
          "quota" => ephemeral["quota"],
          "limits" => ephemeral["limits"],
          "ceiling" =>
            if(ephemeral["ceiling"] == %{}, do: environments["quota"], else: ephemeral["ceiling"])
        }
      })
      |> Jason.encode!()
      |> Environment.settings(
        {"ehos-system", "ehos-operator"},
        "ehos-operator-namespace",
        "ghcr.io/empoweredhouse/ehos@sha256:" <> String.duplicate("e", 64)
      )

    settings
  end
end
