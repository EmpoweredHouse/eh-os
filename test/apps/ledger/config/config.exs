import Config

config :ledger, ecto_repos: [Ledger.Repo]

# The engine finds the contract and its decider in this application, writes through its repo, and
# asks EHOS's verifier about every call that arrives with a credential (D-43).
config :eh_os_contract,
  applications: [:ledger],
  repo: Ledger.Repo,
  authorizer: EhOsContract.Auth

config :ledger, Oban, repo: Ledger.Repo, queues: []

config :logger, level: :info
config :logger, :default_formatter, format: "$time [$level] $message\n"
