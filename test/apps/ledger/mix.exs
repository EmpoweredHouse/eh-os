defmodule Ledger.MixProject do
  # The application `mix ehos.cluster ledger` runs beside EHOS on the local cluster, which Stage 4's
  # closing test ran until D-183: one contract on `ehos_contract`, and `ehos_contract_auth`
  # verifying the credentials EHOS issues. It is built into its own image and never into EHOS.
  use Mix.Project

  # The commit tagged `v0.16.0` of ehos_contract, which releases `ehos_contract` 0.16.0 and
  # `ehos_contract_auth` 0.17.0 (#1853). Both packages come from one commit.
  @ehos_contract "9ed76758c3b67105a3068062fba678e0ff09c34f"

  def project do
    [
      app: :ledger,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      compilers: Mix.compilers() ++ [:ehos_contract],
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
      {:bandit, "~> 1.14"},
      {:plug, "~> 1.16"},
      {:jason, "~> 1.4"}
    ]
  end
end
