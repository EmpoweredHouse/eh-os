defmodule Ehos.Accounts.SecondFactor do
  @moduledoc """
  A person's second factors (D-257): the codes from an app on a phone, the recovery codes that
  stand in for them, and the check of a code with its limits.

  A code from an app is a TOTP (RFC 6238): six digits, 30 seconds, SHA-1. The code of the current
  30 seconds and of the 30 before are accepted, and a code is accepted once, on every node: the
  check moves the factor's last step forward in one statement that only one node can win.

  A code is counted twice, before it is checked. On each node, 10 in 15 minutes for each person and
  each kind of first factor, as passwords are, refuse any more before the code is checked; a
  correct code is given back. In the database, a code after 100 wrong ones in a row after one
  kind of first factor is refused, a correct one too, until the count starts again: a correct code
  or a recovery code after that kind, or `start_count_again/1`. Recovery codes have a count of
  their own on each node, with the same limits.

  A passkey is checked by `Ehos.Accounts.SecondFactor.Passkey`, with user verification, and is
  not counted: each answer is to a challenge EHOS gave once, signed by a key nobody can guess.

  This module answers; it asks nobody, checks no capability and records nothing. `Ehos.Accounts`
  calls it: the question at a sign-in, the mail at the limit, the audit record of a refused factor,
  and who may start another person's count again are decided there.
  """

  import Ecto.Query

  alias Ehos.Accounts.{Factors, Person}
  alias Ehos.Accounts.SecondFactor.{Factor, Notice, Passkey, RecoveryCode, WrongCodes}
  alias Ehos.Repo

  @step_seconds 30
  @recovery_codes 10
  @factors_a_person 10
  @attempts_window_ms 15 * 60 * 1000
  @attempts_on_a_node 10
  @wrong_codes_in_a_row 100

  @typedoc """
  A refusal of a code: one that is wrong or was used, or one past the limit on this node, with the
  time until the limit's window ends and whether it is the first refusal of that window (`:first`)
  or a later one (`:again`), so that the person is told once.
  """
  @type refusal ::
          :invalid_code | {:too_many_attempts, non_neg_integer(), :first | :again}

  @doc """
  The limit on codes on each node: how many in how many minutes, for each person and each kind of
  first factor, before more are refused unchecked.
  """
  @spec limit() :: %{codes: pos_integer(), minutes: pos_integer()}
  def limit, do: %{codes: @attempts_on_a_node, minutes: div(@attempts_window_ms, 60_000)}

  @doc "How many second factors a person may have."
  @spec factors_a_person() :: pos_integer()
  def factors_a_person, do: @factors_a_person

  @doc "A new secret for a phone: 160 random bits, as RFC 4226 recommends."
  @spec new_app_secret() :: binary()
  def new_app_secret, do: NimbleTOTP.secret()

  @doc """
  Adds a phone for `person`, named `name`, once `code` shows that the phone makes the codes of
  `secret`. The code is then used: it is not accepted again.

  With the person's first factor, it also makes #{@recovery_codes} recovery codes, which the answer
  holds once; `recovery_codes` is `nil` for a later one. It refuses with `:invalid_code` when the
  phone did not make `code`, with `:too_many_factors` once the person has #{@factors_a_person},
  with `:wrong_key` when the key of second factors in use cannot read the phone added last
  (`key_check/0`), and with the changeset when the name is missing or too long. A refusal keeps
  nothing. `secret` is one that `new_app_secret/0` made, kept by the caller, never one the person
  sends.
  """
  @spec add_app(Person.t(), String.t(), <<_::160>>, term()) ::
          {:ok, %{factor: Factor.t(), recovery_codes: [String.t()] | nil}}
          | {:error, :invalid_code | :too_many_factors | :wrong_key | Ecto.Changeset.t()}
  def add_app(person, name, <<_::160>> = secret, typed) do
    with {:ok, code} <- app_code(typed),
         step when is_integer(step) <- matching_step(secret, code, now_step()) do
      Repo.transact(fn -> added(person, name, secret, step) end)
    else
      _wrong -> {:error, :invalid_code}
    end
  end

  # A clause that matches any other call, so the error a caller's mistake raises lists no secret.
  def add_app(_person, _name, _secret, _typed),
    do: raise(ArgumentError, "a secret of a phone is 20 bytes that new_app_secret/0 made")

  # Under the lock of the person's row, so two at once cannot both be the first factor, or pass the
  # cap together.
  defp added(person, name, secret, step) do
    factors = locked_factor_count(person)

    with :ok <- below_cap(factors),
         :ok <- key_in_use(),
         {:ok, factor} <- Repo.insert(Factor.totp_changeset(person, %{name: name}, secret, step)) do
      {:ok,
       %{factor: factor, recovery_codes: if(factors == 0, do: replaced_recovery_codes(person))}}
    end
  end

  # #2831: a phone is added only under the key that wrote the secrets already there, so that one
  # database never holds secrets under two keys, which no key reads all of.
  defp key_in_use do
    case key_check() do
      :wrong_key -> {:error, :wrong_key}
      _ok_or_none -> :ok
    end
  end

  @doc """
  Whether the key of second factors in use reads the secret of the phone added last (D-257):
  `:ok`, `:wrong_key` when it does not, as after a restore without the key, or `:none` when nobody
  has a phone. One row is read: the secrets of one database are written under one key, since
  `add_app/4` adds none under another.
  """
  @spec key_check() :: :ok | :wrong_key | :none
  def key_check do
    from(f in Factor,
      where: f.kind == :totp,
      order_by: [desc: f.inserted_at, desc: f.id],
      limit: 1,
      select: f.totp_secret
    )
    |> Repo.one()
    |> read_by_key()
  end

  @doc """
  How many phones there are, and how many of them the key of second factors in use cannot read
  (D-257). It reads every phone's secret, at most #{@factors_a_person} a person: a server calls it
  once, as it starts.
  """
  @spec unread_phones() :: %{phones: non_neg_integer(), unread: non_neg_integer()}
  def unread_phones do
    secrets = Repo.all(from f in Factor, where: f.kind == :totp, select: f.totp_secret)
    %{phones: length(secrets), unread: Enum.count(secrets, &(not is_binary(&1)))}
  end

  defp read_by_key(nil), do: :none
  defp read_by_key(secret) when is_binary(secret), do: :ok
  defp read_by_key(_unread), do: :wrong_key

  defp below_cap(factors) when factors < @factors_a_person, do: :ok
  defp below_cap(_factors), do: {:error, :too_many_factors}

  defp locked_factor_count(person) do
    _locked = locked_person(person)
    Repo.aggregate(from(f in Factor, where: f.person_id == ^person.id), :count)
  end

  defp locked_person(person) do
    # NO KEY: rows that name the person, such as a sign-in link the log-in page makes for anyone,
    # need not wait for it. A session's start takes the same lock (#2823), and waits.
    Repo.one!(
      from p in Person, where: p.id == ^person.id, lock: "FOR NO KEY UPDATE", select: p.id
    )
  end

  @doc """
  The second factors of `person`, in the order they were added, each with its kind and name, never
  its secret.
  """
  @spec list_factors(Person.t()) :: [Factor.t()]
  def list_factors(person) do
    Repo.all(
      from f in Factor,
        where: f.person_id == ^person.id,
        order_by: [asc: f.inserted_at, asc: f.id],
        select: struct(f, [:id, :person_id, :kind, :name, :inserted_at, :updated_at])
    )
  end

  @doc """
  Names the factor `id` of `person` by `name`. It refuses with `:not_found` for a factor that is
  not the person's, and with the changeset when the name is missing or too long.
  """
  @spec rename_factor(Person.t(), term(), term()) ::
          {:ok, Factor.t()} | {:error, :not_found | Ecto.Changeset.t()}
  def rename_factor(person, id, name) do
    case own_factor(person, id) do
      nil -> {:error, :not_found}
      factor -> factor |> Factor.name_changeset(%{name: name}) |> Repo.update()
    end
  end

  @doc """
  Removes the factor `id` of `person`, and answers its kind. With the person's last factor, their recovery codes end too,
  so a code kept from before does not stand in for a factor added later. A removal starts the
  count of wrong codes again, as D-257 says of any removal. It refuses with `:not_found` for a
  factor that is not the person's.
  """
  @spec remove_factor(Person.t(), term()) ::
          {:ok, %{last: boolean(), kind: Factor.kind()}} | {:error, :not_found}
  def remove_factor(person, id) do
    Repo.transact(fn ->
      # Under the person's lock, as adding is: two removals at once both see who is last.
      _locked = locked_person(person)

      with %Factor{} = factor <- own_factor(person, id) || {:error, :not_found} do
        Repo.delete!(factor)
        :ok = start_count_again(person)
        {:ok, %{last: recovery_codes_ended_with_last(person), kind: factor.kind}}
      end
    end)
  end

  @doc """
  Removes every second factor of `person`, their recovery codes and their counts of wrong codes,
  and answers how many factors it removed. It checks nobody's capability: its caller does, inside
  the transaction that holds the person's lock.
  """
  @spec remove_all(Person.t()) :: non_neg_integer()
  def remove_all(person) do
    {removed, _rows} = Repo.delete_all(from f in Factor, where: f.person_id == ^person.id)
    {_count, _rows} = Repo.delete_all(from r in RecoveryCode, where: r.person_id == ^person.id)
    :ok = start_count_again(person)
    removed
  end

  @doc """
  The challenge and the options of a new passkey for `person` at `rp` (D-257). The passkey keeps
  the person's id as its user handle; the person's passkeys are excluded, so an authenticator does
  not make a second one for the same person. The caller keeps the challenge on the server.
  """
  @spec passkey_registration(Person.t(), Passkey.relying_party()) :: {Wax.Challenge.t(), map()}
  def passkey_registration(person, rp),
    do: Passkey.registration(rp, {user_handle(person), person.email}, passkey_ids(person))

  @doc """
  Adds a passkey for `person`, named `name`, once `registration`, the browser's answer to
  `challenge` from `passkey_registration/2`, shows a passkey made with user verification at the
  address of `challenge`. As with `add_app/4`, the person's first factor also makes
  #{@recovery_codes} recovery codes, which the answer holds once.

  It refuses with `:invalid_passkey` for an answer that does not show such a passkey, with
  `:known_passkey` for a passkey that one of the person's factors holds already, with
  `:invalid_passkey` for one that another person's factor holds, with `:too_many_factors` once the
  person has #{@factors_a_person}, and with the changeset when the name is missing or too long. The
  name is checked before who holds the passkey, so that its refusal does not depend on the holder.
  A refusal keeps nothing.
  """
  @spec add_passkey(Person.t(), term(), Wax.Challenge.t(), term()) ::
          {:ok, %{factor: Factor.t(), recovery_codes: [String.t()] | nil}}
          | {:error, :invalid_passkey | :known_passkey | :too_many_factors | Ecto.Changeset.t()}
  def add_passkey(person, name, %Wax.Challenge{} = challenge, registration) do
    with {:ok, credential} <- Passkey.registered(challenge, user_handle(person), registration),
         do: Repo.transact(fn -> passkey_added(person, name, credential) end)
  end

  # Under the lock of the person's row, as `added/4` is.
  defp passkey_added(person, name, credential) do
    factors = locked_factor_count(person)

    with :ok <- below_cap(factors),
         {:ok, changeset} <-
           person |> Factor.passkey_changeset(%{name: name}, credential) |> valid(),
         :ok <- new_passkey(person, credential.credential_id),
         {:ok, factor} <- changeset |> Repo.insert() |> known_passkey() do
      {:ok,
       %{factor: factor, recovery_codes: if(factors == 0, do: replaced_recovery_codes(person))}}
    end
  end

  # A name that is not valid is refused before the holder is looked up, so that its refusal does
  # not depend on who holds the passkey.
  defp valid(%Ecto.Changeset{valid?: true} = changeset), do: {:ok, changeset}
  defp valid(changeset), do: {:error, changeset}

  # Another person's passkey is refused as one that is not valid, so that the refusal does not tell
  # whether another account holds a credential id.
  defp new_passkey(person, credential_id) do
    held_by =
      Repo.one(
        from f in Factor, where: f.passkey_credential_id == ^credential_id, select: f.person_id
      )

    case held_by do
      nil -> :ok
      id when id == person.id -> {:error, :known_passkey}
      _another -> {:error, :invalid_passkey}
    end
  end

  # Another person who added the same passkey meanwhile: refused as above.
  defp known_passkey({:error, %Ecto.Changeset{errors: errors} = changeset}) do
    if Keyword.has_key?(errors, :passkey_credential_id),
      do: {:error, :invalid_passkey},
      else: {:error, changeset}
  end

  defp known_passkey(inserted), do: inserted

  @doc """
  A new challenge and the options of a sign-in with a passkey at `rp` (D-257). For `person`, the
  browser may use only that person's passkeys; for `nil`, as on the log-in page, any passkey it
  holds for the console's address.
  """
  @spec passkey_sign_in(Person.t() | nil, Passkey.relying_party()) :: {binary(), map()}
  def passkey_sign_in(nil, rp), do: Passkey.sign_in_options(rp, [])
  def passkey_sign_in(person, rp), do: Passkey.sign_in_options(rp, passkey_ids(person))

  @doc """
  Checks `assertion`, the browser's answer with one of `person`'s passkeys, after the first factor
  `first` (D-257), as `Ehos.Accounts.SecondFactor.Passkey.used/3` does. An accepted passkey starts
  the count of wrong codes from an app after `first` again, as a recovery code does. It refuses
  with `:invalid_passkey`, also for a passkey that is not the person's. `:answered` is the id of
  the passkey, which the session's start reads again.
  """
  @spec check_passkey(Person.t(), Factors.first(), Passkey.relying_party(), term()) ::
          {:ok, %{answered: Ecto.UUID.t()}} | {:error, :invalid_passkey}
  def check_passkey(person, first, rp, assertion) do
    case Passkey.used(rp, assertion, &own_passkey(person, &1)) do
      {:ok, factor} ->
        :ok = count_again(person, first)
        {:ok, %{answered: factor.id}}

      {:error, _refusal} ->
        {:error, :invalid_passkey}
    end
  end

  @doc """
  The id of the person whose passkey `assertion` is, and the passkey's own id, once it is accepted
  as `check_passkey/4` accepts one: the sign-in with a passkey alone, from the log-in page (D-257). It refuses as
  `Ehos.Accounts.SecondFactor.Passkey.used/3` does: with `:unknown_passkey` for a passkey that no
  factor holds, with `{:invalid_passkey, person_id}` for a refused answer of a passkey it found,
  and with `:invalid_passkey`.
  """
  @spec passkey_holder(Passkey.relying_party(), term()) ::
          {:ok, %{person_id: Ecto.UUID.t(), answered: Ecto.UUID.t()}}
          | {:error, :invalid_passkey | :unknown_passkey | {:invalid_passkey, Ecto.UUID.t()}}
  def passkey_holder(rp, assertion) do
    with {:ok, factor} <- Passkey.used(rp, assertion, &any_passkey/1),
         do: {:ok, %{person_id: factor.person_id, answered: factor.id}}
  end

  @doc "Whether `person` has a passkey."
  @spec has_passkey?(Person.t()) :: boolean()
  def has_passkey?(person),
    do: Repo.exists?(from f in Factor, where: f.person_id == ^person.id and f.kind == :passkey)

  defp own_passkey(person, credential_id),
    do:
      Repo.get_by(Factor,
        kind: :passkey,
        passkey_credential_id: credential_id,
        person_id: person.id
      )

  defp any_passkey(credential_id),
    do: Repo.get_by(Factor, kind: :passkey, passkey_credential_id: credential_id)

  defp passkey_ids(person),
    do:
      Repo.all(
        from f in Factor,
          where: f.person_id == ^person.id and f.kind == :passkey,
          order_by: [asc: f.inserted_at],
          select: f.passkey_credential_id
      )

  defp user_handle(%Person{id: id}), do: Ecto.UUID.dump!(id)

  @doc """
  Keeps `change` for `person` to read at their next sign-in, where the installation sends no
  mail (D-257).
  """
  @spec keep_notice!(Person.t(), Notice.change()) :: Notice.t()
  def keep_notice!(person, change),
    do: Repo.insert!(%Notice{person_id: person.id, change: change, inserted_at: now()})

  @doc """
  The changes kept for `person` since they last signed in, oldest first, each with its time. They
  are gone once read, so each is told once.
  """
  @spec take_notices(Person.t()) :: [%{change: Notice.change(), at: DateTime.t()}]
  def take_notices(person) do
    {_count, notices} =
      Repo.delete_all(
        from n in Notice,
          where: n.person_id == ^person.id,
          select: %{change: n.change, at: n.inserted_at}
      )

    Enum.sort_by(notices, & &1.at, DateTime)
  end

  defp recovery_codes_ended_with_last(person) do
    last = not has_second_factor?(person)

    _ended =
      if last, do: Repo.delete_all(from r in RecoveryCode, where: r.person_id == ^person.id)

    last
  end

  defp own_factor(person, id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.get_by(Factor, id: id, person_id: person.id)
      :error -> nil
    end
  end

  @doc "The ids among `ids` of the people who have a second factor."
  @spec people_with_factor([Ecto.UUID.t()]) :: MapSet.t(Ecto.UUID.t())
  def people_with_factor(ids) do
    from(f in Factor, where: f.person_id in ^ids, distinct: true, select: f.person_id)
    |> Repo.all()
    |> MapSet.new()
  end

  @doc "A query of the ids of the people who have a second factor, for a subquery."
  @spec people_with_factor_query() :: Ecto.Query.t()
  def people_with_factor_query,
    do: from(f in Factor, distinct: true, select: f.person_id)

  @doc "Whether `person` has a second factor."
  @spec has_second_factor?(Person.t()) :: boolean()
  def has_second_factor?(person),
    do: Repo.exists?(from f in Factor, where: f.person_id == ^person.id)

  @doc """
  Whether what answered for `person` as a second factor of `kind` is still theirs: the factor
  whose id is `answered`, or for `:recovery_code` the recovery code, which new codes or the
  removal of the last factor end. The caller holds the person's lock, which every change to
  their factors takes.
  """
  @spec still_answers?(Person.t(), Factors.second(), Ecto.UUID.t() | nil) :: boolean()
  def still_answers?(_person, _kind, nil), do: false

  def still_answers?(person, :recovery_code, answered),
    do:
      Repo.exists?(from r in RecoveryCode, where: r.id == ^answered and r.person_id == ^person.id)

  def still_answers?(person, _kind, answered),
    do: Repo.exists?(from f in Factor, where: f.id == ^answered and f.person_id == ^person.id)

  @doc """
  #{@recovery_codes} new recovery codes for `person`, which the answer holds once. The old ones end.
  """
  @spec new_recovery_codes(Person.t()) :: {:ok, [String.t()]}
  def new_recovery_codes(person) do
    Repo.transact(fn ->
      _locked = locked_person(person)
      {:ok, replaced_recovery_codes(person)}
    end)
  end

  # Under the lock of the person's row: two replacements at once would each delete only the codes
  # committed before it, and leave the other's.
  defp replaced_recovery_codes(person) do
    now = Ehos.Clock.current().utc_now()

    {codes, rows} =
      Enum.unzip(for _code <- 1..@recovery_codes, do: RecoveryCode.build(person, now))

    Repo.delete_all(from r in RecoveryCode, where: r.person_id == ^person.id)
    {@recovery_codes, _rows} = Repo.insert_all(RecoveryCode, rows)
    codes
  end

  @doc """
  Checks `typed`, a code from an app that `person` gave after the first factor `first`. Spaces and
  dashes in it do not matter.

  `{:ok, %{wrong_codes: n, answered: id}}` with the wrong codes the person gave in a row after
  `first` before this one: more than 10 since the last sign-in may mean that someone else tried;
  and the id of the phone whose code it was, which the session's start reads again. It refuses with
  `{:too_many_attempts, retry_after_ms, :first | :again}` past the limit on this node, before the
  code is checked; with `:stopped` after #{@wrong_codes_in_a_row} wrong codes in a row; and with
  `:invalid_code` for a code that none of the person's phones made now, or that was accepted
  before.
  """
  @spec check_app_code(Person.t(), Factors.first(), term()) ::
          {:ok, %{wrong_codes: non_neg_integer(), answered: Ecto.UUID.t()}}
          | {:error, refusal() | :stopped}
  def check_app_code(person, first, typed) do
    key = "accounts:second_factor:totp:#{person.id}:#{first}"

    with :ok <- within_limit(key),
         {:ok, wrong_codes} <- counted_code(person, first) do
      person |> use_app_code(typed) |> app_code_answer(person, first, key, wrong_codes)
    end
  end

  defp app_code_answer({:ok, phone}, person, first, key, wrong_codes) do
    :ok = Ehos.RateLimit.current().give_back(key)
    :ok = counted_back(person, first, wrong_codes + 1)
    {:ok, %{wrong_codes: wrong_codes, answered: phone.id}}
  end

  defp app_code_answer(:error, _person, _first, _key, _wrong_codes), do: {:error, :invalid_code}

  defp use_app_code(person, typed) do
    with {:ok, code} <- app_code(typed), do: used_on_a_phone(totp_factors(person), code)
  end

  defp used_on_a_phone(factors, code) do
    step = now_step()

    case Enum.find(factors, &take_step(&1, matching_step(&1.totp_secret, code, step))) do
      nil -> :error
      phone -> {:ok, phone}
    end
  end

  defp totp_factors(person),
    do: Repo.all(from f in Factor, where: f.person_id == ^person.id and f.kind == :totp)

  # Six digits, as a person may type them from the app: with spaces or a dash between the groups.
  defp app_code(typed) when is_binary(typed) and byte_size(typed) <= 16 do
    code = for <<byte <- typed>>, byte not in ~c"\s\t\r\n-", into: "", do: <<byte>>
    if code =~ ~r/\A[0-9]{6}\z/, do: {:ok, code}, else: :error
  end

  defp app_code(_typed), do: :error

  # The code of the current step or of the one before, the current one first. A secret that did not
  # decrypt, as with another key, loads as `:error`, which makes no code.
  defp matching_step(secret, code, step) when is_binary(secret),
    do: Enum.find([step, step - 1], &NimbleTOTP.valid?(secret, code, time: &1 * @step_seconds))

  defp matching_step(_secret, _code, _step), do: nil

  # Only one node moves the last step to `step`, so a code is accepted once.
  defp take_step(_factor, nil), do: false

  defp take_step(factor, step) do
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

  `{:ok, %{left: n, answered: id}}` with the codes the person has left, and the id of the code
  used, which the session's start reads again. It refuses with
  `{:too_many_attempts, retry_after_ms, :first | :again}` past the limit on this node, before the
  code is checked, and with `:invalid_code` for a code that is not one of the person's, or that was
  used.
  """
  @spec check_recovery_code(Person.t(), Factors.first(), term()) ::
          {:ok, %{left: non_neg_integer(), answered: Ecto.UUID.t()}} | {:error, refusal()}
  def check_recovery_code(person, first, typed) do
    key = "accounts:second_factor:recovery_code:#{person.id}:#{first}"

    with :ok <- within_limit(key) do
      person |> used_recovery_code(first, typed) |> recovery_code_answer(person, key)
    end
  end

  defp recovery_code_answer({:ok, used}, person, key) do
    :ok = Ehos.RateLimit.current().give_back(key)
    {:ok, %{left: recovery_codes_left(person), answered: used}}
  end

  defp recovery_code_answer({:error, :invalid_code}, _person, _key), do: {:error, :invalid_code}

  # The code is used and the count starts again in one transaction: a code used without the start
  # would be spent, and could not start it again.
  defp used_recovery_code(person, first, typed) do
    case RecoveryCode.typed_hash(typed) do
      {:ok, hash} -> Repo.transact(fn -> used_with_count_again(person, first, hash) end)
      :error -> {:error, :invalid_code}
    end
  end

  defp used_with_count_again(person, first, hash) do
    with {:ok, used} <- take_recovery_code(person, hash) do
      :ok = count_again(person, first)
      {:ok, used}
    end
  end

  # Only one node marks a code used, so a code is accepted once.
  defp take_recovery_code(person, hash) do
    case Repo.update_all(
           from(r in RecoveryCode,
             where: r.person_id == ^person.id and r.code_hash == ^hash and is_nil(r.used_at),
             select: r.id
           ),
           set: [used_at: now()]
         ) do
      {1, [used]} -> {:ok, used}
      {0, []} -> {:error, :invalid_code}
    end
  end

  defp recovery_codes_left(person) do
    Repo.aggregate(
      from(r in RecoveryCode, where: r.person_id == ^person.id and is_nil(r.used_at)),
      :count
    )
  end

  @doc """
  The kind of second factor `typed` is, as a person types either into one field: `:totp` for six
  digits, with spaces or a dash between them, and `:recovery_code` for anything else.
  """
  @spec kind_of(term()) :: :totp | :recovery_code
  def kind_of(typed) do
    case app_code(typed) do
      {:ok, _code} -> :totp
      :error -> :recovery_code
    end
  end

  @doc """
  The wrong codes from an app that `person` gave in a row after the first factor `first`, since
  their count last started again.
  """
  @spec wrong_codes(Person.t(), Factors.first()) :: non_neg_integer()
  def wrong_codes(person, first) do
    Repo.one(
      from w in WrongCodes,
        where: w.person_id == ^person.id and w.first_factor == ^first,
        select: w.count
    ) || 0
  end

  @doc """
  Starts every count of wrong codes from an app of `person` again, after each kind of first
  factor. It checks nobody's capability: its caller does.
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
      {:allow, _count} ->
        :ok

      {:deny, retry_after_ms} ->
        {:error, {:too_many_attempts, retry_after_ms, refusal(key, retry_after_ms)}}
    end
  end

  # The first refusal of a window takes its one mark, however many come at once. The mark's window
  # starts at that refusal and lasts as long as the limit's has left, so both end together and the
  # next window that refuses has a mark of its own.
  defp refusal(key, retry_after_ms) do
    case Ehos.RateLimit.current().hit("#{key}:refused", max(retry_after_ms, 1), 1, 1) do
      {:allow, _count} -> :first
      {:deny, _retry_after_ms} -> :again
    end
  end

  # The code is counted as wrong before it is checked, in one statement, and decided by the count
  # that statement returns: codes given at the same time on several nodes cannot pass the stop
  # together. A correct code takes the count away again.
  defp counted_code(person, first) do
    {1, [%{count: count}]} =
      Repo.insert_all(
        WrongCodes,
        [%{person_id: person.id, first_factor: first, count: 1, updated_at: now()}],
        on_conflict: [inc: [count: 1], set: [updated_at: now()]],
        conflict_target: [:person_id, :first_factor],
        returning: [:count]
      )

    if count > @wrong_codes_in_a_row, do: {:error, :stopped}, else: {:ok, count - 1}
  end

  # A correct code takes away the count it added and the wrong codes before it, and leaves any
  # wrong code counted at the same moment, which its answer did not hold.
  defp counted_back(person, first, counted) do
    {:ok, :counted_back} =
      Repo.transact(fn ->
        mine = from w in WrongCodes, where: w.person_id == ^person.id and w.first_factor == ^first
        {_count, _rows} = Repo.update_all(mine, inc: [count: -counted])
        {_count, _rows} = Repo.delete_all(from w in mine, where: w.count <= 0)
        {:ok, :counted_back}
      end)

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
