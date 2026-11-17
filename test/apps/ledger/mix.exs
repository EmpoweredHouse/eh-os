defmodule Ledger.MixProject do
  # The application `mix ehos.cluster ledger` runs beside EHOS on the local cluster, which Stage 4's
  # closing test ran until D-183: one v2 contract on `ehos-contract`, and `eh_os_contract_auth`
  # verifying the credentials EHOS issues. It is built into its own image and never into EHOS.
  use Mix.Project

  # ehos-contract's `main` when the closing test was written. Both packages come from one commit.
  @ehos_contract "bce10fa88a01c1e77274a3f485667aedf36bbf25"

  def project do
    [
      app: :ledger,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      releases: [ledger: [include_executables_for: [:unix]]]
    ]
  end

  def application do
    [mod: {Ledger.Application, []}, extra_applications: [:logger]]
  end

  defp deps do
    [
      {
        :eh_os_contract,
        # The auth package names the engine without a ref; this pins it to the same commit.
        git: "https://github.com/EmpoweredHouse/eh-os-contract.git",
        ref: @ehos_contract,
        sparse: "packages/eh_os_contract",
        override: true
      },
      {:eh_os_contract_auth,
       git: "https://github.com/EmpoweredHouse/eh-os-contract.git",
       ref: @ehos_contract,
       sparse: "packages/eh_os_contract_auth"},
      {:bandit, "~> 1.14"},
      {:plug, "~> 1.16"},
      {:jason, "~> 1.4"}
    ]
  end
end
