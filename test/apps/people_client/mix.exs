defmodule PeopleClient.MixProject do
  # The released client of the people directory (D-259), which test/cluster/people_client_test.exs
  # runs on this machine as an application's workload would: ask.exs, nothing else. A project of its
  # own, so that EHOS never depends on the client of its own API.
  use Mix.Project

  # The commit tagged `v0.25.0` of ehos_contract, which releases `ehos_contract_auth` 0.25.0, the
  # first that lists an application's own people and checks what they may do.
  @ehos_contract "4a55b62ef07ee533d01cfda0272392b1e0b48145"

  def project do
    [app: :people_client, version: "0.1.0", elixir: "~> 1.18", deps: deps()]
  end

  def application, do: [extra_applications: [:logger]]

  defp deps do
    [
      {
        :ehos_contract,
        # The auth package names the engine without a ref; this pins it to the same commit.
        git: "https://github.com/EmpoweredHouse/ehos_contract.git",
        ref: @ehos_contract,
        sparse: "packages/ehos_contract",
        override: true
      },
      {:ehos_contract_auth,
       git: "https://github.com/EmpoweredHouse/ehos_contract.git",
       ref: @ehos_contract,
       sparse: "packages/ehos_contract_auth"},
      {:jason, "~> 1.4"}
    ]
  end
end
