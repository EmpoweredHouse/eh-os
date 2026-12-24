# Run by test/cluster/data_sessions_closing_test.exs, Stage 14's closing test (#1668), in the
# governance pod, with `bin/ehos eval`, after a prelude that binds `action` and what it needs,
# administrator.exs and environment.exs. What the prelude binds is read from `binding()`, since
# this file is compiled whole and each action binds only its own. The release is not started
# there: it reads the signing keys the server reads, starts Ehos.PubSub, which a binding and a
# session's end broadcast on, and opens the repository itself, as Ehos.Release does. It prints one
# line, `DATA_SESSIONS_CLOSING <json>`.
#
# Everything but `"shorten"` goes through the functions the console calls, so each is decided and
# recorded as it is there:
#
# - `"people"`, with `run` (a number unique to the test run) and `people`, a map of a name to the
#   role it is bound on ledger, `"ehos.data_reader"`, `"ehos.data_writer"` or `nil` for none, and
#   `elsewhere`, the names bound `ehos.data_reader` on ledger in the environment `data-closing`
#   rather than in `production`: each invited, with a password they set themselves, as the
#   settings page sets it, since only a password signs a terminal in (D-89), and bound by the
#   administrator as the console binds. Prints each one's id, address and password: the password
#   is a credential, and the test never prints it.
# - `"end"`, with `session_id`: that session ended by the administrator, who manages role
#   bindings everywhere, through `Ehos.DataAccess.end_session/2`, the function the console's
#   **End data session** calls. Prints the session's state and why it ended.
# - `"shorten"`, with `person_id` and `seconds`: the end of that person's role binding of
#   `ehos.data_reader` in production moved to `seconds` from now (D-203, #1930). The shortest end a
#   person can give is an hour (`invalid_duration`), so the end is moved in the database, as the
#   unit tests of a shortened role binding move it, with no lock and no record. Prints the new end
#   and the role binding's reason.
# - `"records"`, with `person_ids`: every `data.session.open`, `data.session.end` and
#   `role_binding.expire` whose actor or subject is one of them, oldest first, and every data
#   session of theirs as the governance plane keeps it, every column. The test looks for passwords
#   in both.

alias Ehos.Accounts
alias Ehos.Accounts.Scope
alias Ehos.Applications
alias Ehos.Audit.Event
alias Ehos.Authority.RoleBinding
alias Ehos.Credentials.Keys
alias Ehos.DataAccess
alias Ehos.DataAccess.Session
alias Ehos.Environments
alias Ehos.Repo
alias Ehos.RoleBindings

import Ecto.Query

given = Map.new(binding())

{:ok, _started} = Application.ensure_all_started(:ssl)
:ok = Application.ensure_loaded(:ehos)
{:ok, keys} = Keys.load(System.fetch_env!("SIGNING_KEYS_DIR"))
:ok = Keys.put(keys)
{:ok, _started} = Application.ensure_all_started(:phoenix_pubsub)

{:ok, _pubsub} =
  Supervisor.start_link([{Phoenix.PubSub, name: Ehos.PubSub}], strategy: :one_for_one)

# A row as JSON takes it: its fields, without Ecto's own and its associations.
row = fn struct ->
  struct
  |> Map.from_struct()
  |> Map.drop([:__meta__])
  |> Map.reject(fn {_field, value} -> match?(%Ecto.Association.NotLoaded{}, value) end)
end

password_set = fn person, password, name ->
  case Accounts.update_person_password(Scope.for_person(person), %{
         "password" => password,
         "password_confirmation" => password
       }) do
    {:ok, _changed} -> :ok
    {:error, _refused} -> raise "#{name}'s password was not set"
  end
end

# A person bound nothing keeps what an invitation binds. D-203: a data role in a production
# environment is given the installation's default end and a reason.
bound = fn
  _admin, _person, nil, _where, _environment ->
    :ok

  admin, person, role, where, environment ->
    terms =
      if RoleBindings.expiring?(role, environment),
        do: %{reason: "The cluster test of closing data sessions"},
        else: %{}

    case RoleBindings.bind(admin, person.id, role, where, terms) do
      {:ok, _binding} -> :ok
      {:error, reason} -> raise "#{role} was not bound: #{inspect(reason)}"
    end
end

ended = fn admin, session_id ->
  case DataAccess.end_session(admin, session_id) do
    {:ok, session} -> %{state: "ended", end_reason: session.end_reason}
    {:error, reason} -> %{refused: inspect(reason)}
  end
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Repo, fn _repo ->
    database_awaited.()
    admin = Scope.for_person(administrator.())

    result =
      case given.action do
        "people" ->
          ledger = Applications.get_application_by_name("ledger") || raise "there is no ledger"

          production =
            Environments.get_environment_by_name("production") ||
              raise "there is no production"

          other = served_by_shared.(admin, "data-closing")

          people =
            for {name, role} <- given.people, into: %{} do
              person = invite.("data-closing-#{name}-#{given.run}@ledger.test")
              # Well past the 12 characters a password needs, and nothing a form encoding mangles.
              password = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

              :ok = password_set.(person, password, name)
              environment = if name in given.elsewhere, do: other, else: production

              :ok =
                bound.(
                  admin,
                  person,
                  role,
                  {:application, ledger.id, environment.id},
                  environment
                )

              {name, %{id: person.id, email: person.email, password: password}}
            end

          %{people: people}

        "end" ->
          ended.(admin, given.session_id)

        "shorten" ->
          production =
            Environments.get_environment_by_name("production") ||
              raise "there is no production"

          ends = DateTime.add(DateTime.utc_now(:second), given.seconds, :second)

          {1, [binding]} =
            Repo.update_all(
              from(b in RoleBinding,
                where:
                  b.principal_id == ^given.person_id and b.role == "ehos.data_reader" and
                    b.environment_id == ^production.id,
                select: b
              ),
              set: [expires_at: ends]
            )

          %{expires_at: binding.expires_at, reason: binding.reason}

        "records" ->
          ids = given.person_ids

          events =
            Repo.all(
              from e in Event,
                where:
                  e.action in [
                    "data.session.open",
                    "data.session.end",
                    "role_binding.expire"
                  ] and
                    (e.actor_id in ^ids or e.subject_id in ^ids),
                order_by: [asc: e.occurred_at]
            )

          sessions =
            Repo.all(from s in Session, where: s.person_id in ^ids, order_by: s.opened_at)

          %{events: Enum.map(events, row), sessions: Enum.map(sessions, row)}
      end

    Jason.encode!(result)
  end)

IO.puts("DATA_SESSIONS_CLOSING " <> printed)
