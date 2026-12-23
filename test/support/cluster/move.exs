# Run by test/cluster/move_test.exs in the governance pod, with `bin/ehos eval`, after a prelude
# that binds administrator.exs and environment.exs. It invites `moved@move.test`, unless an earlier
# run did, since EHOS never deletes a person and a developer's cluster would collect one a run
# (#1311); gives them a new password as the settings page sets it, and issues them a
# credential for EHOS's API as the terminal's sign-in does (D-89): EHOS names its issuer, the
# console's address, in it. Prints one line, `MOVE <json>`, with the person's address, password and
# credential, which the test never prints.

alias Ehos.Accounts
alias Ehos.Accounts.Scope
alias Ehos.Credentials
alias Ehos.Credentials.Keys
alias Ehos.Repo

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, keys} = Keys.load(System.fetch_env!("SIGNING_KEYS_DIR"))
:ok = Keys.put(keys)
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    database_awaited.()
    # The administrator first: in a new cluster, the first person invited becomes it.
    _administrator = administrator.()
    email = "moved@move.test"
    person = Accounts.get_person_by_email(email) || invite.(email)
    # Well past the 12 characters a password needs, and nothing a form encoding mangles.
    password = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

    case Accounts.update_person_password(Scope.for_person(person), %{
           "password" => password,
           "password_confirmation" => password
         }) do
      {:ok, _changed} -> :ok
      {:error, _refused} -> raise "the password was not set"
    end

    issued =
      case Credentials.issue(Scope.for_person(person), :ehos) do
        {:ok, issued} -> issued
        {:error, reason} -> raise "the credential was refused: #{inspect(reason)}"
      end

    %{email: person.email, password: password, credential: issued.token}
  end)

IO.puts("MOVE " <> Jason.encode!(printed))
