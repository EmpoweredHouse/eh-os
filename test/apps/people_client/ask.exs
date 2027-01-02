# Run by test/cluster/people_client_test.exs with `mix run --no-start ask.exs`, as ledger's workload:
# the configuration an application gives the client, then each question once, through its public
# functions. The questions come in the environment and the answers go out as one line,
# `PEOPLE_CLIENT <json>`: ids, booleans and the reasons of errors, never a name, an email or a
# credential.
#
# - EHOS_ISSUER, EHOS_CLIENT_ID, EHOS_CLIENT_KEY_FILE: what EHOS gives a workload that asks.
# - EHOS_CA_FILE: the authority of the cluster's certificates.
# - PEOPLE_QUERY, PEOPLE_IDS, PEOPLE_CAPABILITY: the start of an email, the ids to check, separated
#   by commas, and the capability to check.

alias EhosContract.Auth.{People, Workload}

# The package's own application holds the pools its requests go through.
{:ok, _started} = Application.ensure_all_started([:ehos_contract_auth, :logger])

Application.put_env(:ehos_contract_auth, :issuer, System.fetch_env!("EHOS_ISSUER"))

Application.put_env(:ehos_contract_auth, :workload,
  client_id: System.fetch_env!("EHOS_CLIENT_ID"),
  client_key_file: System.fetch_env!("EHOS_CLIENT_KEY_FILE")
)

{:ok, _supervisor} =
  Supervisor.start_link([{Workload, cacertfile: System.fetch_env!("EHOS_CA_FILE")}],
    strategy: :one_for_one
  )

query = System.fetch_env!("PEOPLE_QUERY")
ids = "PEOPLE_IDS" |> System.fetch_env!() |> String.split(",")
capability = System.fetch_env!("PEOPLE_CAPABILITY")

# As an application asks: the directory that the configuration chose, which is EHOS's.
directory = People.directory()

listed = fn
  {:ok, people} -> %{ids: people |> Enum.map(& &1.id) |> Enum.sort()}
  {:error, reason} -> %{error: reason}
end

page = fn opts ->
  with {:ok, %{people: people}} <- directory.list(opts), do: {:ok, people}
end

# One person on a page, each page asked for with the `next` of the page before.
paged =
  Stream.unfold([in: :application, q: query, limit: 1], fn
    nil ->
      nil

    opts ->
      case directory.list(opts) do
        {:ok, %{people: people, next: next}} ->
          {%{ids: Enum.map(people, & &1.id)}, next && [in: :application, after: next]}

        {:error, reason} ->
          {%{error: reason}, nil}
      end
  end)
  |> Enum.take(10)

answers = %{
  directory: inspect(directory),
  application: listed.(People.all(in: :application, q: query)),
  pages: paged,
  company: listed.(page.(in: :company, q: query)),
  holders: listed.(page.(in: :application, q: query, capabilities: [capability])),
  check:
    case directory.check(people: ids, capabilities: [capability]) do
      {:ok, holds} -> %{holds: holds}
      {:error, reason} -> %{error: reason}
    end,
  person:
    case directory.get(hd(ids)) do
      {:ok, person} -> %{id: person.id, named: is_binary(person.name)}
      {:error, reason} -> %{error: reason}
    end
}

IO.puts("PEOPLE_CLIENT " <> Jason.encode!(answers))
