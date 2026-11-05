# Run by test/cluster/tls_test.exs in the governance pod, with `bin/ehos eval`, after a prelude
# that binds `email`, administrator.exs and environment.exs. It opens the repository itself, as
# Ehos.Release does, and starts Ehos.PubSub, which a decision broadcasts its moves on. It invites a
# person at `email` as the administrator, as the console does when it sends no mail, and prints one
# line, `REMEMBER_ME <json>`, with the path of the one-time sign-in link. The link lives 15 minutes
# and is a credential: the test never prints it.

alias Ehos.Accounts.Scope
alias Ehos.Repo

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    admin = Scope.for_person(administrator.())

    case Ehos.Accounts.invite_person(admin, email, & &1) do
      {:ok, _person, {:link, token}} -> Jason.encode!(%{sign_in: "/people/log-in/" <> token})
      {:ok, _person, other} -> raise "the invitation was delivered as #{inspect(other)}"
      {:error, reason} -> raise "the invitation was refused: #{inspect(reason)}"
    end
  end)

IO.puts("REMEMBER_ME " <> printed)
