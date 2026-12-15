# Run once by `mix ehos.reference_usage` with `bin/ehos eval`, in a new installation, before any
# sample is taken (Ehos.Dev.ReferenceUsage.Scenario). It makes the people the scenario acts as,
# which only a release command can do in a new installation: the first person, as
# `Ehos.Release.invite` makes them, and each other one, every invitation recorded, each with a
# password they could have set on their settings page, since only a password signs a terminal in
# (D-89). Everything after it goes through EHOS's API and pages, as these people.
#
# - `operator`, the platform's administrator, also bound `ehos.platform_operator` and
#   `ehos.application_administrator` at the whole platform, who deploys, promotes and approves;
# - `console-1` and `console-2`, who read the console beside them, bound the same roles, the
#   first person's `ehos.administrator` included, so each page the scenario opens is one they may
#   open.
#
# It prints one line, `REFERENCE_USAGE <json>`, with each person's address and password: the
# measurement reads it and never prints it. The one-time links the invitations make are not printed.

alias Ehos.Accounts
alias Ehos.Accounts.Scope
alias Ehos.RoleBindings

# `run`, a number unique to the measurement, is bound by a line put before this file.

invite = fn email ->
  {:ok, discarded} = StringIO.open("")
  leader = Process.group_leader()
  Process.group_leader(self(), discarded)

  try do
    :ok = Ehos.Release.print_invitation(email)
  after
    Process.group_leader(self(), leader)
    StringIO.close(discarded)
  end

  Accounts.get_person_by_email(email)
end

with_password = fn person ->
  password = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  case Accounts.update_person_password(Scope.for_person(person), %{
         "password" => password,
         "password_confirmation" => password
       }) do
    {:ok, _changed} -> %{email: person.email, password: password}
    {:error, _refused} -> raise "the password of #{person.email} was not set"
  end
end

{:ok, printed, _apps} =
  Ecto.Migrator.with_repo(Ehos.Repo, fn _repo ->
    # The first person invited into a new installation becomes its administrator (D-37).
    operator = invite.("operator-#{run}@reference.test")
    admin = Scope.for_person(operator)

    console = for n <- 1..2, do: invite.("console-#{n}-#{run}@reference.test")

    roles = ["ehos.platform_operator", "ehos.application_administrator"]

    for {person, role} <-
          Enum.map(console, &{&1, "ehos.administrator"}) ++
            for(person <- [operator | console], role <- roles, do: {person, role}) do
      case RoleBindings.bind(admin, person.id, role, :platform) do
        {:ok, _binding} -> :ok
        {:error, reason} -> raise "#{role} was not bound: #{inspect(reason)}"
      end
    end

    Jason.encode!(%{
      operator: with_password.(operator),
      console: Enum.map(console, with_password)
    })
  end)

IO.puts("REFERENCE_USAGE " <> printed)
