import Config

# Everything the application is told about EHOS: its issuer, its audience, and the CA its address
# is certified by (eh_os_contract_auth's README, "What the application configures"). The key set
# is fetched from the issuer's well-known path, so no `jwks_url` is given.
config :eh_os_contract_auth,
  issuer: System.fetch_env!("EHOS_ISSUER"),
  audience: System.fetch_env!("EHOS_AUDIENCE")

config :ledger, :ehos_ca_file, System.fetch_env!("EHOS_CA_FILE")

# The database is CloudNativePG's, reached over TLS verified against its own CA.
config :ledger, Ledger.Repo,
  url: System.fetch_env!("DATABASE_URL"),
  ssl: [cacertfile: System.fetch_env!("DATABASE_CA_CERT_FILE")],
  pool_size: 5

config :ledger, :port, String.to_integer(System.get_env("PORT", "4000"))
