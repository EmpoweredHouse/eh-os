# A script test/cluster/recipient_reads_test.exs runs in the governance pod with `bin/ehos eval`
# (Ehos.ClusterCase.governance_eval!/3): it manages a recipient of the role `ei`. It removes one as
# the platform's administrator, as EHOS's API does. It adds one by writing its rows itself:
# `Ehos.EiRecipients.add/2` asks for an Enterprise license (D-260), the image trusts only the
# release's keys, so a test cannot sign one, and no licensing node runs under `bin/ehos eval`. No
# function of EHOS adds a recipient without the license. No decision explains this addition, so the
# database reports it as a right changed outside EHOS (D-266). Its bindings:
#
# - `action: "add"` and `name`: adds a recipient with a key of 365 days and prints its key file,
#   `ehos.ei_key/v1`. The key file holds the private key: the test keeps it in memory and prints no
#   part of it;
# - `action: "remove_key"`, `id` and `kid`: removes that key and prints `{"removed": true}`;
# - `action: "remove"` and `id`: removes the recipient and prints `{"removed": true}`.

alias Ehos.Accounts.Scope
alias Ehos.Authority.Principal
alias Ehos.EiRecipients
alias Ehos.EiRecipients.{Key, KeyFile, Recipient, Settings}
alias Ehos.Repo

given = Map.new(binding())

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    admin = Scope.for_person(administrator.())

    case given.action do
      "add" ->
        jwk = JOSE.JWK.generate_key({:okp, :Ed25519})
        kid = JOSE.JWK.thumbprint(jwk)
        {_modules, public} = JOSE.JWK.to_public_map(jwk)
        {_modules, private} = JOSE.JWK.to_map(jwk)
        not_after = DateTime.utc_now() |> DateTime.add(365, :day) |> DateTime.truncate(:second)

        {:ok, recipient} =
          Repo.transact(fn ->
            principal = Repo.insert!(%Principal{kind: :recipient})

            recipient =
              Repo.insert!(%Recipient{
                id: principal.id,
                name: given.name,
                created_by_id: admin.person.id
              })

            Repo.insert!(%Key{
              kid: kid,
              recipient_id: recipient.id,
              public_jwk: Map.put(public, "kid", kid),
              not_after: not_after,
              added_by_id: admin.person.id
            })

            {:ok, recipient}
          end)

        Jason.encode!(
          KeyFile.document(%KeyFile{
            recipient_id: recipient.id,
            recipient_name: recipient.name,
            token_endpoint: Ehos.Console.url() <> "/oauth/token",
            role_address: Settings.current().address(),
            not_after: not_after,
            private_jwk: Map.put(private, "kid", kid)
          })
        )

      "remove_key" ->
        {:ok, _reading} = EiRecipients.remove_key(admin, given.id, given.kid)
        Jason.encode!(%{removed: true})

      "remove" ->
        {:ok, _reading} = EiRecipients.remove(admin, given.id)
        Jason.encode!(%{removed: true})
    end
  end)

IO.puts("EI_RECIPIENTS " <> printed)
