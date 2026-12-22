# A script test/cluster/recipient_reads_test.exs runs in the governance pod with `bin/ehos eval`
# (Ehos.ClusterCase.governance_eval!/3): it manages a recipient of the role `ei` as the platform's
# administrator, as `POST /api/v1/ei-recipients` and its `DELETE`s do. Its bindings:
#
# - `action: "add"` and `name`: adds a recipient and prints its key file, `ehos.ei_key/v1`. The key
#   file holds the private key: the test keeps it in memory and prints no part of it;
# - `action: "remove_key"`, `id` and `kid`: removes that key and prints `{"removed": true}`;
# - `action: "remove"` and `id`: removes the recipient and prints `{"removed": true}`.

alias Ehos.Accounts.Scope
alias Ehos.EiRecipients
alias Ehos.EiRecipients.KeyFile
alias Ehos.Repo

given = Map.new(binding())

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    admin = Scope.for_person(administrator.())

    case given.action do
      "add" ->
        {:ok, file} = EiRecipients.add(admin, %{"name" => given.name})
        Jason.encode!(KeyFile.document(file))

      "remove_key" ->
        {:ok, _reading} = EiRecipients.remove_key(admin, given.id, given.kid)
        Jason.encode!(%{removed: true})

      "remove" ->
        {:ok, _reading} = EiRecipients.remove(admin, given.id)
        Jason.encode!(%{removed: true})
    end
  end)

IO.puts("EI_RECIPIENTS " <> printed)
