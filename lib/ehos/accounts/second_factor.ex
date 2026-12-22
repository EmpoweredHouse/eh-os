defmodule Ehos.Accounts.SecondFactor do
  @moduledoc """
  A person's second factors (D-257): the codes from an app on a phone, the recovery codes that
  stand in for them, and the check of a code with its limits.

  A code from an app is a TOTP (RFC 6238): six digits, 30 seconds, SHA-1. The code of the current
  30 seconds and of the 30 before are accepted, and a code is accepted once, on every node: the
  check moves the factor's last step forward in one statement that only one node can win.

  A wrong code is counted twice. On each node, 10 in 15 minutes for each person and each kind of
  first factor, as wrong passwords are, refuse any more before the code is checked. In the
  database, 100 in a row after one kind of first factor refuse codes from an app after that kind,
  a correct one too, until the count starts again: a correct code or a recovery code after that
  kind, or `start_count_again/1`. Recovery codes have a count of their own on each node, with the
  same limits.

  This module answers; it asks nobody and records nothing. The page that asks, the mail at the
  limit and the audit record of a refused factor are where a sign-in asks for the factor.
  """

  import Ecto.Query

  alias Ehos.Accounts.{Factors, Person}
  alias Ehos.Accounts.SecondFactor.{Factor, RecoveryCode, WrongCodes}
  alias Ehos.Repo

  @step_seconds 30
  @recovery_codes 10
  @attempts_window_ms 15 * 60 * 1000
  @attempts_on_a_node 10
  @wrong_codes_in_a_row 100

  @typedoc "A refusal of a code."
  @type refusal :: :invalid_code | {:too_many_attempts, non_neg_integer()}

  @doc "A new secret for a phone: 160 random bits, as RFC 4226 recommends."
  @spec new_app_secret() :: binary()
  def new_app_secret, do: NimbleTOTP.secret()

  @doc """
  Adds a phone for `person`, named `name`, once `code` shows that the phone makes the codes of
  `secret`. The code is then used: it is not accepted again.

  With the person's first factor, it also makes #{@recovery_codes} recovery codes, which the answer
  holds once; `recovery_codes` is `nil` for a later one. `{:error, :invalid_code}` when the phone
  did not make `code`, and the changeset when the name is missing or too long. Neither keeps
  anything.
  """
  @spec add_app(Person.t(), String.t(), binary(), term()) ::
          {:ok, %{factor: Factor.t(), recovery_codes: [String.t()] | nil}}
          | {:error, :invalid_code | Ecto.Changeset.t()}
  def add_app(person, name, secret, code) do
    case matching_step(secret, code, now_step()) do
      nil -> {:error, :invalid_code}
      step -> Repo.transact(fn -> added(person, name, secret, step) end)
    end
  end

  defp added(person, name, secret, step) do
    first? = not has_second_factor?(person)

    with {:ok, factor} <- Repo.insert(Factor.totp_changeset(person, %{name: name}, secret, step)) do
      {:ok, %{factor: factor, recovery_codes: if(first?, do: replaced_recovery_codes(person))}}
    end
  end

  @doc "The second factors of `person`, in the order they were added."
  @spec list_factors(Person.t()) :: [Factor.t()]
  def list_factors(person) do
    Repo.all(
      from f in Factor,
        where: f.person_id == ^person.id,
        order_by: [asc: f.inserted_at, asc: f.id]
    )
  end

  @doc "Whether `person` has a second factor."
  @spec has_second_factor?(Person.t()) :: boolean()
  def has_second_factor?(person),
    do: Repo.exists?(from f in Factor, where: f.person_id == ^person.id)

  @doc """
  #{@recovery_codes} new recovery codes for `person`, which the answer holds once. The old ones end.
  """
  @spec new_recovery_codes(Person.t()) :: {:ok, [String.t()]}
  def new_recovery_codes(person),
    do: Repo.transact(fn -> {:ok, replaced_recovery_codes(person)} end)

  defp replaced_recovery_codes(person) do
    now = Ehos.Clock.current().utc_now()

    {codes, rows} =
      Enum.unzip(for _code <- 1..@recovery_codes, do: RecoveryCode.build(person, now))

    Repo.delete_all(from r in RecoveryCode, where: r.person_id == ^person.id)
    {@recovery_codes, _rows} = Repo.insert_all(RecoveryCode, rows)
    codes
  end

  @doc """
  Checks `typed`, a code from an app that `person` gave after the first factor `first`.

  `{:ok, %{wrong_codes: n}}` with the wrong codes the person gave in a row after `first` before
  this one: more than 10 since the last sign-in may mean that someone else tried. It refuses with
  `{:too_many_attempts, retry_after_ms}` past the limit on this node, before the code is checked;
  with `:stopped` after #{@wrong_codes_in_a_row} wrong codes in a row; and with `:invalid_code` for
  a code that none of the person's phones made now, or that was accepted before.
  """
  @spec check_app_code(Person.t(), Factors.first(), term()) ::
          {:ok, %{wrong_codes: non_neg_integer()}} | {:error, refusal() | :stopped}
  def check_app_code(person, first, typed) do
    key = "accounts:second_factor:totp:#{person.id}:#{first}"

    with :ok <- within_limit(key) do
      wrong_codes = wrong_codes(person, first)

      if wrong_codes >= @wrong_codes_in_a_row,
        do: {:error, :stopped},
        else:
          person |> accepted_app_code?(typed) |> app_code_answer(person, first, key, wrong_codes)
    end
  end

  defp app_code_answer(true, person, first, key, wrong_codes) do
    :ok = Ehos.RateLimit.current().give_back(key)
    count_again(person, first)
    {:ok, %{wrong_codes: wrong_codes}}
  end

  defp app_code_answer(false, person, first, _key, _wrong_codes) do
    count_wrong_code(person, first)
    {:error, :invalid_code}
  end

  defp accepted_app_code?(person, typed) do
    step = now_step()

    person
    |> list_factors()
    |> Enum.filter(&(&1.kind == :totp))
    |> Enum.any?(&used?(&1, matching_step(&1.totp_secret, typed, step)))
  end

  # The code of the current step or of the one before, the current one first. A secret that did not
  # decrypt, as with another key, loads as `:error`, which makes no code.
  defp matching_step(secret, <<_::binary-size(6)>> = typed, step) when is_binary(secret) do
    if typed =~ ~r/\A[0-9]{6}\z/,
      do: Enum.find([step, step - 1], &NimbleTOTP.valid?(secret, typed, time: &1 * @step_seconds))
  end

  defp matching_step(_secret, _typed, _step), do: nil

  defp used?(_factor, nil), do: false

  # Only one node moves the last step to `step`, so a code is accepted once.
  defp used?(factor, step) do
    {count, _rows} =
      Repo.update_all(
        from(f in Factor,
          where: f.id == ^factor.id,
          where: is_nil(f.totp_last_step) or f.totp_last_step < ^step
        ),
        set: [totp_last_step: step, updated_at: Ehos.Clock.current().utc_now()]
      )

    count == 1
  end

  @doc """
  Checks `typed`, a recovery code that `person` gave after the first factor `first`, and uses it:
  no node accepts it again. A recovery code that is accepted starts the count of wrong codes from
  an app after `first` again.

  `{:ok, %{left: n}}` with the codes the person has left. It refuses with
  `{:too_many_attempts, retry_after_ms}` past the limit on this node, before the code is checked,
  and with `:invalid_code` for a code that is not one of the person's, or that was used.
  """
  @spec check_recovery_code(Person.t(), Factors.first(), term()) ::
          {:ok, %{left: non_neg_integer()}} | {:error, refusal()}
  def check_recovery_code(person, first, typed) do
    key = "accounts:second_factor:recovery_code:#{person.id}:#{first}"

    with :ok <- within_limit(key) do
      person |> used_recovery_code?(typed) |> recovery_code_answer(person, first, key)
    end
  end

  defp recovery_code_answer(true, person, first, key) do
    :ok = Ehos.RateLimit.current().give_back(key)
    count_again(person, first)
    {:ok, %{left: recovery_codes_left(person)}}
  end

  defp recovery_code_answer(false, _person, _first, _key), do: {:error, :invalid_code}

  # Only one node marks a code used, so a code is accepted once.
  defp used_recovery_code?(person, typed) do
    case RecoveryCode.typed_hash(typed) do
      {:ok, hash} -> used_recovery_hash?(person, hash)
      :error -> false
    end
  end

  defp used_recovery_hash?(person, hash) do
    {count, _rows} =
      Repo.update_all(
        from(r in RecoveryCode,
          where: r.person_id == ^person.id and r.code_hash == ^hash and is_nil(r.used_at)
        ),
        set: [used_at: now()]
      )

    count == 1
  end

  defp recovery_codes_left(person) do
    Repo.aggregate(
      from(r in RecoveryCode, where: r.person_id == ^person.id and is_nil(r.used_at)),
      :count
    )
  end

  @doc """
  Starts every count of wrong codes from an app of `person` again, after each kind of first
  factor: after a new password, or for a holder of `ehos.people.manage`.
  """
  @spec start_count_again(Person.t()) :: :ok
  def start_count_again(person) do
    {_count, _rows} = Repo.delete_all(from w in WrongCodes, where: w.person_id == ^person.id)
    :ok
  end

  # Each attempt is counted before it is checked, so attempts made at the same time cannot pass
  # the limit together; a correct one is given back.
  defp within_limit(key) do
    case Ehos.RateLimit.current().hit(key, @attempts_window_ms, @attempts_on_a_node, 1) do
      {:allow, _count} -> :ok
      {:deny, retry_after_ms} -> {:error, {:too_many_attempts, retry_after_ms}}
    end
  end

  defp wrong_codes(person, first) do
    Repo.one(
      from w in WrongCodes,
        where: w.person_id == ^person.id and w.first_factor == ^first,
        select: w.count
    ) || 0
  end

  # One statement, so wrong codes given at the same time on several nodes are all counted.
  defp count_wrong_code(person, first) do
    {1, _rows} =
      Repo.insert_all(
        WrongCodes,
        [%{person_id: person.id, first_factor: first, count: 1, updated_at: now()}],
        on_conflict: [inc: [count: 1], set: [updated_at: now()]],
        conflict_target: [:person_id, :first_factor]
      )

    :ok
  end

  defp count_again(person, first) do
    {_count, _rows} =
      Repo.delete_all(
        from w in WrongCodes, where: w.person_id == ^person.id and w.first_factor == ^first
      )

    :ok
  end

  defp now_step, do: div(DateTime.to_unix(Ehos.Clock.current().utc_now()), @step_seconds)

  defp now, do: DateTime.truncate(Ehos.Clock.current().utc_now(), :second)
end
