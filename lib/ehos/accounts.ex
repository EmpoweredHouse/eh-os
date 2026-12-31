defmodule Ehos.Accounts do
  @moduledoc """
  People and how they sign in to the console: registering and inviting them, their sessions and the
  links mailed to them, their passwords and addresses, and disabling them. A decision a person asks
  for is recorded in the audit record, except a sign-in or reset link refused past the bound of
  refusals recorded, and a reset asked for without mail, as their docs say.
  """

  use Boundary,
    deps: [
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Clock,
      Ehos.Console,
      Ehos.Mailer,
      Ehos.RateLimit,
      Ehos.Repo,
      Ehos.SignIn.Settings,
      Ehos.SignInSessions,
      Ehos.Text,
      Ehos.Workloads
    ],
    exports: [Authentication, Factors, Person, PersonNotifier, PersonToken, Scope]

  import Ecto.Query, warn: false

  require Logger
  alias Ehos.Repo

  alias Ehos.Accounts.{
    Authentication,
    EmailChange,
    Factors,
    MailboxCode,
    Person,
    PersonNotifier,
    PersonToken,
    Scope,
    SecondFactor,
    SecondFactorCover,
    SecondFactorMail,
    SecondFactorRenewal,
    SecondFactorRequirement
  }

  alias Ehos.Accounts.SecondFactor.Vault
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Authority.Principal
  alias Ehos.SignIn.Settings
  alias Ehos.SignInSessions

  @manage "ehos.people.manage"
  @hour_ms 60 * 60 * 1000
  @link_requests_an_hour 3
  # #1385: wrong passwords on the log-in page, for one email address and from one client.
  @password_attempts_window_ms 15 * 60 * 1000
  @password_attempts_per_address 10
  @password_attempts_per_client 30
  @read "ehos.people.read"
  @second_factor_mark_seconds 10 * 60
  @wrong_codes_for_new_password 10
  # D-257: a people manager's code at the question after a password, for one person on each node.
  @mailbox_code_attempts 10
  # D-257: a change to one's own factors needs a sign-in this recent, as the account's pages do.
  @own_factors_minutes 10

  @typedoc """
  A second factor refused at a sign-in (D-257): none given where one is needed, a code that is
  wrong or was used, one past the limit on this node with the milliseconds until the limit ends,
  or a code from an app after 100 wrong ones in a row.
  """
  @type second_factor_refusal ::
          :second_factor_required
          | :invalid_code
          | :invalid_passkey
          | :stopped
          | {:too_many_attempts, non_neg_integer()}

  ## Database getters

  @doc """
  Gets a person by email.

  ## Examples

      iex> get_person_by_email("foo@example.com")
      %Person{}

      iex> get_person_by_email("unknown@example.com")
      nil

  """
  @spec get_person_by_email(String.t()) :: Person.t() | nil
  def get_person_by_email(email) when is_binary(email) do
    Repo.get_by(Person, email: email)
  end

  @doc """
  Gets a person by email and password.

  ## Examples

      iex> get_person_by_email_and_password("foo@example.com", "correct_password")
      %Person{}

      iex> get_person_by_email_and_password("foo@example.com", "invalid_password")
      nil

  """
  @spec get_person_by_email_and_password(String.t(), String.t()) :: Person.t() | nil
  def get_person_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    person = get_person_by_email(email)
    if Person.valid_password?(person, password) and not Person.disabled?(person), do: person
  end

  @doc """
  Decides a log-in with a password, as the log-in page posts it from `client`, the address the
  request came from, or `nil` where EHOS does not know it, and records a refusal (D-46).

  At most #{@password_attempts_per_address} wrong passwords for one email address, and
  #{@password_attempts_per_client} from one client, in #{div(@password_attempts_window_ms, 60_000)}
  minutes from the first attempt, correct or wrong; one more is refused as
  `{:too_many_attempts, retry_after_ms}` before the password is checked, whoever holds the address
  and whether the password is correct, so the refusal tells nobody either. Each attempt is counted
  before it is checked, so attempts made at the same time cannot pass the limit together, and a
  correct one is taken back. Counted on each node (`Ehos.RateLimit`). Anyone can use up an
  address's allowance, and so keep its person from logging in with a password until the window
  ends; where EHOS sends mail, a sign-in link still signs them in.

  A wrong password is recorded as `:invalid_credentials`, or `:disabled` for someone disabled,
  naming the person when the address is someone's and keeping nothing of it; past the limit, one
  row for each window that refuses, as `:too_many_attempts`. Rows are recorded within a bound
  (D-145), as the page's link requests are. An `email` or a `password` that is not a string, as a
  form can send, is a wrong password.
  """
  @spec log_in_by_password(term(), term(), String.t() | nil) ::
          {:ok, Person.t()}
          | {:error, :invalid_credentials | {:too_many_attempts, non_neg_integer()}}
  def log_in_by_password(email, password, client) do
    keys = password_attempt_keys(email, client)

    case Enum.find_value(keys, &refused_attempt/1) do
      nil -> email |> checked_password(password) |> given_back(keys)
      {retry_after_ms, key} -> too_many_attempts(email, retry_after_ms, key)
    end
  end

  # A correct password does not count against the limit: it takes back the attempt it held.
  defp given_back({:ok, _person} = signed_in, keys) do
    Enum.each(keys, fn {key, _limit} -> Ehos.RateLimit.current().give_back(key) end)

    signed_in
  end

  defp given_back(refused, _keys), do: refused

  # The address is kept as its hash: anyone can post any string, of any length, as an address.
  defp password_attempt_keys(email, client) do
    address = if is_binary(email), do: String.downcase(email), else: ""
    hash = :sha256 |> :crypto.hash(address) |> Base.url_encode64(padding: false)
    by_address = {"accounts:password_attempts:address:#{hash}", @password_attempts_per_address}

    # The client first: one it refuses counts against no address, and makes no key of one.
    if client,
      do: [
        {"accounts:password_attempts:client:#{client}", @password_attempts_per_client},
        by_address
      ],
      else: [by_address]
  end

  defp refused_attempt({key, limit}) do
    case Ehos.RateLimit.current().hit(key, @password_attempts_window_ms, limit, 1) do
      {:allow, _count} -> nil
      {:deny, retry_after_ms} -> {retry_after_ms, key}
    end
  end

  defp checked_password(email, password) when is_binary(email) and is_binary(password) do
    case get_person_by_email_and_password(email, password) do
      %Person{} = person -> {:ok, person}
      nil -> wrong_password(email)
    end
  end

  defp checked_password(email, _password), do: wrong_password(email)

  defp wrong_password(email) do
    {reason, subject_id} =
      case person_for_link(email) do
        nil -> {:invalid_credentials, nil}
        %Person{disabled_at: %DateTime{}} = person -> {:disabled, person.id}
        person -> {:invalid_credentials, person.id}
      end

    _ = refused_password(reason, subject_id)
    {:error, :invalid_credentials}
  end

  # #1385: one row for each window that refuses, not one for each attempt it refuses: the first
  # refusal of a key's window takes its one mark, atomically, however many come at once. The mark
  # ends when the key's window does, so the next window that refuses has one of its own.
  defp too_many_attempts(email, retry_after_ms, key) do
    mark = Ehos.RateLimit.current().hit("#{key}:recorded", max(retry_after_ms, 1), 1, 1)

    _ =
      if match?({:allow, _count}, mark),
        do: refused_password(:too_many_attempts, person_id(email))

    {:error, {:too_many_attempts, retry_after_ms}}
  end

  defp person_id(email) do
    case person_for_link(email) do
      %Person{id: id} -> id
      nil -> nil
    end
  end

  # The page is open to anyone: a refusal for an address nobody holds is recorded at most 60 a
  # minute for the installation, and one naming a person at most 60 a minute for that person.
  defp refused_password(reason, subject_id, method \\ "password") do
    bound_key =
      if subject_id,
        do: "accounts:refused_passwords:#{subject_id}",
        else: "accounts:unknown_passwords"

    if Audit.recordable?([bound_key]),
      do:
        Audit.refused(nil, "session.sign_in", reason,
          subject_id: subject_id,
          details: %{"method" => method}
        )
  end

  @doc """
  Gets a single person.

  Raises `Ecto.NoResultsError` if the Person does not exist.

  ## Examples

      iex> get_person!(123)
      %Person{}

      iex> get_person!(456)
      ** (Ecto.NoResultsError)

  """
  @spec get_person!(Ecto.UUID.t()) :: Person.t()
  def get_person!(id), do: Repo.get!(Person, id)

  @doc """
  Gets a person by id, or `nil` when there is none or `id` is not a UUID, as it can be when it
  comes from a page's event.
  """
  @spec get_person(term()) :: Person.t() | nil
  def get_person(id) when is_binary(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.get(Person, id)
      :error -> nil
    end
  end

  def get_person(_not_an_id), do: nil

  @doc """
  Lists the people in the order of their email, for a caller who holds `ehos.people.read` at the
  whole platform, which `ehos.people.manage` implies (D-80): every one, the disabled included, for
  a manager, and the invited and joined for a reader, as the API answers them.
  """
  @spec list_people(Scope.t() | nil) :: {:ok, [Person.t()]} | {:error, :forbidden}
  def list_people(scope) do
    cond do
      manager?(scope) ->
        {:ok, Repo.all(from p in Person, order_by: p.email)}

      Authority.allowed?(scope && scope.person, @read, :platform) ->
        {:ok, Repo.all(from p in Person, where: is_nil(p.disabled_at), order_by: p.email)}

      true ->
        {:error, :forbidden}
    end
  end

  @typedoc "A person's state, as the people API names it (D-80)."
  @type state :: :invited | :joined | :disabled

  @doc """
  The person `id` names, for a caller about to change them with `action`, one of the actions a
  manager takes (D-80). The capability is asked first, and a refusal recorded, so a caller without
  it learns nothing of who exists; the change itself asks again, under its lock.
  """
  @spec person_to_manage(Scope.t() | nil, Audit.action(), term()) ::
          {:ok, Person.t()} | {:error, :forbidden | :not_found}
  def person_to_manage(scope, action, id) do
    with :ok <- may_manage_people(scope, action, id) do
      person_found(id)
    end
  end

  defp person_found(id) do
    case get_person(id) do
      %Person{} = person -> {:ok, person}
      nil -> {:error, :not_found}
    end
  end

  @doc """
  Whether the caller may take `action`, one a manager takes, asked without a lock, and a refusal
  recorded (D-80). Asked before a decision that takes D-47's lock, so a caller who may not cannot
  hold every change to the bindings up; the decision asks again under the lock.
  """
  @spec may_manage_people(Scope.t() | nil, Audit.action(), term()) :: :ok | {:error, :forbidden}
  def may_manage_people(scope, action, subject \\ nil) do
    if manager?(scope) do
      :ok
    else
      # The row names whom the attempt was aimed at; Audit keeps an id that names nobody aside.
      _ = Audit.refused(scope, action, :forbidden, capability: @manage, subject_id: subject)
      {:error, :forbidden}
    end
  end

  @doc """
  The state of each person among `ids`, by id, in one read: an id that names no person is left out.
  """
  @spec states([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => state()}
  def states(ids) when is_list(ids),
    do:
      for(
        person <- Repo.all(from p in Person, where: p.id in ^Enum.uniq(ids)),
        into: %{},
        do: {person.id, state(person)}
      )

  @doc "A person's state as the people API names it (D-80)."
  @spec state(Person.t()) :: state()
  def state(%Person{disabled_at: %DateTime{}}), do: :disabled
  def state(%Person{confirmed_at: %DateTime{}}), do: :joined
  def state(%Person{}), do: :invited

  @doc """
  How each person among `ids` is shown, by id: by their email. An id that names no person is left
  out; `Ehos.Principals.labels/1` labels every kind of principal.
  """
  @spec labels([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => %{kind: :person, label: String.t()}}
  def labels(ids) do
    for {id, email} <-
          Repo.all(from p in Person, where: p.id in ^Enum.uniq(ids), select: {p.id, p.email}),
        into: %{},
        do: {id, %{kind: :person, label: email}}
  end

  @doc """
  The people who hold `capability` at `scope`, each with the scopes they hold it at that contain
  `scope`, the nearest first, as `Ehos.Authority.holding/2` reads them. Neither agents nor disabled
  people: who may be asked to act there, as a promotion's mail asks (D-151).
  """
  @spec people_holding(Authority.capability(), Authority.scope()) ::
          [{Person.t(), [Authority.scope()]}]
  def people_holding(capability, scope) do
    holding = Authority.holding(capability, scope)
    ids = Enum.map(holding, &elem(&1, 0))

    people =
      Map.new(
        Repo.all(from p in Person, where: p.id in ^ids and is_nil(p.disabled_at)),
        &{&1.id, &1}
      )

    for {id, scopes} <- holding, Map.has_key?(people, id), do: {Map.fetch!(people, id), scopes}
  end

  @doc """
  The people who administer the whole platform (D-37), have signed in and are not disabled: whom
  EHOS tells about the installation itself (D-263). Ordered by address.
  """
  @spec platform_administrators() :: [Person.t()]
  def platform_administrators do
    administrators =
      from b in Authority.platform_administrators(),
        where: ^Authority.unended(),
        select: b.principal_id

    Repo.all(
      from p in Person,
        where: p.id in subquery(administrators),
        where: is_nil(p.disabled_at) and not is_nil(p.confirmed_at),
        order_by: p.email
    )
  end

  @doc """
  Whether `principal` administers the whole platform and no other person who is not disabled
  does. Removing that from them would leave nobody who can bind anything (D-37), so it is refused.

  Take `Ehos.Authority.lock_bindings/0` first, or the answer can be stale by the time it is acted
  on.
  """
  @spec last_platform_administrator?(%{:id => Ecto.UUID.t(), optional(atom()) => term()}) ::
          boolean()
  def last_platform_administrator?(%{id: principal_id}) do
    platform_administrators = Authority.platform_administrators()

    Repo.exists?(from b in platform_administrators, where: b.principal_id == ^principal_id) and
      not Repo.exists?(
        from b in platform_administrators,
          join: p in Person,
          on: p.id == b.principal_id,
          where: b.principal_id != ^principal_id and is_nil(p.disabled_at)
      )
  end

  ## Person registration

  @doc """
  Registers a person.

  ## Examples

      iex> register_person(%{field: value})
      {:ok, %Person{}}

      iex> register_person(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  @spec register_person(map()) :: {:ok, Person.t()} | {:error, Ecto.Changeset.t()}
  def register_person(attrs) do
    changeset = Person.email_changeset(%Person{}, attrs)

    # D-37: a person is inserted with their principal, and shares its id.
    Repo.transact(fn ->
      principal = Repo.insert!(%Principal{kind: :person})

      changeset
      |> Ecto.Changeset.put_change(:id, principal.id)
      |> Repo.insert()
    end)
  end

  @doc """
  Invites a person by email (D-35): registers them, unconfirmed and without a password, unless they
  exist already, and returns a magic-link token that signs them in once, within the magic-link
  lifetime. Signing in with it confirms them, as it does after the generated registration. Their
  earlier sign-in and invitation links are deleted, so only the newest signs in: inviting again is
  how a link that someone else may have seen, and nobody has used, is taken away (#446).

  This is the link an invitation hands over instead of mailing it: a short sign-in link, never one
  that sets a password (D-163). A mailed invitation takes `invite_person_by_mail/2`.

  A disabled person is not invited: they are re-enabled first, by someone who holds
  `ehos.people.manage`.

  Nothing is recorded and nothing is mailed: this is the step that `invite_person/5` and the
  release command's `print_invitation` each take inside a decision that records it
  (D-39). It is public because the release command is another module.
  """
  @spec invite_person(String.t()) ::
          {:ok, Person.t(), String.t()} | {:error, :disabled | Ecto.Changeset.t()}
  def invite_person(email) when is_binary(email) do
    with {:ok, person} <- fetch_or_register_person(email),
         false <- Person.disabled?(person) do
      :ok = end_links(person)
      {:ok, person, login_token!(person)}
    else
      true -> {:error, :disabled}
      {:error, _changeset} = error -> error
    end
  end

  @doc """
  Invites a person by email as `invite_person/1` does, for an invitation that mails its link: the
  token is an invitation's (D-163), which lives `PersonToken.invitation_validity_in_days/0` and
  signs nobody in until its page is submitted, with a password, or, for a person who may open the
  console, without one (`accept_invitation/2`). `target`, the application and
  environment of an invitation made through an application, is kept on the token's row.

  Nothing is recorded and nothing is mailed: the caller's decision does both.
  """
  @spec invite_person_by_mail(String.t(), {Ecto.UUID.t(), Ecto.UUID.t()} | nil) ::
          {:ok, Person.t(), String.t()} | {:error, :disabled | Ecto.Changeset.t()}
  def invite_person_by_mail(email, target) when is_binary(email) do
    with {:ok, person} <- fetch_or_register_person(email),
         false <- Person.disabled?(person) do
      :ok = end_links(person)
      {:ok, person, invitation_token!(person, target)}
    else
      true -> {:error, :disabled}
      {:error, _changeset} = error -> error
    end
  end

  @doc """
  The person a valid invitation link `token` was mailed to, and the application environment it was
  made for, if any (D-163); or `nil`. Looking it up uses nothing.
  """
  @spec get_invitation(term()) ::
          {Person.t(), {Ecto.UUID.t(), Ecto.UUID.t()} | nil} | nil
  def get_invitation(token) do
    case link_row(:invitation, token) do
      {person, row} -> {person, target(row)}
      nil -> nil
    end
  end

  defp link_query(:sign_in, token) when is_binary(token),
    do: PersonToken.verify_magic_link_token_query(token)

  defp link_query(:invitation, token) when is_binary(token),
    do: PersonToken.verify_invitation_token_query(token)

  defp link_query(:reset, token) when is_binary(token),
    do: PersonToken.verify_reset_token_query(token)

  defp link_query(_kind, _not_a_string), do: :error

  defp target(%PersonToken{application_id: application_id, environment_id: environment_id})
       when is_binary(application_id) and is_binary(environment_id),
       do: {application_id, environment_id}

  defp target(%PersonToken{}), do: nil

  @doc """
  Accepts the invitation `token` was mailed for (D-163): in one transaction, confirms the person,
  sets the password `attrs` gives and ends every link and session of theirs, and records the
  password as theirs. A password refused leaves the link unused.

  `:no_password` instead of `attrs` confirms them without one, as a sign-in link does, only for a
  person who may open the console (D-131): a person brought in through an application sets one.

  A person who has a second factor gives it as `typed`, a code from an app or a recovery code,
  which is checked before the link is used (D-257); a refused one leaves the link unused.

  Returns the proof of the sign-in, the session tokens to disconnect and the application
  environment the invitation was made for, read before the links end.
  """
  @spec accept_invitation(term(), map() | :no_password, term()) ::
          {:ok, {Authentication.t(), [PersonToken.t()], {Ecto.UUID.t(), Ecto.UUID.t()} | nil}}
          | {:error,
             :not_found | :password_required | Ecto.Changeset.t() | second_factor_refusal()}
  def accept_invitation(token, attrs, typed \\ nil)

  def accept_invitation(token, :no_password, typed) do
    with {:ok, person, _row} <- link_unlocked(:invitation, token),
         :ok <- may_skip_password(person),
         {:ok, factors} <- factors_given(person, :mailbox, typed, "invitation") do
      Repo.transact(fn -> joined_without_password(token, factors) end)
    end
  end

  def accept_invitation(token, attrs, typed) when is_map(attrs) do
    with {:ok, person, _row} <- link_unlocked(:invitation, token),
         {:ok, attrs} <- valid_password(person, attrs),
         {:ok, factors} <- factors_given(person, :mailbox, typed, "invitation") do
      hashed = hashed_password(person, attrs)

      Scope.for_person(person)
      |> Audit.decide("person.password_change", [subject_id: person.id], fn ->
        joined(token, hashed, factors)
      end)
      |> password_told(person.id)
    end
  end

  def accept_invitation(_token, _attrs, _typed), do: {:error, :not_found}

  defp joined_without_password(token, factors) do
    with {:ok, person, row} <- link_locked(:invitation, token),
         :ok <- enough(person, factors),
         :ok <- may_skip_password(person),
         {:ok, {person, expired}} <-
           person |> Person.confirm_changeset() |> update_and_expire_tokens() do
      {:ok, {proof(person, factors), expired, target(row)}}
    end
  end

  defp joined(token, hashed, factors) do
    with {:ok, person, row} <- link_locked(:invitation, token),
         :ok <- enough(person, factors),
         {:ok, {person, expired}} <-
           person
           |> Person.confirm_changeset()
           |> Ecto.Changeset.change(hashed_password: hashed)
           |> update_and_expire_tokens() do
      {:ok, {proof(person, factors), expired, target(row)}, details: %{"invitation" => true}}
    end
  end

  # Validated first, without bcrypt, so that a limit checked after it, such as the second factor's,
  # is taken before the slow work (#1385). The page asks for the password twice, so a request
  # without the second is refused.
  defp valid_password(person, attrs) do
    changeset =
      person
      |> Person.password_changeset(attrs, hash_password: false)
      |> Ecto.Changeset.validate_confirmation(:password, required: true)

    with {:ok, _person} <- Ecto.Changeset.apply_action(changeset, :update), do: {:ok, attrs}
  end

  # Hashed before the transaction, so no lock waits on bcrypt; `attrs` passed valid_password/2.
  defp hashed_password(person, attrs) do
    {:ok, %Person{hashed_password: hashed}} =
      person |> Person.password_changeset(attrs) |> Ecto.Changeset.apply_action(:update)

    hashed
  end

  defp link_unlocked(kind, token) do
    case link_row(kind, token) do
      {person, row} -> {:ok, person, row}
      nil -> {:error, :not_found}
    end
  end

  # Locked, so that two submissions of one link use it once: the second finds no token. The
  # person's row first, then the token's, as disabling them takes them, and read again under both.
  defp link_locked(kind, token) do
    with {:ok, person, row} <- link_unlocked(kind, token),
         :ok <- lock_link(person, row),
         do: link_unlocked(kind, token)
  end

  defp lock_link(person, row) do
    _person = lock_person!(person.id)

    case Repo.one(from(t in PersonToken, where: t.id == ^row.id, lock: "FOR UPDATE")) do
      %PersonToken{} -> :ok
      nil -> {:error, :not_found}
    end
  end

  defp link_row(kind, token) do
    case link_query(kind, token) do
      {:ok, query} -> Repo.one(query)
      :error -> nil
    end
  end

  ## Password reset

  @doc """
  Mails a link that resets the password of whoever has `email`, as the log-in page's "Forgot your
  password?" asks (D-163), and records the request: allowed, naming the person, or refused as
  `:disabled` or, past three an hour for one person, `:too_many_links`, naming them too, or as
  `:unknown_email`, keeping nothing of the address. The caller tells nobody which it was. Each
  refusal is recorded within a bound, as `request_login_link/3`'s are. Without mail it is refused
  as `:mail_required`, and nothing is made or recorded.

  The link lives `PersonToken.reset_validity_in_minutes/0` and ends no other link; the password
  still signs in until a new one is set. Someone who has not joined is mailed an invitation link
  instead, which binds nothing and names no application.
  """
  @spec request_password_reset(Scope.t() | nil, term(), (String.t() -> String.t())) ::
          {:ok, Person.t()}
          | {:error, :unknown_email | :disabled | :too_many_links | :mail_required | :not_mailed}
  def request_password_reset(scope, email, url_fun) when is_function(url_fun, 1) do
    with :ok <- mail_enabled(),
         do:
           request_link(scope, "session.reset_request", email, url_fun, {
             "accounts:reset_requests",
             &reset_token!/1
           })
  end

  @doc """
  Mails `person` a link that resets their password, for a caller who holds `ehos.people.manage`
  (D-163), and records the decision. The link goes to the person only, never to the caller, so
  without mail the reset is refused (`:mail_required`), as it is for a disabled person and, past
  three an hour for one person, as `:too_many_links`. Their password still signs in until they set
  a new one. Someone who has not joined is mailed an invitation link instead.

  It is safe only while nobody but the person can change their address: a reset follows the
  address, which `request_email_change/3` changes on the person's own scope alone.
  """
  @spec reset_person_password(Scope.t() | nil, Person.t(), (String.t() -> String.t())) ::
          {:ok, Person.t()}
          | {:error,
             :forbidden | :mail_required | :disabled | :not_found | :too_many_links | :not_mailed}
  def reset_person_password(scope, %Person{} = person, url_fun) when is_function(url_fun, 1) do
    entry = [capability: @manage, subject_id: person.id]

    decided =
      Audit.decide(scope, "person.password_reset", entry, fn ->
        # D-47: before the manager's own bindings are read. Shared, as a rename's is: it binds
        # nothing, and is ordered still against a disabling or an enabling.
        :ok = Authority.lock_bindings(:shared)

        with :ok <- authorize_manager(scope),
             :ok <- mail_enabled(),
             {:ok, current} <- enabled_now(person.id),
             do: manager_reset(current)
      end)

    # D-163: a reset's mail names the people manager, and an agent's says a people manager asked;
    # an invitation's names the person who invites, or nobody.
    with {:ok, {person, {kind, token}}} <- decided do
      person
      |> deliver_link(kind, url_fun.(token), inviter(scope) || :people_manager)
      |> mailed(person)
    end
  end

  defp mail_enabled, do: if(Ehos.Mailer.enabled?(), do: :ok, else: {:error, :mail_required})

  defp enabled_now(person_id) do
    case Repo.get(Person, person_id) do
      %Person{disabled_at: nil} = person -> {:ok, person}
      %Person{} -> {:error, :disabled}
      nil -> {:error, :not_found}
    end
  end

  # D-163: a people manager's resets have a limit of their own, apart from the log-in page's.
  defp manager_reset(person) do
    case link_hit("accounts:manager_resets:#{person.id}") do
      {:allow, _count} -> {:ok, {person, reset_token!(person)}, subject_id: person.id}
      {:deny, _retry_after_ms} -> {:error, :too_many_links, subject_id: person.id}
    end
  end

  # D-163: someone who has not joined is mailed an invitation link instead, which binds nothing and
  # names no application.
  defp reset_token!(%Person{confirmed_at: nil} = person),
    do: {:invitation, invitation_token!(person, nil)}

  defp reset_token!(person) do
    {encoded_token, person_token} = PersonToken.build_email_token(person, "reset")
    Repo.insert!(person_token)
    {:reset, encoded_token}
  end

  @doc """
  The person a valid reset link `token` was mailed to, or `nil` (D-163). Looking it up uses
  nothing.
  """
  @spec get_password_reset(term()) :: Person.t() | nil
  def get_password_reset(token) do
    case link_row(:reset, token) do
      {person, _row} -> person
      nil -> nil
    end
  end

  @doc """
  Sets the password `attrs` gives for the person the reset link `token` was mailed to (D-163): in
  one transaction, with every link and session of theirs ended, recorded as their password change.
  A password refused leaves the link unused, and the old password signs in until then.

  A person who has a second factor gives it as `typed`, a code from an app or a recovery code,
  checked after the password and before the link is used (D-257); a refused one leaves the link
  unused and the password as it was. A code accepted for a link that another submission used
  meanwhile stays used. A factor added meanwhile, seen under the person's lock, refuses a sign-in
  that gave none. Returns the proof of the sign-in and the session tokens to
  disconnect.
  """
  @spec reset_password(term(), map(), term()) ::
          {:ok, {Authentication.t(), [PersonToken.t()]}}
          | {:error, :not_found | Ecto.Changeset.t() | second_factor_refusal()}
  def reset_password(token, attrs, typed \\ nil)

  def reset_password(token, attrs, typed) when is_map(attrs) do
    with {:ok, person, _row} <- link_unlocked(:reset, token),
         {:ok, attrs} <- valid_password(person, attrs),
         {:ok, factors} <- factors_given(person, :mailbox, typed, "reset") do
      hashed = hashed_password(person, attrs)

      Scope.for_person(person)
      |> Audit.decide("person.password_change", [subject_id: person.id], fn ->
        reset(token, hashed, factors)
      end)
      |> password_told(person.id)
    end
  end

  def reset_password(_token, _attrs, _typed), do: {:error, :not_found}

  defp reset(token, hashed, factors) do
    with {:ok, person, _row} <- link_locked(:reset, token),
         :ok <- enough(person, factors),
         {:ok, {person, expired}} <-
           person |> Ecto.Changeset.change(hashed_password: hashed) |> update_and_expire_tokens() do
      {:ok, {proof(person, factors), expired}, details: %{"reset" => true}}
    end
  end

  @doc "How long a link that resets a password works: minutes after it was made (D-163)."
  @spec reset_validity_in_minutes() :: pos_integer()
  defdelegate reset_validity_in_minutes, to: PersonToken

  defp may_skip_password(person),
    do: if(Authority.console?(person), do: :ok, else: {:error, :password_required})

  @doc """
  Invites a person from the console, for a caller who holds `ehos.people.manage` (D-35).

  When the installation sends mail, an invitation link is mailed to them (D-163) and the result says
  `:mailed`. When it does not (D-36), nothing is mailed and the link is returned instead, for the
  caller to pass on, as the release command prints it. `magic_link_url_fun` turns the token into
  the link.

  Someone who has already joined is not invited: they ask the login page for a link, which goes
  only to them. Otherwise, without mail, whoever invites would be handed a link that signs them in
  as that person. For the same reason, without mail, someone invited before is invited again only
  by a caller who could have bound each of their bindings themselves, so the link gives the caller
  nothing they could not give themselves (D-47); otherwise it is refused as `:beyond_inviter`.

  `covers` is that check: whether the inviter could have bound each of the invitee's bindings, as
  `Ehos.RoleBindings.covers?/2` answers it, asked inside the invitation's decision, under the
  bindings' lock. The console and EHOS's API invite through `Ehos.People.invite_person/4`, which
  gives it; a caller of this function must pass `Ehos.RoleBindings.covers?/2` as well, or the
  rule is not held.

  `name:` gives the person a name (D-80), which an invitation again also replaces. `hand_link:
  false`, which the API passes, invites without mail and hands no link to anyone (`:none`): a
  sign-in link goes only into the console, never into another system's responses and logs (D-80).

  Every invitation ends the person's earlier sign-in and invitation links (#446, D-163),
  `hand_link: false` included,
  which then leaves them none until they are given another.

  A person an application brought in (D-207) is not invited until the caller confirms it with
  `confirm: true`: the invitation binds `ehos.member`, so they may open the console, and ends the
  link the application sent, so the new one takes them to the console. Unconfirmed, it is refused
  as `:confirmation_required`; `resend_invitation/4` mails the application's link again instead.
  """
  @spec invite_person(
          Scope.t() | nil,
          String.t(),
          (String.t() -> String.t()),
          (Ehos.Authority.principal() | nil, Person.t() -> boolean()),
          keyword()
        ) ::
          {:ok, Person.t(), :mailed | {:link, String.t()} | :none}
          | {:error,
             :forbidden
             | :joined
             | :confirmation_required
             | :beyond_inviter
             | :disabled
             | :not_mailed
             | Ecto.Changeset.t()}
  def invite_person(scope, email, magic_link_url_fun, covers, opts)
      when is_binary(email) and is_function(magic_link_url_fun, 1) and is_function(covers, 2) do
    delivery =
      cond do
        Ehos.Mailer.enabled?() -> "mail"
        Keyword.get(opts, :hand_link, true) -> "link"
        true -> "none"
      end

    entry = [capability: @manage, details: %{"delivery" => delivery}]

    decided =
      Audit.decide(scope, "person.invite", entry, fn ->
        # D-47: before anything the decision rests on is read, the inviter's bindings included.
        :ok = Authority.lock_bindings()

        with :ok <- authorize_manager(scope),
             :ok <- not_joined(email),
             :ok <- confirmed(email, Keyword.get(opts, :confirm, false)),
             {:ok, person, url} <- invitation(delivery, email, magic_link_url_fun),
             {:ok, person} <- named(person, Keyword.get(opts, :name)),
             :ok <- within_inviter(delivery, scope, person, covers) do
          :ok = bind_member(scope, person)
          {:ok, {person, url}, subject_id: person.id, details: %{"email" => person.email}}
        end
      end)

    # Mailed once the invitation has committed, so a relay that refuses cannot undo it.
    case decided do
      {:ok, {person, url}} -> deliver_invitation(delivery, person, url, inviter(scope))
      {:error, _reason} = refused -> refused
    end
  end

  @doc """
  Binds `ehos.member` to `person`, invited into the installation by `scope`, unless they hold it,
  and records the binding (D-131): in the invitation's own decision, under the bindings' lock it
  holds. It ends none of the person's sign-in links, as binding a role to someone who has not joined
  does (D-47): the invitation's link is made in the same decision.
  """
  @spec bind_member(Scope.t(), Person.t()) :: :ok
  def bind_member(scope, %Person{} = person) do
    case Authority.bind_member(person) do
      :held ->
        :ok

      {:bound, binding} ->
        _ =
          Audit.allowed!(scope, "role_binding.bind",
            subject_id: person.id,
            details: %{
              "binding_id" => binding.id,
              "role" => Authority.member_role(),
              "invitation" => true
            }
          )

        :ok
    end
  end

  # D-80: a name given at invitation is the person's, an invitation again included; none, or an
  # empty field, leaves theirs as it is.
  defp named(person, name) do
    if is_nil(name) or (is_binary(name) and String.trim(name) == ""),
      do: {:ok, person},
      else: Repo.update(Person.name_changeset(person, %{name: name}))
  end

  # D-80: an invitation that hands its link to nobody makes no link, so no live token waits unsent.
  # It still ends the earlier ones, as every invitation does (#446).
  defp invitation("none", email, _magic_link_url_fun) do
    with {:ok, person} <- fetch_or_register_person(email),
         false <- Person.disabled?(person) do
      :ok = end_links(person)
      {:ok, person, nil}
    else
      true -> {:error, :disabled}
      {:error, _changeset} = error -> error
    end
  end

  # D-163: a mailed invitation is an invitation link; one handed to the inviter is a sign-in link.
  defp invitation("mail", email, magic_link_url_fun) do
    with {:ok, person, token} <- invite_person_by_mail(email, nil),
         do: {:ok, person, magic_link_url_fun.(token)}
  end

  defp invitation("link", email, magic_link_url_fun) do
    with {:ok, person, token} <- invite_person(email),
         do: {:ok, person, magic_link_url_fun.(token)}
  end

  defp deliver_invitation("link", person, url, _inviter), do: {:ok, person, {:link, url}}
  defp deliver_invitation("none", person, _url, _inviter), do: {:ok, person, :none}

  # A relay that refuses leaves the person, who can be invited again.
  defp deliver_invitation("mail", person, url, inviter) do
    with {:ok, person} <-
           person |> PersonNotifier.deliver_invitation(url, inviter) |> mailed(person),
         do: {:ok, person, :mailed}
  end

  # D-122: the invitation names the person who invited, not an agent or a pipeline.
  defp inviter(%Scope{person: %Person{} = person}), do: person
  defp inviter(_scope), do: nil

  defp fetch_or_register_person(email) do
    case get_person_by_email(email) do
      %Person{} = person -> {:ok, person}
      nil -> register_person(%{email: email})
    end
  end

  # D-47: a link handed to the inviter carries everything the invitee holds. A refusal here rolls
  # the invitation's token back with the decision.
  defp within_inviter(delivery, _scope, _invitee, _covers) when delivery in ["mail", "none"],
    do: :ok

  defp within_inviter("link", %Scope{person: inviter}, invitee, covers) do
    if covers.(inviter, invitee),
      do: :ok,
      else: {:error, :beyond_inviter, subject_id: invitee.id}
  end

  defp not_joined(email) do
    case get_person_by_email(email) do
      %Person{confirmed_at: %DateTime{}, disabled_at: nil} -> {:error, :joined}
      _ -> :ok
    end
  end

  # D-207: inviting a person an application brought in binds ehos.member and ends the application's
  # link, so it waits until the inviter says they mean it. A disabled person is refused after.
  defp confirmed(_email, true), do: :ok

  defp confirmed(email, _not_confirmed) do
    with %Person{disabled_at: nil} = person <- get_person_by_email(email),
         true <- brought_in_by_application?(person) do
      {:error, :confirmation_required, subject_id: person.id}
    else
      _ -> :ok
    end
  end

  # D-207: someone who may not open the console and holds an application's role, or a link one sent.
  defp brought_in_by_application?(person) do
    not Authority.console?(person) and
      (Authority.application_role?(person) or application_invitation(person) != nil)
  end

  @doc """
  Whether `person` has not joined and holds an invitation link made through an application that no
  later invitation ended, expired or not: whom a people manager can send it again (D-207).
  """
  @spec invited_through_application?(Person.t()) :: boolean()
  def invited_through_application?(%Person{confirmed_at: nil} = person),
    do: application_invitation(person) != nil

  def invited_through_application?(%Person{}), do: false

  # D-163: the application environment of the latest invitation link made through an application
  # that no later invitation ended, expired or not.
  defp application_invitation(%Person{id: person_id, email: email}) do
    Repo.one(
      from t in PersonToken,
        where:
          t.person_id == ^person_id and t.context == "invitation" and t.sent_to == ^email and
            not is_nil(t.application_id) and not is_nil(t.environment_id),
        order_by: [desc: t.inserted_at],
        limit: 1,
        select: {t.application_id, t.environment_id}
    )
  end

  @doc """
  Mails `person`, invited through an application and not joined, that application's invitation link
  again, for a caller who holds `ehos.people.manage` (D-207), and records the decision
  `person.invitation_resend`.

  The new link is made for the application environment of the person's latest invitation link made
  through an application, so it lands where that one did (D-163), and the mail names the
  application, which `application_name` gives from its id. It binds nothing and ends no link: the
  one the application sent still works.

  The link goes to the person only, so without mail the resend is refused (`:mail_required`). It is
  refused for a person who has joined, is disabled, or has no such link
  (`:no_application_invitation`), and, past three an hour for one person, as `:too_many_links`.
  """
  @spec resend_invitation(
          Scope.t() | nil,
          Person.t(),
          (String.t() -> String.t()),
          (Ecto.UUID.t() -> String.t() | nil)
        ) ::
          {:ok, Person.t()}
          | {:error,
             :forbidden
             | :mail_required
             | :disabled
             | :not_found
             | :joined
             | :no_application_invitation
             | :too_many_links
             | :not_mailed}
  def resend_invitation(scope, %Person{} = person, url_fun, application_name)
      when is_function(url_fun, 1) and is_function(application_name, 1) do
    entry = [capability: @manage, subject_id: person.id]

    decided =
      Audit.decide(scope, "person.invitation_resend", entry, fn ->
        # D-47: before the manager's own bindings are read. Shared, as a reset's is: it binds
        # nothing, and is ordered still against a disabling or an enabling.
        :ok = Authority.lock_bindings(:shared)

        with :ok <- authorize_manager(scope),
             :ok <- mail_enabled(),
             {:ok, current} <- enabled_now(person.id),
             :ok <- invited_only(current),
             {:ok, target} <- resendable(current),
             do: resent(current, target)
      end)

    with {:ok, {person, application_id, token}} <- decided do
      person
      |> PersonNotifier.deliver_invitation(
        url_fun.(token),
        nil,
        application_name.(application_id)
      )
      |> mailed(person)
    end
  end

  defp invited_only(%Person{confirmed_at: nil}), do: :ok
  defp invited_only(%Person{}), do: {:error, :joined}

  defp resendable(person) do
    case application_invitation(person) do
      {_application_id, _environment_id} = target -> {:ok, target}
      nil -> {:error, :no_application_invitation}
    end
  end

  # D-207: a resend's limit is its own, apart from a reset's; it ends no link (D-163 point 1).
  defp resent(person, {application_id, environment_id} = target) do
    case link_hit("accounts:invitation_resends:#{person.id}") do
      {:allow, _count} ->
        {:ok, {person, application_id, invitation_token!(person, target)},
         details: %{"application_id" => application_id, "environment_id" => environment_id}}

      {:deny, _retry_after_ms} ->
        {:error, :too_many_links}
    end
  end

  ## Naming

  @doc """
  Changes `person`'s name (D-80), for the person themselves or a caller who holds
  `ehos.people.manage`. A blank name removes it. It is recorded, allowed or refused.
  """
  @spec rename_person(Scope.t() | nil, Person.t(), term()) ::
          {:ok, Person.t()} | {:error, :forbidden | :disabled | Ecto.Changeset.t()}
  def rename_person(scope, %Person{} = person, name) do
    self? = match?(%Scope{person: %Person{id: id}} when id == person.id, scope)

    entry =
      if self?, do: [subject_id: person.id], else: [capability: @manage, subject_id: person.id]

    Audit.decide(scope, "person.rename", entry, fn ->
      with :ok <- may_rename(self?, scope),
           {:ok, renamed} <- rename_current(person.id, name),
           do: {:ok, renamed, []}
    end)
  end

  # A person renames themselves while they are not disabled; anyone else needs to manage people,
  # read under D-47's lock like every other change a manager makes.
  defp may_rename(true = _self?, %Scope{person: person}) do
    if Person.disabled?(lock_person!(person.id)), do: {:error, :disabled}, else: :ok
  end

  defp may_rename(false = _self?, scope) do
    :ok = Authority.lock_bindings(:shared)
    authorize_manager(scope)
  end

  # Read again and locked, as the caller's copy can be older than another change to the person.
  defp rename_current(person_id, name),
    do: person_id |> lock_person!() |> Person.name_changeset(%{name: name}) |> Repo.update()

  ## Disabling

  @doc """
  Disables a person, for a caller who holds `ehos.people.manage` (D-31).

  A disabled person keeps their row, their principal (D-37) and their bindings, and cannot sign in:
  every token they hold is deleted, and returned so the caller can disconnect their live sessions.
  Nobody can disable themselves, and the last person who administers the whole platform cannot be
  disabled, because then nobody could bind anything.
  """
  @spec disable_person(Scope.t() | nil, Person.t()) ::
          {:ok, {Person.t(), [PersonToken.t()]}}
          | {:error, :forbidden | :self | :last_administrator}
  def disable_person(scope, %Person{} = person) do
    entry = [capability: @manage, subject_id: person.id]

    Audit.decide(scope, "person.disable", entry, fn ->
      # D-47: before the disabler's own bindings are read.
      :ok = Authority.lock_bindings()

      with :ok <- authorize_manager(scope),
           :ok <- not_self(scope, person),
           {:ok, disabled, already?} <- disable_locked(person.id) do
        # Disabling someone already disabled changes nothing, and the row says so.
        {:ok, disabled, details: %{"already_disabled" => already?}}
      end
    end)
  end

  # Whether someone else still administers the platform, and the change, happen under the lock the
  # caller holds.
  defp disable_locked(person_id) do
    person = Repo.get!(Person, person_id)

    cond do
      Person.disabled?(person) ->
        {:ok, {person, []}, true}

      last_platform_administrator?(person) ->
        {:error, :last_administrator}

      true ->
        with {:ok, disabled} <-
               person
               |> Person.disabled_changeset(DateTime.utc_now(:second))
               |> update_and_expire_tokens(),
             do: {:ok, disabled, false}
    end
  end

  @doc """
  Re-enables a disabled person, for a caller who holds `ehos.people.manage`. They sign in again as
  anyone does, with a new link, and hold the bindings they held before.

  Every token they hold is deleted. Disabling deleted them all, but a link asked for or an
  invitation made while the disabling was in progress can have committed after it, and would sign
  them in once they are re-enabled; while they are disabled, none is accepted. Enabling someone
  who is not disabled changes nothing, and the row says so.
  """
  @spec enable_person(Scope.t() | nil, Person.t()) :: {:ok, Person.t()} | {:error, :forbidden}
  def enable_person(scope, %Person{} = person) do
    Audit.decide(scope, "person.enable", [capability: @manage, subject_id: person.id], fn ->
      # D-47: re-enabling gives back every binding the person holds, so it is a change to who holds
      # what, taken under the lock before the enabler's own authority is read.
      :ok = Authority.lock_bindings()

      with :ok <- authorize_manager(scope),
           {:ok, enabled, already?} <- enable_current(person.id) do
        {:ok, enabled, details: %{"already_enabled" => already?}}
      end
    end)
  end

  # Read again and locked, as the caller's copy can be older than a re-enabling that came first,
  # and another can be under way.
  defp enable_current(person_id) do
    person = lock_person!(person_id)

    if Person.disabled?(person) do
      with {:ok, {enabled, _expired}} <-
             person |> Person.disabled_changeset(nil) |> update_and_expire_tokens(),
           do: {:ok, enabled, false}
    else
      {:ok, person, true}
    end
  end

  defp not_self(%Scope{person: %Person{id: id}}, %Person{id: id}), do: {:error, :self}
  defp not_self(_scope, _person), do: :ok

  defp authorize_manager(scope), do: if(manager?(scope), do: :ok, else: {:error, :forbidden})

  defp manager?(scope), do: Authority.allowed?(scope && scope.person, @manage, :platform)

  ## Settings

  @doc """
  Checks whether the person is in sudo mode.

  The person is in sudo mode when the last authentication was done no further
  than 20 minutes ago. The limit can be given as second argument in minutes.
  """
  @spec sudo_mode?(Person.t() | nil, integer()) :: boolean()
  def sudo_mode?(person, minutes \\ -20)

  def sudo_mode?(%Person{authenticated_at: ts}, minutes) when is_struct(ts, DateTime) do
    DateTime.after?(ts, Ehos.Clock.current().utc_now() |> DateTime.add(minutes, :minute))
  end

  def sudo_mode?(_person, _minutes), do: false

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the person email.

  See `Ehos.Accounts.Person.email_changeset/3` for a list of supported options.

  ## Examples

      iex> change_person_email(person)
      %Ecto.Changeset{data: %Person{}}

  """
  @spec change_person_email(Person.t(), map(), keyword()) :: Ecto.Changeset.t()
  def change_person_email(person, attrs \\ %{}, opts \\ []) do
    Person.email_changeset(person, attrs, opts)
  end

  @doc """
  Asks to change the scope's person's email address to the one in `attrs` (D-257): a link is mailed
  to the old address and a link to the new one, and the address changes only once both are
  submitted, through `confirm_email_change/2`, or the new one and a people manager's code, through
  `confirm_email_change_with_code/3`. `url_fun` turns a link's token into the link. A request
  replaces the change the person asked for before, whose links end, with any code a people manager
  gave for it.

  The request is recorded, allowed or refused (D-46). Neither row keeps the address asked for,
  which is not the person's until both mailboxes confirm it. The links are mailed once the request
  has committed; a relay that refuses either returns `{:error, :not_mailed}`, and the person can
  ask again. A disabled person is refused as `:disabled`. Past three requests an hour for one
  person, it is refused as `:too_many_links`. A refusal is a row within the bound of
  `Ehos.Audit.recordable_refusal?/3`.
  """
  @spec request_email_change(Scope.t(), map(), (String.t() -> String.t())) ::
          {:ok, Person.t()}
          | {:error, :not_mailed | :too_many_links | :disabled | Ecto.Changeset.t()}
  def request_email_change(
        %Scope{person: %Person{} = person} = scope,
        attrs,
        update_email_url_fun
      )
      when is_function(update_email_url_fun, 1) do
    decided =
      Audit.decide(
        scope,
        "person.email_change_request",
        [subject_id: person.id],
        fn ->
          # Locked, so two requests at once leave one change, and read again, as the scope's copy
          # may hold an address changed since in another tab. A request sent from a page open
          # while the person was disabled leaves no change behind the disabling.
          with {:ok, current} <- enabled_locked(person.id),
               {:ok, changed} <-
                 current |> change_person_email(attrs) |> Ecto.Changeset.apply_action(:insert),
               :ok <- email_change_hit(current) do
            {:ok, {current, changed, replace_email_change!(current, changed.email)}, []}
          end
        end,
        # The person can repeat a refusal at will, past the limit as with an invalid address.
        bounded: true
      )

    with {:ok, {person, changed, tokens}} <- decided do
      # The old mailbox first: whoever owns it learns of the request even when the new one is
      # refused.
      old =
        PersonNotifier.deliver_email_change_to_old_address(
          person,
          changed.email,
          update_email_url_fun.(tokens.old)
        )

      new =
        PersonNotifier.deliver_update_email_instructions(
          changed,
          update_email_url_fun.(tokens.new)
        )

      mailed(both_mailed(old, new), person)
    end
  end

  # D-163: each request mails the present address, so its owner is not flooded, and the relay
  # is not used as a mailer, by whoever holds the session.
  defp email_change_hit(person) do
    case link_hit("accounts:email_change_requests:#{person.id}") do
      {:allow, _count} -> :ok
      {:deny, _retry_after_ms} -> {:error, :too_many_links}
    end
  end

  defp both_mailed({:ok, _old} = mailed, {:ok, _new}), do: mailed
  defp both_mailed({:error, _reason} = refused, _new), do: refused
  defp both_mailed(_old, refused), do: refused

  # Under the person's lock.
  defp replace_email_change!(person, new_email) do
    Repo.delete_all(from c in EmailChange, where: c.person_id == ^person.id)
    # A code was given for the change the person had then.
    end_mailbox_codes!(person, :email_change)
    {change, tokens} = EmailChange.build(person, new_email, Ehos.Clock.current().utc_now())
    Repo.insert!(change)
    tokens
  end

  @doc """
  The change of address that waits for the scope's person's mailboxes, or `nil`: none, or one older
  than `PersonToken.change_email_validity_in_days/0`, or asked from an address they no longer have.
  """
  @spec email_change(Scope.t()) :: EmailChange.shown() | nil
  def email_change(%Scope{person: %Person{} = person}) do
    # Read again: the scope's copy may hold an address changed since in another tab.
    case person.id |> get_person!() |> pending_change() do
      %EmailChange{} = change -> EmailChange.shown(change)
      nil -> nil
    end
  end

  @doc """
  The change of address a link `token` was mailed for, and the mailbox it was mailed to, for the
  page that asks the scope's person to confirm it. Reading it changes and records nothing.
  """
  @spec email_change_link(Scope.t(), term()) ::
          {:ok, {EmailChange.shown(), :old | :new}} | {:error, :invalid_link}
  def email_change_link(%Scope{person: %Person{} = person}, token) do
    with {:ok, change, mailbox} <- change_by_link(get_person!(person.id), token),
         do: {:ok, {EmailChange.shown(change), mailbox}}
  end

  @doc """
  Confirms, for the scope's person, the side of their change of address whose link `token` is
  (D-257). The address changes when the other side has confirmed it too: the change ends, and so
  does every sign-in, invitation and reset link mailed to the old address (D-163). Until then the
  answer is `{:waiting, change}`.

  Each confirmation is recorded as `person.email_change_confirm`, with the mailbox it came from,
  and the change itself as `person.email_change`; neither keeps an address or a link. A link that is
  not one, has expired, is another person's or was replaced is refused as `:invalid_link`, and an
  address someone has taken since as invalid. A refusal is a row within the bound of
  `Ehos.Audit.recordable_refusal?/3`.
  """
  @spec confirm_email_change(Scope.t(), term()) ::
          {:ok, {:waiting, EmailChange.shown()} | {:changed, Person.t()}}
          | {:error, :invalid_link | Ecto.Changeset.t()}
  def confirm_email_change(%Scope{person: %Person{} = person} = scope, token) do
    Audit.decide(
      scope,
      "person.email_change_confirm",
      [subject_id: person.id],
      fn ->
        current = lock_person!(person.id)

        with {:ok, change, mailbox} <- change_by_link(current, token),
             do: confirm_side(scope, current, change, mailbox, "#{mailbox}_mailbox")
      end,
      # The person can submit a link that no longer works again and again.
      bounded: true
    )
  end

  @doc """
  Confirms the old mailbox's side of the scope's person's change of address `change_id`, the `id`
  of `email_change/1`, with `code`, which a people manager gave them through `give_mailbox_code/3`
  once that mailbox was lost (D-257). The code is used up; the address changes as
  `confirm_email_change/2` says, once the new mailbox has confirmed it too.

  The code confirms only the change the person saw: one asked for since, perhaps by someone else
  who knows the password, is not it. It is recorded as `person.email_change_confirm` by `code`,
  never with the code. A code that is not one, was used, has expired or is another person's is
  refused as `:invalid_code`. When `change_id` is not the change that waits, or its old side is
  confirmed already, `:no_change` keeps the code. A person who became an administrator of the
  platform after a people manager who is not one gave the code is refused as
  `:platform_administrator`, and the code is kept. A refusal is a row within the bound of
  `Ehos.Audit.recordable_refusal?/3`, as the person can repeat it at will.
  """
  @spec confirm_email_change_with_code(Scope.t(), term(), term()) ::
          {:ok, {:waiting, EmailChange.shown()} | {:changed, Person.t()}}
          | {:error, :invalid_code | :no_change | :platform_administrator | Ecto.Changeset.t()}
  def confirm_email_change_with_code(
        %Scope{person: %Person{} = person} = scope,
        change_id,
        code
      ) do
    Audit.decide(
      scope,
      "person.email_change_confirm",
      [subject_id: person.id],
      fn ->
        current = lock_person!(person.id)

        with {:ok, change} <- waiting_change(current, change_id),
             :ok <- use_mailbox_code(current, :email_change, code),
             do: confirm_side(scope, current, change, :old, "code")
      end,
      bounded: true
    )
  end

  defp waiting_change(person, change_id) do
    case pending_change(person) do
      %EmailChange{id: ^change_id, old_confirmed_at: nil} = change -> {:ok, change}
      _other -> {:error, :no_change}
    end
  end

  defp change_by_link(person, token) do
    with {:ok, hash} <- link_hash(token),
         %EmailChange{} = change <- pending_change(person),
         mailbox when mailbox in [:old, :new] <- EmailChange.mailbox(change, hash) do
      {:ok, change, mailbox}
    else
      _not_a_link -> {:error, :invalid_link}
    end
  end

  defp link_hash(token) when is_binary(token), do: EmailChange.hash(token)
  defp link_hash(_not_a_string), do: :error

  defp pending_change(person) do
    since =
      DateTime.add(
        Ehos.Clock.current().utc_now(),
        -PersonToken.change_email_validity_in_days(),
        :day
      )

    Repo.one(
      from c in EmailChange,
        where: c.person_id == ^person.id and c.old_email == ^person.email,
        where: c.inserted_at > ^since
    )
  end

  defp confirm_side(scope, person, change, mailbox, by) do
    field = if mailbox == :old, do: :old_confirmed_at, else: :new_confirmed_at
    now = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)

    change =
      change
      |> Ecto.Changeset.change(%{field => Map.fetch!(change, field) || now})
      |> Repo.update!()

    if EmailChange.confirmed?(change),
      do: change_email(scope, person, change, by),
      else: {:ok, {:waiting, EmailChange.shown(change)}, details: %{"by" => by}}
  end

  defp change_email(scope, person, change, by) do
    with {:ok, changed} <- Repo.update(Person.email_changeset(person, %{email: change.new_email})) do
      Repo.delete!(change)
      end_mailbox_codes!(person, :email_change)

      # D-163: a link mailed to the old address ends too, so that one cannot work again if the
      # address is changed back.
      Repo.delete_all(
        from(t in PersonToken,
          where: t.person_id == ^person.id and t.context in ["login", "invitation", "reset"]
        )
      )

      _row = Audit.allowed!(scope, "person.email_change", subject_id: person.id)
      {:ok, {:changed, changed}, details: %{"by" => by}}
    end
  end

  @doc """
  Gives `person` a code that stands in for their mailbox once, for `purpose` (D-257): the old
  address of a change of email address that they lost, or, where the installation sends no mail,
  the mailbox before their first second factor. The caller holds `ehos.people.manage`, and
  reads the code to the person; EHOS keeps only its hash. It works for
  `MailboxCode.validity_in_minutes/0`, and ends the person's earlier code for the same purpose.

  Nobody gives a code to themselves (`:self`): it would let a stolen password of a people manager
  move their own mailbox. Only another administrator of the platform gives one to an administrator
  of the platform (`:platform_administrator`). A disabled person gets none, and a code for a change of
  address needs mail, which the new address must still confirm (`:mail_required`), and a change
  that waits for its old mailbox (`:no_change`). A code before a second factor is for a person who
  has none yet (`:has_second_factor`), where the installation sends no mail (`:mail_enabled`). It
  is recorded with its purpose, never the code.
  """
  @spec give_mailbox_code(Scope.t() | nil, Person.t(), MailboxCode.purpose()) ::
          {:ok, {String.t(), DateTime.t()}}
          | {:error,
             :forbidden
             | :self
             | :platform_administrator
             | :disabled
             | :not_found
             | :mail_required
             | :no_change
             | :has_second_factor
             | :mail_enabled}
  def give_mailbox_code(scope, %Person{} = person, purpose) do
    entry = [
      capability: @manage,
      subject_id: person.id,
      details: %{"purpose" => Atom.to_string(purpose)}
    ]

    Audit.decide(scope, "person.mailbox_code", entry, fn ->
      # D-47: before the manager's own bindings are read; shared, as it binds nothing.
      :ok = Authority.lock_bindings(:shared)

      with :ok <- authorize_manager(scope),
           :ok <- not_self(scope, person),
           :ok <- mail_for(purpose),
           {:ok, current} <- enabled_now_locked(person.id),
           :ok <- may_stand_in_for(scope, current),
           :ok <- code_needed(current, purpose),
           do: {:ok, mailbox_code!(scope, current, purpose), []}
    end)
  end

  @doc """
  What a people manager may give a code from `give_mailbox_code/3` for, through the people page and
  the API: a change of email address, and the mailbox before a first second factor.
  """
  @spec mailbox_code_purposes() :: [MailboxCode.purpose()]
  def mailbox_code_purposes, do: MailboxCode.purposes()

  # A change of address still needs the new mailbox. A code before a first second factor stands in
  # for the mailbox only where no mail can reach it (D-257): with mail, the page mails a link.
  defp mail_for(:email_change), do: mail_enabled()

  defp mail_for(:second_factor),
    do: if(Ehos.Mailer.enabled?(), do: {:error, :mail_enabled}, else: :ok)

  # Locked, so that two codes given at once leave one.
  defp enabled_now_locked(person_id) do
    case lock_person(person_id) do
      %Person{disabled_at: nil} = person -> {:ok, person}
      %Person{} -> {:error, :disabled}
      nil -> {:error, :not_found}
    end
  end

  # A code for a change of address confirms only a change that waits, and a new request ends it:
  # one given before the person asks would never work.
  defp code_needed(person, :email_change) do
    case pending_change(person) do
      %EmailChange{old_confirmed_at: nil} -> :ok
      _none_or_confirmed -> {:error, :no_change}
    end
  end

  # D-257: only the first factor needs the mailbox.
  defp code_needed(person, :second_factor) do
    if SecondFactor.has_second_factor?(person),
      do: {:error, :has_second_factor},
      else: :ok
  end

  # D-257: the codes of an administrator of the platform come from another one only.
  defp may_stand_in_for(scope, person) do
    if platform_administrator?(person.id) and
         not platform_administrator?(Scope.principal(scope).id),
       do: {:error, :platform_administrator},
       else: :ok
  end

  defp platform_administrator?(principal_id),
    do:
      Repo.exists?(
        from b in Authority.platform_administrators(), where: b.principal_id == ^principal_id
      )

  defp mailbox_code!(scope, person, purpose) do
    end_mailbox_codes!(person, purpose)

    {code, row} =
      MailboxCode.build(
        person,
        purpose,
        Scope.principal(scope).id,
        Ehos.Clock.current().utc_now()
      )

    row = Repo.insert!(row)
    {code, row.expires_at}
  end

  defp end_mailbox_codes!(person, purpose) do
    Repo.delete_all(
      from c in MailboxCode,
        where: c.person_id == ^person.id and c.purpose == ^purpose and is_nil(c.used_at)
    )
  end

  # The update decides, so a code is used once however many nodes are asked at once.
  defp use_mailbox_code(person, purpose, typed) do
    now = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)

    with {:ok, hash} <- MailboxCode.typed_hash(typed),
         {1, [given_by_id]} <-
           Repo.update_all(
             from(c in MailboxCode,
               where: c.person_id == ^person.id and c.purpose == ^purpose,
               where: c.code_hash == ^hash and is_nil(c.used_at) and c.expires_at > ^now,
               select: c.given_by_id
             ),
             set: [used_at: now]
           ),
         :ok <- given_by_may_stand_in(given_by_id, person) do
      :ok
    else
      {:error, :platform_administrator} = refused -> refused
      _not_used -> {:error, :invalid_code}
    end
  end

  # D-257 holds when the code is used too: a person who became an administrator of the platform
  # after the code was given uses only one that another administrator gave. The refusal rolls the
  # use back with the decision. A code that names nobody comes from the release command, which the
  # installation administrator runs on the server.
  defp given_by_may_stand_in(nil, _person), do: :ok

  defp given_by_may_stand_in(given_by_id, person) do
    if platform_administrator?(person.id) and not platform_administrator?(given_by_id),
      do: {:error, :platform_administrator},
      else: :ok
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the person's password, as a reset link or an
  invitation sets it.

  See `Ehos.Accounts.Person.password_changeset/3` for a list of supported options.

  ## Examples

      iex> change_person_password(person)
      %Ecto.Changeset{data: %Person{}}

  """
  @spec change_person_password(Person.t(), map(), keyword()) :: Ecto.Changeset.t()
  def change_person_password(person, attrs \\ %{}, opts \\ []) do
    Person.password_changeset(person, attrs, opts)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for a change of the person's own password in the settings, which
  asks for the current password when they have one, as `update_person_password/3` does.

  See `Ehos.Accounts.Person.own_password_changeset/3` for a list of supported options.
  """
  @spec change_own_password(Person.t(), map(), keyword()) :: Ecto.Changeset.t()
  def change_own_password(person, attrs \\ %{}, opts \\ []) do
    Person.own_password_changeset(person, attrs, opts)
  end

  @doc "Whether `person` has a password, which a change of it in the settings asks for."
  @spec password?(Person.t()) :: boolean()
  def password?(%Person{hashed_password: hashed}), do: not is_nil(hashed)

  @doc """
  Changes the scope's person's password, and deletes every token they hold.

  A person who has a password gives it as `current_password`; one who has none sets a first one
  without it. A wrong current password is refused as `:invalid_credentials`, and counted with the
  wrong passwords for the person's address and for `client:`, the address the request came from,
  as `log_in_by_password/3` counts them: past that limit it is refused as
  `{:too_many_attempts, retry_after_ms}` before it is checked, and a correct one takes its attempt
  back. The password is checked again under the person's lock, so one set meanwhile refuses the
  change. Each refusal is recorded within a bound for the person (D-46, D-169). After the change,
  EHOS mails the person a notice where the installation sends mail.

  Returns the updated person with the tokens deleted, so the caller can disconnect their live
  sessions. It is recorded, allowed or refused (D-46).

  With `session: token`, the token of the live session the change is made in, the change also
  reissues that session (D-257): the new session keeps the time of the old one's sign-in and its
  factors, so it is no new sign-in, and its token is returned third. Only what it signs in to
  through EHOS starts again, as the change ends all of it. A session that is not the person's, or
  is no longer live, refuses the change as `:signed_out`.

  ## Examples

      iex> update_person_password(scope, %{current_password: ..., password: ...})
      {:ok, {%Person{}, [...]}}

      iex> update_person_password(scope, %{current_password: ..., password: ...}, session: token)
      {:ok, {%Person{}, [...], token}}

      iex> update_person_password(scope, %{current_password: "wrong", password: ...})
      {:error, :invalid_credentials}

      iex> update_person_password(scope, %{password: "too short"})
      {:error, %Ecto.Changeset{}}

  """
  @spec update_person_password(Scope.t(), map(), keyword()) ::
          {:ok, {Person.t(), [PersonToken.t()]}}
          | {:ok, {Person.t(), [PersonToken.t()], binary()}}
          | {:error,
             :disabled
             | :signed_out
             | :invalid_credentials
             | {:too_many_attempts, non_neg_integer()}
             | Ecto.Changeset.t()}
  def update_person_password(%Scope{person: %Person{} = person} = scope, attrs, opts \\ []) do
    # Validated, checked and hashed before the transaction, so no lock waits on bcrypt; hashed
    # only after the limit and the check, so a refused attempt costs no hash.
    checked =
      person
      |> Person.own_password_changeset(attrs, hash_password: false)
      |> current_password_checked(person.id, Keyword.get(opts, :client))

    new_hash = new_password_hash(person, attrs, checked)
    session = Keyword.fetch(opts, :session)

    Audit.decide(
      scope,
      "person.password_change",
      [subject_id: person.id],
      fn ->
        with {:ok, hashed} <- new_hash,
             {:ok, checked_hash} <- checked,
             {:ok, current} <- enabled_locked(person.id),
             :ok <- password_unchanged(current, checked_hash),
             {:ok, live} <- session_to_reissue(session, person),
             {:ok, changed} <-
               current
               |> Ecto.Changeset.change(hashed_password: hashed)
               |> update_and_expire_tokens(),
             {:ok, result} <- reissued(changed, live) do
          {:ok, result, []}
        end
      end,
      # #2965: a person who holds a session can repeat a wrong current password at will.
      bounded: true
    )
    |> password_told(person.id)
  end

  # #2965: the hash the current password was checked against, read fresh, since the scope's copy
  # of the person is from before the request: `nil` for a person who has no password. A form the
  # changeset refuses counts no attempt.
  defp current_password_checked(%Ecto.Changeset{valid?: false} = changeset, _person_id, _client),
    do: Ecto.Changeset.apply_action(changeset, :update)

  defp current_password_checked(changeset, person_id, client) do
    person = Repo.get!(Person, person_id)
    given = Ecto.Changeset.get_change(changeset, :current_password)
    current_password_attempt(person, given, client)
  end

  defp current_password_attempt(%Person{hashed_password: nil}, _given, _client), do: {:ok, nil}

  # Counted as a password at the log-in page is, against the person's address and the client, so
  # a session gets no more guesses than the log-in page gives.
  defp current_password_attempt(person, given, client) do
    keys = password_attempt_keys(person.email, client)

    case Enum.find_value(keys, &refused_attempt/1) do
      nil -> current_password_given(person, given, keys)
      {retry_after_ms, _key} -> {:error, {:too_many_attempts, retry_after_ms}}
    end
  end

  defp current_password_given(person, given, keys) do
    if is_binary(given) and Person.valid_password?(person, given),
      do: given_back({:ok, person.hashed_password}, keys),
      else: {:error, :invalid_credentials}
  end

  # The hash checks the new password's length in bytes too, which the form's validation leaves
  # out, so its changeset can still refuse.
  defp new_password_hash(person, attrs, {:ok, _checked}) do
    with {:ok, %Person{hashed_password: hashed}} <-
           person |> Person.own_password_changeset(attrs) |> Ecto.Changeset.apply_action(:update),
         do: {:ok, hashed}
  end

  defp new_password_hash(_person, _attrs, refused), do: refused

  # Under the person's lock, which every change of password takes: the password the current one
  # was checked against is still theirs, or none still is.
  defp password_unchanged(%Person{hashed_password: checked}, checked), do: :ok
  defp password_unchanged(_current, _checked), do: {:error, :invalid_credentials}

  # Read before the change ends it, under the person's lock, which a sign-out does not take: a
  # session signed out before this read is not found, and one signed out after it is checked
  # again by reissued/2.
  defp session_to_reissue(:error, _person), do: {:ok, nil}

  defp session_to_reissue({:ok, token}, %Person{id: person_id}) when is_binary(token) do
    case live_session(token) do
      {%Person{id: ^person_id}, row} -> {:ok, row}
      _other -> {:error, :signed_out}
    end
  end

  defp session_to_reissue({:ok, _none}, _person), do: {:error, :signed_out}

  defp reissued(changed, nil), do: {:ok, changed}

  # Only a session this change ended is reissued: one a sign-out deleted between the read above
  # and the change's own delete is not among the rows that delete returned, and the change is
  # refused, so a session signed out meanwhile does not come back.
  defp reissued({person, expired}, %PersonToken{id: id} = live) do
    if Enum.any?(expired, &(&1.id == id)) do
      {token, row} = PersonToken.build_reissued_token(live, PersonToken.new_sign_in_sid())
      Repo.insert!(row)
      {:ok, {person, expired, token}}
    else
      {:error, :signed_out}
    end
  end

  # The scope's copy of the person is from before the request, so their row is read again, locked
  # against a disabling that would otherwise race the change, and the change is made to it.
  defp enabled_locked(person_id) do
    person = lock_person!(person_id)
    if Person.disabled?(person), do: {:error, :disabled}, else: {:ok, person}
  end

  defp lock_person!(person_id), do: person_id |> lock_person_query() |> Repo.one!()

  @doc """
  The person `id`, their row locked against every update, a disabling's included, until the
  transaction ends: for another context's decision that must see the person as they stay, such as
  a start of a GitHub account's link (D-222). Call it inside a transaction.
  """
  @spec locked_person!(Ecto.UUID.t()) :: Person.t()
  def locked_person!(id), do: lock_person!(id)

  defp lock_person(person_id), do: person_id |> lock_person_query() |> Repo.one()

  # Conflicts with every update of the row, a disabling's, an enabling's and an email change's,
  # but not with the key share that inserting a token takes, which the login page does.
  defp lock_person_query(person_id),
    do: from(p in Person, where: p.id == ^person_id, lock: "FOR NO KEY UPDATE")

  ## Second factor

  @doc "Whether `person` has a second factor, which every new sign-in then asks for (D-257)."
  @spec second_factor?(Person.t()) :: boolean()
  def second_factor?(%Person{} = person), do: SecondFactor.has_second_factor?(person)

  @doc """
  Writes an error to the server's log when the key of second factors in use cannot read the
  secret of a phone in the database (D-257), as after a restore without its key, with how many.
  EHOS accepts no code from such a phone, and adds no phone while the phone added last is one. It
  writes nothing when every phone reads.
  """
  @spec log_second_factor_key() :: :ok
  def log_second_factor_key do
    SecondFactor.unread_phones()
    |> log_unread_phones()
  end

  defp log_unread_phones(%{unread: 0}), do: :ok

  defp log_unread_phones(%{unread: unread, phones: phones}) do
    Logger.error(
      "The key of second factors does not read #{unread} of the #{phones} phones in the " <>
        "database. EHOS accepts no code from those phones until it runs with their key again: " <>
        "see \"Back up the key of second factors\" in docs/INSTALLING.md."
    )
  end

  @doc """
  Whether the key of second factors in use reads the secret of the phone added last (D-257), for
  the release command made for `ehosctl`: `:ok`, `:wrong_key`, or `:none` when nobody has a phone.
  It answers also where no server runs, as in `bin/ehos eval`, and raises when the key is missing
  or is not one.
  """
  @spec check_second_factor_key() :: :ok | :wrong_key | :none
  def check_second_factor_key, do: Vault.while_started(&SecondFactor.key_check/0)

  @doc """
  What follows a correct password of `person` (D-257): `:session`, a session at once;
  `:second_factor`, the question for their code; or `:mailbox_code`, the question for a people
  manager's code and a new password, after someone else removed their factors where the
  installation sends no mail. With mail, such a person sets a new password with a reset link: the
  password is refused as `:new_password_required`, and the refusal is recorded.
  """
  @spec after_password(Person.t()) ::
          :session | :second_factor | :mailbox_code | {:error, :new_password_required}
  def after_password(%Person{new_password_required_at: nil} = person),
    do: if(SecondFactor.has_second_factor?(person), do: :second_factor, else: :session)

  def after_password(%Person{} = person), do: new_password_asked(person, Ehos.Mailer.enabled?())

  defp new_password_asked(_person, false), do: :mailbox_code

  defp new_password_asked(person, true) do
    _ = record_second_factor_refused(person, nil, "password", :new_password_required)
    {:error, :new_password_required}
  end

  @doc """
  The mark a browser keeps between a correct password and the question for the second factor
  (D-257): who gave the password, when, and a digest of its hash, so that a new password ends the
  mark. It opens nothing: only `sign_in_with_second_factor/3` reads it, for
  #{div(@second_factor_mark_seconds, 60)} minutes. It holds nothing to check a password against.
  """
  @spec second_factor_mark(Person.t()) :: %{String.t() => String.t() | integer()}
  def second_factor_mark(%Person{} = person) do
    %{
      "person" => person.id,
      "at" => DateTime.to_unix(Ehos.Clock.current().utc_now()),
      "password" => password_version(person)
    }
  end

  defp password_version(%Person{hashed_password: hashed}),
    do: :sha256 |> :crypto.hash(hashed || "") |> Base.url_encode64(padding: false)

  @doc """
  What the question after a password asks of the person that `mark` names (D-257). `ask` is
  `:second_factor` for their code, with a new password too when more than
  #{@wrong_codes_for_new_password} wrong codes came after their password since that count last
  started again: with a correct code or a recovery code after a password, or with a new password.
  It is `:mailbox_code` for a people manager's code and a new password, after someone else removed
  their factors where the installation sends no mail. `:expired` for a mark that is too old, of a
  password changed since, of a person disabled since, or of a person whom neither asks now.
  """
  @spec second_factor_question(term()) ::
          {:ok,
           %{person: Person.t(), ask: :second_factor | :mailbox_code, new_password: boolean()}}
          | {:error, :expired}
  def second_factor_question(mark) do
    with {:ok, person} <- marked_person(mark), do: {:ok, question(person)}
  end

  defp question(%Person{new_password_required_at: nil} = person),
    do: %{person: person, ask: :second_factor, new_password: new_password?(person)}

  defp question(person), do: %{person: person, ask: :mailbox_code, new_password: true}

  @doc """
  Signs in the person that `mark` names, from `second_factor_mark/1`, once `typed` is their code
  from an app or a recovery code (D-257): the proof of a sign-in with both factors, for
  `generate_person_session_token/3`.

  When the question asked for a new password too, `new_password` gives it (`"password"` and
  `"password_confirmation"`): EHOS checks it before the code, so a refused password spends no
  code, and sets it with the session's start, ending the person's other sessions, whose tokens it
  returns. Without it, the sign-in is refused as `:new_password_required` and the code is not
  checked.

  A refused code is recorded, never with the code, within a bound; past the limit, the person is
  mailed once in each window.

  After someone else removed the person's factors, where the installation sends no mail, `typed`
  is a people manager's code instead, and `new_password` is required: the code shows that the
  person may set a new password with the old one. EHOS checks the code and does not use it, so the
  same code adds their first factor next. At most #{@mailbox_code_attempts} codes in
  #{div(@password_attempts_window_ms, 60_000)} minutes are checked for one person on each node.
  """
  @spec sign_in_with_second_factor(term(), term(), map() | nil) ::
          {:ok, {Authentication.t(), [PersonToken.t()]}}
          | {:error,
             :expired
             | :new_password_required
             | :changed
             | Ecto.Changeset.t()
             | second_factor_refusal()}
  def sign_in_with_second_factor(mark, typed, new_password) do
    with {:ok, person} <- marked_person(mark), do: answered(person, typed, new_password)
  end

  defp answered(%Person{new_password_required_at: nil} = person, typed, new_password) do
    with {:ok, attrs} <- password_asked(person, new_password),
         {:ok, factors} <- second_factor_given(person, :password, typed, "password") do
      signed_in_with(person, attrs, factors)
    end
  end

  defp answered(person, typed, new_password) do
    with {:ok, attrs} <- new_password_given(new_password),
         {:ok, attrs} <- valid_password(person, attrs),
         :ok <- mailbox_code_shown(person, typed) do
      signed_in_with(person, attrs, Factors.first_only(:password))
    end
  end

  defp new_password_given(%{} = attrs), do: {:ok, attrs}
  defp new_password_given(_none), do: {:error, :new_password_required}

  # Counted before it is checked, as a code from an app is; a correct one is given back.
  defp mailbox_code_shown(person, typed) do
    with {:ok, key} <- mailbox_code_counted(person),
         do: checked_mailbox_code(person, typed, key)
  end

  # One count for a person's codes from a people manager, at a sign-in and on the page of their
  # second factors.
  defp mailbox_code_counted(person) do
    key = "accounts:mailbox_code_attempts:#{person.id}"

    case Ehos.RateLimit.current().hit(
           key,
           @password_attempts_window_ms,
           @mailbox_code_attempts,
           1
         ) do
      {:allow, _count} -> {:ok, key}
      {:deny, retry_after_ms} -> {:error, {:too_many_attempts, retry_after_ms}}
    end
  end

  defp checked_mailbox_code(person, typed, key) do
    case valid_mailbox_code(person, :second_factor, typed) do
      :ok ->
        Ehos.RateLimit.current().give_back(key)

      {:error, reason} ->
        _ = record_second_factor_refused(person, nil, "password", reason)
        {:error, :invalid_code}
    end
  end

  # Checked, not used: the person adds their first factor with the same code.
  defp valid_mailbox_code(person, purpose, typed) do
    now = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)

    with {:ok, hash} <- MailboxCode.typed_hash(typed),
         [given_by_id] <-
           Repo.all(
             from c in MailboxCode,
               where: c.person_id == ^person.id and c.purpose == ^purpose,
               where: c.code_hash == ^hash and is_nil(c.used_at) and c.expires_at > ^now,
               select: c.given_by_id
           ) do
      given_by_may_stand_in(given_by_id, person)
    else
      _none -> {:error, :invalid_mailbox_code}
    end
  end

  defp marked_person(%{"person" => id, "at" => at, "password" => version})
       when is_binary(id) and is_integer(at) and is_binary(version) do
    age = DateTime.to_unix(Ehos.Clock.current().utc_now()) - at

    with true <- age in 0..@second_factor_mark_seconds,
         %Person{disabled_at: nil} = person <- get_person(id),
         true <- password_version(person) == version,
         true <- asked?(person) do
      {:ok, person}
    else
      _expired -> {:error, :expired}
    end
  end

  defp marked_person(_not_a_mark), do: {:error, :expired}

  defp asked?(%Person{new_password_required_at: nil} = person),
    do: SecondFactor.has_second_factor?(person)

  defp asked?(_person), do: not Ehos.Mailer.enabled?()

  defp new_password?(person),
    do: SecondFactor.wrong_codes(person, :password) > @wrong_codes_for_new_password

  defp password_asked(person, new_password) do
    case {new_password?(person), new_password} do
      {false, _any} -> {:ok, nil}
      {true, %{} = attrs} -> valid_password(person, attrs)
      {true, _none} -> {:error, :new_password_required}
    end
  end

  defp signed_in_with(person, nil, factors), do: {:ok, {proof(person, factors), []}}

  defp signed_in_with(person, attrs, factors) do
    hashed = hashed_password(person, attrs)

    Scope.for_person(person)
    |> Audit.decide("person.password_change", [subject_id: person.id], fn ->
      password_set(person, hashed, factors)
    end)
    |> password_told(person.id)
  end

  # Under the person's lock, as a change of password takes it: a password changed since the mark
  # was checked ends the sign-in.
  defp password_set(%Person{id: id, hashed_password: checked}, hashed, factors) do
    case lock_person(id) do
      %Person{disabled_at: nil, hashed_password: ^checked} = person ->
        person |> Ecto.Changeset.change(hashed_password: hashed) |> password_changed(factors)

      _changed ->
        {:error, :changed}
    end
  end

  defp password_changed(changeset, factors) do
    with {:ok, {person, expired}} <- update_and_expire_tokens(changeset),
         do: {:ok, {proof(person, factors), expired}, details: password_details(factors)}
  end

  # Set at the question after a password: with a second factor, or with a people manager's code
  # after a removal (D-257).
  defp password_details(%Factors{second: nil}), do: %{"mailbox_code" => true}
  defp password_details(%Factors{}), do: %{"second_factor" => true}

  # The factors a sign-in after `first` gives: the first alone for a person who has no second
  # factor, and both once `typed` is accepted for one who has.
  defp factors_given(person, first, typed, method) do
    if SecondFactor.has_second_factor?(person),
      do: second_factor_given(person, first, typed, method),
      else: {:ok, Factors.first_only(first)}
  end

  defp second_factor_given(person, first, typed, method) when typed in [nil, ""] do
    _ = second_factor_refused(person, first, :totp, method, :second_factor_required)
    {:error, :second_factor_required}
  end

  defp second_factor_given(person, first, {:passkey, rp, assertion}, method) do
    person
    |> SecondFactor.check_passkey(first, rp, assertion)
    |> second_factor_answer(person, first, :passkey, method)
  end

  defp second_factor_given(person, first, typed, method) do
    kind = SecondFactor.kind_of(typed)

    person
    |> checked_second_factor(kind, first, typed)
    |> second_factor_answer(person, first, kind, method)
  end

  defp checked_second_factor(person, :totp, first, typed),
    do: SecondFactor.check_app_code(person, first, typed)

  defp checked_second_factor(person, :recovery_code, first, typed),
    do: SecondFactor.check_recovery_code(person, first, typed)

  defp second_factor_answer({:ok, %{answered: id}}, _person, first, kind, _method) do
    at = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)
    {:ok, %Factors{first: first, second: kind, second_at: at, second_id: id}}
  end

  defp second_factor_answer({:error, refusal}, person, first, kind, method) do
    _ = second_factor_refused(person, first, kind, method, refusal)
    {:error, second_factor_refusal(refusal)}
  end

  defp second_factor_refusal({:too_many_attempts, retry_after_ms, _first_or_again}),
    do: {:too_many_attempts, retry_after_ms}

  defp second_factor_refusal(refusal), do: refusal

  # D-257: the mail goes once in each window that refuses, and so does its record.
  defp second_factor_refused(person, first, kind, method, {:too_many_attempts, _ms, :first}) do
    _ = PersonNotifier.deliver_second_factor_limit(person, first)
    record_second_factor_refused(person, kind, method, :too_many_attempts)
  end

  defp second_factor_refused(_person, _first, _kind, _method, {:too_many_attempts, _ms, :again}),
    do: nil

  defp second_factor_refused(person, _first, kind, method, :invalid_code),
    do: record_second_factor_refused(person, kind, method, :invalid_second_factor)

  defp second_factor_refused(person, _first, kind, method, :invalid_passkey),
    do: record_second_factor_refused(person, kind, method, :invalid_second_factor)

  defp second_factor_refused(person, _first, kind, method, :stopped),
    do: record_second_factor_refused(person, kind, method, :second_factor_stopped)

  defp second_factor_refused(person, _first, _kind, method, :second_factor_required),
    do: record_second_factor_refused(person, nil, method, :second_factor_required)

  # A wrong code after a correct first factor is the clearest sign of a stolen password (D-257):
  # recorded with the person, never with the code, at most 60 a minute for one person (D-145).
  defp record_second_factor_refused(person, kind, method, reason) do
    if Audit.recordable?(["accounts:refused_second_factors:#{person.id}"]),
      do:
        Audit.refused(nil, "session.sign_in", reason,
          subject_id: person.id,
          details: refused_details(method, kind)
        )
  end

  defp refused_details(method, nil), do: %{"method" => method}

  defp refused_details(method, kind),
    do: %{"method" => method, "second_factor" => Atom.to_string(kind)}

  # #2818: the only place that makes a proof of a sign-in, so that a proof of a second factor comes
  # only from the check of one.
  defp proof(%Person{} = person, %Factors{} = factors) do
    %Authentication{
      person: person,
      factors: factors,
      at: DateTime.truncate(Ehos.Clock.current().utc_now(), :second)
    }
  end

  ## One's own second factors

  @doc """
  Whether the person `scope` names may change their own second factors now (D-257): they signed in
  within the last #{@own_factors_minutes} minutes, with their second factor if they have one.
  """
  @spec own_second_factors_changeable?(Scope.t()) :: boolean()
  def own_second_factors_changeable?(%Scope{person: %Person{} = person}),
    do: changeable_with?(person, SecondFactor.has_second_factor?(person))

  def own_second_factors_changeable?(_scope), do: false

  defp changeable_with?(person, has_factor),
    do:
      sudo_mode?(person, -@own_factors_minutes) and
        (not has_factor or second_factor_given?(person))

  defp second_factor_given?(%Person{factors: %Factors{second: second}}), do: not is_nil(second)
  defp second_factor_given?(_person), do: false

  @doc """
  The limits the page of one's own second factors tells the person: how long the link it mails
  works, in minutes, how many it mails an hour, how many phones a person may have, and the longest
  name of one.
  """
  @spec own_second_factor_limits() :: %{
          link_minutes: pos_integer(),
          links_an_hour: pos_integer(),
          phones: pos_integer(),
          name_length: pos_integer()
        }
  def own_second_factor_limits,
    do: %{
      link_minutes: PersonToken.magic_link_validity_in_minutes(),
      links_an_hour: @link_requests_an_hour,
      phones: SecondFactor.factors_a_person(),
      name_length: SecondFactor.Factor.name_length()
    }

  @doc """
  The second factors of the person `scope` names, in the order they were added, each with its kind
  and name, never its secret.
  """
  @spec list_own_second_factors(Scope.t()) :: [SecondFactor.Factor.t()]
  def list_own_second_factors(%Scope{person: person}), do: SecondFactor.list_factors(person)

  @doc """
  A new phone for the person `scope` names: its secret, which the caller keeps on the server, and
  the address an app reads from its QR code, named by `issuer` and the person's email address.
  """
  @spec new_phone(Scope.t(), String.t()) :: %{secret: binary(), uri: String.t()}
  def new_phone(%Scope{person: person}, issuer) do
    secret = SecondFactor.new_app_secret()

    %{
      secret: secret,
      uri: NimbleTOTP.otpauth_uri("#{issuer}:#{person.email}", secret, issuer: issuer)
    }
  end

  @doc """
  Mails the person `scope` names a link that shows their mailbox before their first second factor
  (D-257), at `url_fun`'s address for its token, asked for in the session `keep`. It works once,
  only in that session, for `PersonToken.magic_link_validity_in_minutes/0`, and at most
  #{@link_requests_an_hour} an hour. The session is its sign-in (D-64): a reissue of it, or a sign-in
  again by the person over their own session where it opens the console, keeps the link working.
  A new session does not, nor a sign-in again from a session that the requirement of a second
  factor leaves only the page that adds one.

  It refuses with `:sign_in_again` without a recent sign-in or when `keep` is no session of the
  person, with `:has_second_factor` for a person
  who has one, with `:mail_required` where the installation sends no mail, and with
  `:too_many_links` past the limit. A relay that refuses gives `:not_mailed`.
  """
  @spec request_second_factor_link(Scope.t(), binary() | nil, (String.t() -> String.t())) ::
          :ok
          | {:error,
             :sign_in_again | :has_second_factor | :mail_required | :too_many_links | :not_mailed}
  def request_second_factor_link(%Scope{person: person} = scope, keep, url_fun)
      when is_function(url_fun, 1) do
    decided =
      Audit.decide(
        scope,
        "person.second_factor_link",
        [subject_id: person.id],
        fn ->
          with :ok <- changeable(scope),
               :ok <- code_needed(person, :second_factor),
               {:ok, sign_in_sid} <- own_sign_in_sid(person, keep),
               :ok <- mail_enabled(),
               :ok <- second_factor_link_allowed(person) do
            {token, row} = PersonToken.build_second_factor_token(person, sign_in_sid)
            Repo.insert!(row)
            {:ok, token, []}
          end
        end,
        bounded: true
      )

    with {:ok, token} <- decided do
      person |> PersonNotifier.deliver_second_factor_link(url_fun.(token)) |> link_mailed()
    end
  end

  # D-36: the relay refused; the notifier has logged why.
  defp link_mailed({:ok, _email}), do: :ok
  defp link_mailed({:error, _reason}), do: {:error, :not_mailed}

  defp second_factor_link_allowed(person) do
    case link_hit("accounts:second_factor_links:#{person.id}") do
      {:allow, _count} -> :ok
      {:deny, _retry_after_ms} -> {:error, :too_many_links}
    end
  end

  # #2943: the sign-in of the person's session `keep`, which names the session through its
  # reissues and the person's sign-ins again over it.
  defp own_sign_in_sid(person, keep) when is_binary(keep) do
    case Repo.one(
           from t in PersonToken,
             where: t.person_id == ^person.id and t.token == ^keep and t.context == "session",
             where: not is_nil(t.sign_in_sid),
             select: t.sign_in_sid
         ) do
      nil -> {:error, :sign_in_again}
      sign_in_sid -> {:ok, sign_in_sid}
    end
  end

  defp own_sign_in_sid(_person, _none), do: {:error, :sign_in_again}

  @doc """
  Whether `token` is a valid link that shows the mailbox of the person `scope` names, in the
  session `keep` (D-257): `:ok` in the session that asked for it, `{:error, :another_session}` in
  any other, and `{:error, :invalid_link}` for a link that is not theirs, ended or was used. It
  uses nothing: adding the factor uses the link.
  """
  @spec second_factor_link(Scope.t(), binary() | nil, term()) ::
          :ok | {:error, :another_session | :invalid_link}
  def second_factor_link(%Scope{person: person}, keep, token) do
    case second_factor_link_row(person, token) do
      nil -> {:error, :invalid_link}
      row -> asked_in(row, person, keep)
    end
  end

  # A link mailed before links named their session names none, and works nowhere.
  defp asked_in(%PersonToken{sign_in_sid: nil}, _person, _keep), do: {:error, :invalid_link}

  defp asked_in(%PersonToken{sign_in_sid: sign_in_sid}, person, keep) do
    if own_sign_in_sid(person, keep) == {:ok, sign_in_sid},
      do: :ok,
      else: {:error, :another_session}
  end

  defp second_factor_link_row(person, token) do
    case PersonToken.verify_second_factor_token_query(token, person.id) do
      {:ok, query} -> Repo.one(query)
      :error -> nil
    end
  end

  @doc """
  Checks `typed`, a people manager's code that shows the mailbox of the person `scope` names
  before their first second factor (D-257), as the link of `request_second_factor_link/3` does.
  It does not use the code: adding the factor does, with `{:code, typed}`. The codes it checks
  count with those of a sign-in: at most #{@mailbox_code_attempts} in
  #{div(@password_attempts_window_ms, 60_000)} minutes for one person on each node.

  It refuses with `:sign_in_again` without a recent sign-in, with `:has_second_factor` for a person
  who has one, with `:invalid_code` for a code that is not theirs, was used or ended, with
  `:platform_administrator` for an administrator of the platform whose code another person gave,
  and with `{:too_many_attempts, retry_after_ms}` past the limit. The refusals of a code are
  recorded, with the person and never the code.
  """
  @spec check_second_factor_code(Scope.t(), term()) ::
          :ok
          | {:error,
             :sign_in_again
             | :has_second_factor
             | :invalid_code
             | :platform_administrator
             | {:too_many_attempts, non_neg_integer()}}
  def check_second_factor_code(%Scope{person: person} = scope, typed) do
    with :ok <- changeable(scope),
         :ok <- code_needed(person, :second_factor),
         {:ok, key} <- mailbox_code_counted(person) do
      scope |> own_mailbox_code(typed, key) |> code_refusal_recorded(scope)
    end
  end

  defp own_mailbox_code(%Scope{person: person}, typed, key) do
    case valid_mailbox_code(person, :second_factor, typed) do
      :ok -> Ehos.RateLimit.current().give_back(key)
      {:error, :platform_administrator} = refused -> refused
      {:error, :invalid_mailbox_code} -> {:error, :invalid_code}
    end
  end

  # As a wrong code at the sign-in is, and as the code typed when the factor is added was: the
  # person is the subject, never the code.
  defp code_refusal_recorded(:ok, _scope), do: :ok

  defp code_refusal_recorded({:error, reason} = refused, %Scope{person: person} = scope) do
    action = "person.second_factor_add"

    _recorded =
      Audit.recordable_refusal?(scope, action, :decision) and
        Audit.refused(scope, action, reason, subject_id: person.id)

    refused
  end

  @doc """
  Adds a phone for the person `scope` names (D-257): named `name`, once `code` shows that it makes
  the codes of `secret`, which `new_phone/2` made. A first phone also needs the person's mailbox,
  `mailbox`: `{:link, token}` for a link from `request_second_factor_link/3`, asked for in the
  session `keep`, which this uses, or
  `{:code, typed}` for a people manager's code, which this uses. It does not count the code: the
  caller checks it first with `check_second_factor_code/2`, which counts it. A session signed in
  with a link does not show the mailbox: someone may have handed that link over. A later phone
  needs none.

  It ends the person's other sessions and their terminals, as a new password does. The session
  `keep` stays, and counts the code just given as its second factor. The answer holds the rows it
  ended, for their pages, and the recovery codes of a first phone, which it shows once. EHOS mails
  the person. Each refusal changes nothing, and is recorded with its reason: `:wrong_key` when the
  installation runs with another key of second factors than its database was written with.
  """
  @spec add_own_phone(
          Scope.t(),
          {binary(), term(), term()},
          {:link, term()} | {:code, term()} | nil,
          String.t()
        ) ::
          {:ok, %{recovery_codes: [String.t()] | nil, ended: [PersonToken.t()]}}
          | {:error,
             :sign_in_again
             | :mailbox_required
             | :invalid_code
             | :too_many_factors
             | :wrong_key
             | :platform_administrator
             | Ecto.Changeset.t()}
  def add_own_phone(%Scope{person: person} = scope, {secret, name, code}, mailbox, keep) do
    decided =
      Audit.decide(
        scope,
        "person.second_factor_add",
        [subject_id: person.id],
        fn ->
          # Under the person's lock, which adding takes too: whether this is the first phone is read
          # once, and no other first phone is added meanwhile.
          has_factor = locked_factors?(person)

          with :ok <- changeable(person, has_factor),
               :ok <- kept_live(person, keep),
               :ok <- mailbox_given(person, has_factor, mailbox, keep),
               {:ok, %{recovery_codes: codes}} <- SecondFactor.add_app(person, name, secret, code) do
            :ok = second_factor_kept(person, keep, :totp)
            end_mailbox_codes!(person, :second_factor)

            {:ok, %{recovery_codes: codes, ended: other_sessions_ended(person, keep)},
             details: %{"second_factor" => "totp"}}
          end
        end,
        bounded: true
      )

    with {:ok, _added} <- decided, do: told(person, :added, decided)
  end

  defp locked_factors?(person) do
    _locked = lock_person!(person.id)
    SecondFactor.has_second_factor?(person)
  end

  # D-257: the first phone needs the mailbox too, so a password alone adds nothing that shuts the
  # owner out.
  # A link asked for in another session is not used, and stays for the session that asked (#2943).
  defp mailbox_given(_person, true, _mailbox, _keep), do: :ok

  defp mailbox_given(person, false, {:link, token}, keep) do
    with %PersonToken{id: id} = row <- second_factor_link_row(person, token),
         :ok <- asked_in(row, person, keep),
         {1, _rows} <- Repo.delete_all(from t in PersonToken, where: t.id == ^id) do
      :ok
    else
      _none -> {:error, :mailbox_required}
    end
  end

  defp mailbox_given(person, false, {:code, typed}, _keep) do
    case use_mailbox_code(person, :second_factor, typed) do
      :ok -> :ok
      {:error, :platform_administrator} = refused -> refused
      {:error, :invalid_code} -> {:error, :mailbox_required}
    end
  end

  defp mailbox_given(_person, false, _none, _keep), do: {:error, :mailbox_required}

  # The code just accepted is the second factor of the session in use, which then changes the
  # factors again without a new sign-in.
  defp second_factor_kept(person, keep, kind) do
    now = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)

    {_count, _rows} =
      Repo.update_all(
        from(t in PersonToken,
          where: t.person_id == ^person.id and t.token == ^keep and t.context == "session"
        ),
        set: [second_factor: kind, second_factor_at: now]
      )

    :ok
  end

  # D-257: each change to one's factors is mailed to the person, naming the change, never a secret;
  # where the installation sends no mail, the console tells them at their next sign-in. The relay's
  # refusal is logged by the notifier, and changes nothing that was decided.
  defp told(person, change, decided) do
    _told =
      if Ehos.Mailer.enabled?(),
        do: PersonNotifier.deliver_second_factor_changed(person, change),
        else: SecondFactor.keep_notice!(person, change)

    decided
  end

  # #2965: each change of a person's password is mailed to them, so that a person whose password
  # someone else set learns of it. Read again, as the change left them. Where the installation
  # sends no mail, nothing tells them: whoever signs in next is whoever set the password. The
  # relay's refusal is logged by the notifier, and changes nothing that was decided.
  defp password_told({:ok, _changed} = decided, person_id) do
    _told =
      if Ehos.Mailer.enabled?(),
        do: person_id |> get_person!() |> PersonNotifier.deliver_password_changed()

    decided
  end

  defp password_told(refused, _person_id), do: refused

  @doc """
  Names the factor `id` of the person `scope` names by `name`. It needs a recent sign-in, as every
  change to one's factors does, and refuses with `:not_found` for a factor that is not theirs, and
  with the changeset for a name that is missing or too long.
  """
  @spec rename_own_second_factor(Scope.t(), term(), term()) ::
          {:ok, SecondFactor.Factor.t()}
          | {:error, :sign_in_again | :not_found | Ecto.Changeset.t()}
  def rename_own_second_factor(%Scope{person: person} = scope, id, name) do
    Audit.decide(
      scope,
      "person.second_factor_rename",
      [subject_id: person.id],
      fn ->
        with :ok <- changeable(scope),
             {:ok, factor} <- SecondFactor.rename_factor(person, id, name),
             do: {:ok, factor, []}
      end,
      bounded: true
    )
  end

  @doc """
  Removes the factor `id` of the person `scope` names. With their last factor, their recovery codes
  end too. It ends the person's other sessions and their terminals, and keeps the session `keep`;
  the answer holds the rows it ended. It refuses with `:not_found` for a factor that is not theirs,
  and with `:second_factor_required` for their last factor once a date for the requirement of a
  second factor is set and the requirement covers them (D-257).
  """
  @spec remove_own_second_factor(Scope.t(), term(), String.t()) ::
          {:ok, %{last: boolean(), kind: SecondFactor.Factor.kind(), ended: [PersonToken.t()]}}
          | {:error, :sign_in_again | :not_found | :second_factor_required}
  def remove_own_second_factor(%Scope{person: person} = scope, id, keep) do
    decided =
      Audit.decide(
        scope,
        "person.second_factor_remove",
        [subject_id: person.id],
        fn ->
          with :ok <- changeable(person, locked_factors?(person)),
               :ok <- kept_live(person, keep),
               {:ok, %{last: last, kind: kind}} <- SecondFactor.remove_factor(person, id),
               :ok <- last_allowed(last, person) do
            {:ok, %{last: last, kind: kind, ended: other_sessions_ended(person, keep)},
             details: %{"second_factor" => Atom.to_string(kind)}}
          end
        end,
        bounded: true
      )

    with {:ok, %{kind: kind}} <- decided, do: told(person, removed(kind), decided)
  end

  @doc """
  10 new recovery codes for the person `scope` names, shown once; the old ones end. It needs a
  second factor (`:no_second_factor`), ends the person's other sessions and their terminals, and
  keeps the session `keep`.
  """
  @spec new_own_recovery_codes(Scope.t(), String.t()) ::
          {:ok, %{recovery_codes: [String.t()], ended: [PersonToken.t()]}}
          | {:error, :sign_in_again | :no_second_factor}
  def new_own_recovery_codes(%Scope{person: person} = scope, keep) do
    decided =
      Audit.decide(
        scope,
        "person.recovery_codes",
        [subject_id: person.id],
        fn ->
          has_factor = locked_factors?(person)

          with :ok <- changeable(person, has_factor),
               :ok <- kept_live(person, keep),
               :ok <- has_factor(has_factor),
               {:ok, codes} <- SecondFactor.new_recovery_codes(person) do
            {:ok, %{recovery_codes: codes, ended: other_sessions_ended(person, keep)}, []}
          end
        end,
        bounded: true
      )

    with {:ok, _codes} <- decided, do: told(person, :recovery_codes, decided)
  end

  # D-257: once a date for the requirement is set, nobody it covers removes their last factor,
  # also before the date. Read under the requirement's lock, so a date set meanwhile is seen, or
  # comes after and finds the factor. The removal rolls back with the refusal. A person the
  # requirement does not cover, after the Enterprise license ended, may remove it.
  defp last_allowed(false = _last, _person), do: :ok

  defp last_allowed(true = _last, %Person{inserted_at: joined}) do
    day = SecondFactorRequirement.locked_starts_on()
    now = Ehos.Clock.current().utc_now()

    case SecondFactorCover.required_from(day, SecondFactorCover.read(), joined, now) do
      nil -> :ok
      %Date{} -> {:error, :second_factor_required}
    end
  end

  defp has_factor(true), do: :ok
  defp has_factor(false), do: {:error, :no_second_factor}

  defp removed(:totp), do: :removed
  defp removed(:passkey), do: :passkey_removed

  @doc """
  The changes to one's second factors that the person made, signed in as themselves: one they did
  not make asks them to set a new password (D-257).
  """
  @spec own_second_factor_changes() :: [SecondFactor.Notice.change()]
  def own_second_factor_changes, do: SecondFactor.Notice.own_changes()

  ## Passkeys

  @doc "Whether `person` has a passkey, which the question for a second factor then offers (D-257)."
  @spec passkey?(Person.t()) :: boolean()
  def passkey?(%Person{} = person), do: SecondFactor.has_passkey?(person)

  @doc "The kinds of the second factors of `person`, which the question for one names (D-257)."
  @spec second_factor_kinds(Person.t()) :: [SecondFactor.Factor.kind()]
  def second_factor_kinds(%Person{} = person),
    do: person |> SecondFactor.list_factors() |> Enum.map(& &1.kind) |> Enum.uniq()

  @doc """
  The challenge and the options of a new passkey for the person `scope` names, at `rp`, the
  console as a relying party (D-257). The caller keeps the challenge on the server and passes it
  to `add_own_passkey/4`; the browser gets the options.
  """
  @spec new_passkey(Scope.t(), SecondFactor.Passkey.relying_party()) ::
          {Wax.Challenge.t(), map()}
  def new_passkey(%Scope{person: person}, rp), do: SecondFactor.passkey_registration(person, rp)

  @doc """
  Adds a passkey for the person `scope` names (D-257), named `name`, once `registration`, what the
  browser answered to `challenge` from `new_passkey/2`, shows a passkey made at the console's
  address with user verification. The rest is as `add_own_phone/4`: a first factor needs the
  mailbox, the other sessions and terminals end, the session `keep` counts the passkey as its
  second factor, and EHOS mails the person. It refuses with `:invalid_passkey` for an answer that
  does not show such a passkey or for another person's passkey, and with `:known_passkey` for a
  passkey the person holds already.
  """
  @spec add_own_passkey(
          Scope.t(),
          {Wax.Challenge.t(), term(), term()},
          {:link, term()} | {:code, term()} | nil,
          String.t()
        ) ::
          {:ok, %{recovery_codes: [String.t()] | nil, ended: [PersonToken.t()]}}
          | {:error,
             :sign_in_again
             | :mailbox_required
             | :invalid_passkey
             | :known_passkey
             | :too_many_factors
             | :platform_administrator
             | Ecto.Changeset.t()}
  def add_own_passkey(
        %Scope{person: person} = scope,
        {challenge, name, registration},
        mailbox,
        keep
      ) do
    decided =
      Audit.decide(
        scope,
        "person.second_factor_add",
        [subject_id: person.id],
        fn ->
          has_factor = locked_factors?(person)

          with :ok <- changeable(person, has_factor),
               :ok <- kept_live(person, keep),
               :ok <- mailbox_given(person, has_factor, mailbox, keep),
               {:ok, %{recovery_codes: codes}} <-
                 SecondFactor.add_passkey(person, name, challenge, registration) do
            :ok = second_factor_kept(person, keep, :passkey)
            end_mailbox_codes!(person, :second_factor)

            {:ok, %{recovery_codes: codes, ended: other_sessions_ended(person, keep)},
             details: %{"second_factor" => "passkey"}}
          end
        end,
        bounded: true
      )

    with {:ok, _added} <- decided, do: told(person, :passkey_added, decided)
  end

  @doc """
  A new challenge and the options of a sign-in with a passkey at `rp` (D-257). For `person`, the
  browser may use only that person's passkeys; for `nil`, as on the log-in page, any passkey it
  holds for the console's address. EHOS keeps nothing: the caller gives the challenge to the
  browser signed, and puts it back as the answer's `:challenge` within
  `passkey_challenge_seconds/0`.
  """
  @spec passkey_options(Person.t() | nil, SecondFactor.Passkey.relying_party()) ::
          {binary(), map()}
  def passkey_options(person, rp), do: SecondFactor.passkey_sign_in(person, rp)

  @doc "The time a challenge of `passkey_options/2` is accepted for, in seconds (D-257)."
  @spec passkey_challenge_seconds() :: pos_integer()
  def passkey_challenge_seconds, do: SecondFactor.Passkey.challenge_seconds()

  @doc """
  Signs in the person whose passkey `assertion` is, from the log-in page (D-257). A passkey with
  user verification is something the person holds and something they are or know, so it needs no
  password and no code: the proof counts it as the first factor and the second. It leaves the
  counts of wrong codes after a password or a link as they are: wrong codes after a password are
  the sign of a stolen password, and the next sign-in with it still asks for a new one.

  It refuses with `:invalid_passkey` for an answer that is not to its `:challenge`, that a
  passkey EHOS does not know made, that does not verify, or whose
  person is disabled. Each refusal is recorded within a bound, as a wrong password is, with the
  passkey's person once EHOS found the passkey.
  """
  @spec log_in_by_passkey(SecondFactor.Passkey.relying_party(), term()) ::
          {:ok, Authentication.t()} | {:error, :invalid_passkey}
  def log_in_by_passkey(rp, assertion) do
    rp |> SecondFactor.passkey_holder(assertion) |> passkey_person()
  end

  defp passkey_person({:ok, %{person_id: id, answered: answered}}) do
    case get_person(id) do
      %Person{disabled_at: nil} = person ->
        at = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)
        factors = %Factors{first: :passkey, second: :passkey, second_at: at, second_id: answered}
        {:ok, proof(person, factors)}

      person ->
        _ = refused_password(:disabled, person && person.id, "passkey")
        {:error, :invalid_passkey}
    end
  end

  # A refused answer of a passkey EHOS found, as from a copy whose count did not grow, is recorded
  # with the passkey's person, as a wrong password is.
  defp passkey_person({:error, {:invalid_passkey, person_id}}) do
    _ = refused_password(:invalid_passkey, person_id, "passkey")
    {:error, :invalid_passkey}
  end

  defp passkey_person({:error, refusal}) do
    _ = refused_password(passkey_refusal(refusal), nil, "passkey")
    {:error, :invalid_passkey}
  end

  defp passkey_refusal(:unknown_passkey), do: :unknown_passkey
  defp passkey_refusal(:invalid_passkey), do: :invalid_passkey

  ## Another person's second factors

  @doc """
  The ids among `ids` of the people who have a second factor (D-257), for a list of people that a
  holder of `ehos.people.read` reads: who has one, never what it is.
  """
  @spec with_second_factor([Ecto.UUID.t()]) :: MapSet.t(Ecto.UUID.t())
  def with_second_factor(ids) when is_list(ids), do: SecondFactor.people_with_factor(ids)

  @doc """
  Removes every second factor of `person` and their recovery codes, for a caller who holds
  `ehos.people.manage`, as after a lost phone (D-257). It ends the person's sessions, what they
  signed in to through EHOS and their terminals, and no sign-in starts a session until the person
  sets a new password: a thief who has the old one may have asked for the removal. The person is
  mailed, or told at their next sign-in where there is no mail.

  It refuses for oneself (`:self`), for an administrator of the platform unless the caller is one
  (`:platform_administrator`), and for a person with no second factor (`:no_second_factor`). It
  is recorded, allowed or refused, with how many factors it removed. Returns the session tokens it
  ended, for their pages.
  """
  @spec remove_second_factors(Scope.t() | nil, Person.t()) ::
          {:ok, [PersonToken.t()]}
          | {:error,
             :forbidden | :self | :platform_administrator | :not_found | :no_second_factor}
  def remove_second_factors(scope, %Person{} = person) do
    entry = [capability: @manage, subject_id: person.id]

    decided =
      Audit.decide(scope, "person.second_factors_remove", entry, fn ->
        # D-47: before the manager's own bindings are read; shared, as it binds nothing.
        :ok = Authority.lock_bindings(:shared)

        with :ok <- authorize_manager(scope),
             :ok <- not_self(scope, person),
             {:ok, current} <- found_locked(person.id),
             :ok <- may_stand_in_for(scope, current),
             {:ok, ended, removed} <- factors_removed(current, true) do
          {:ok, ended, details: %{"removed" => removed}}
        end
      end)

    with {:ok, _ended} <- decided, do: told(person, :removed_by_manager, decided)
  end

  @doc """
  Starts the count of wrong codes of `person` again, for a caller who holds `ehos.people.manage`
  (D-257): after 100 wrong codes in a row, codes from an app are refused until it starts again.
  The factors stay. It refuses as `remove_second_factors/2` does, and is recorded and told to the
  person the same way.
  """
  @spec start_second_factor_count_again(Scope.t() | nil, Person.t()) ::
          {:ok, Person.t()}
          | {:error,
             :forbidden | :self | :platform_administrator | :not_found | :no_second_factor}
  def start_second_factor_count_again(scope, %Person{} = person) do
    entry = [capability: @manage, subject_id: person.id]

    decided =
      Audit.decide(scope, "person.second_factor_count", entry, fn ->
        # D-47: before the manager's own bindings are read; shared, as it binds nothing.
        :ok = Authority.lock_bindings(:shared)

        with :ok <- authorize_manager(scope),
             :ok <- not_self(scope, person),
             {:ok, current} <- found_locked(person.id),
             :ok <- may_stand_in_for(scope, current),
             :ok <- has_factor(SecondFactor.has_second_factor?(current)) do
          :ok = SecondFactor.start_count_again(current)
          {:ok, current, []}
        end
      end)

    with {:ok, _person} <- decided, do: told(person, :count_again, decided)
  end

  @doc """
  Removes every second factor of the person who has `email`, for the release command that the
  installation administrator runs on the server (D-257), so that the only administrator of the
  platform gets back in where there is no mail and nobody else can help. It works for any person
  who is not disabled, with or without a factor: it is also the way back after a lost password
  where there is no mail.

  As a people manager's removal does, it ends the person's sessions, and no sign-in starts a
  session until they set a new password. It returns what the command prints: a link that sets a
  new password, or an invitation link for a person who has not joined, and a code that stands in
  for the mailbox when they add their first factor, with the time it ends. It is recorded as the
  release's decision, which says that a code was printed, never the code. It refuses `:not_found`
  and `:disabled`.
  """
  @spec release_second_factors(term()) ::
          {:ok,
           %{
             person: Person.t(),
             link: {:reset | :invitation, String.t()},
             code: {String.t(), DateTime.t()},
             ended: [PersonToken.t()]
           }}
          | {:error, :not_found | :disabled}
  def release_second_factors(email) do
    decided =
      Audit.decide(Scope.release(), "person.second_factors_remove", [], fn ->
        with {:ok, current} <- enabled_by_email_locked(email),
             {:ok, ended, removed} <- factors_removed(current, false) do
          link = reset_token!(current)
          code = server_mailbox_code!(current)

          {:ok, %{person: current, link: link, code: code, ended: ended},
           subject_id: current.id,
           details: %{"removed" => removed, "by" => "release", "code" => "printed"}}
        end
      end)

    with {:ok, %{person: person}} <- decided do
      _told = told(person, :removed_on_server, decided)
      decided
    end
  end

  defp enabled_by_email_locked(email) do
    case person_for_link(email) do
      %Person{id: id} -> enabled_now_locked(id)
      nil -> {:error, :not_found}
    end
  end

  # D-257: a code that the release command prints names nobody as its giver: the installation
  # administrator runs the command, and it stands in for the mailbox of anyone, an administrator
  # of the platform too. Made after the removal's own change, which ends the codes there were.
  defp server_mailbox_code!(person) do
    end_mailbox_codes!(person, :second_factor)
    {code, row} = MailboxCode.build(person, :second_factor, nil, Ehos.Clock.current().utc_now())
    row = Repo.insert!(row)
    {code, row.expires_at}
  end

  defp found_locked(person_id) do
    case lock_person(person_id) do
      %Person{} = person -> {:ok, person}
      nil -> {:error, :not_found}
    end
  end

  # Under the person's lock, which adding a factor and starting a session take. A people manager's
  # removal needs a factor to remove; the release command's works without one.
  defp factors_removed(person, needs_factor) do
    removed = SecondFactor.remove_all(person)

    if removed == 0 and needs_factor do
      {:error, :no_second_factor}
    else
      now = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)

      with {:ok, {_person, ended}} <-
             person
             |> Ecto.Changeset.change(new_password_required_at: new_password_mark(person, now))
             |> update_and_expire_tokens(),
           do: {:ok, ended, removed}
    end
  end

  # A person without a password, as one invited who has not joined, has no old password to
  # distrust: marked, the link that lets them in would end without a session.
  defp new_password_mark(%Person{hashed_password: nil}, _now), do: nil
  defp new_password_mark(%Person{}, now), do: now

  @doc """
  The changes to the second factors of `person` that the console has not told them yet, oldest
  first, each with its time; where the installation sends no mail, the console tells them once,
  at their next sign-in (D-257). Reading them takes them.
  """
  @spec take_second_factor_notices(Person.t()) ::
          [%{change: SecondFactor.Notice.change(), at: DateTime.t()}]
  def take_second_factor_notices(%Person{} = person), do: SecondFactor.take_notices(person)

  defp changeable(%Scope{person: person}),
    do: changeable(person, SecondFactor.has_second_factor?(person))

  defp changeable(person, has_factor),
    do: if(changeable_with?(person, has_factor), do: :ok, else: {:error, :sign_in_again})

  # A page opened before the session ended, by a sign-out or another change, decides nothing: the
  # owner's change ends a thief's session, and the thief's open page with it.
  defp kept_live(person, keep) do
    if Repo.exists?(
         from t in PersonToken,
           where: t.person_id == ^person.id and t.token == ^keep and t.context == "session"
       ),
       do: :ok,
       else: {:error, :sign_in_again}
  end

  # D-257: a change to one's factors ends one's other sessions, as a new password does: those of
  # the console with what they signed in to, and the terminals. The session `keep` stays.
  defp other_sessions_ended(person, keep) do
    keep_sid = session_sign_in_sid(keep)

    sign_ins =
      Repo.all(
        from t in PersonToken,
          where: t.person_id == ^person.id and t.context == "session",
          where: not is_nil(t.sign_in_sid) and t.sign_in_sid != ^(keep_sid || ""),
          distinct: true,
          select: t.sign_in_sid
      )

    :ok = SignInSessions.end_sessions(sign_ins)

    # The tokens `keep` was reissued from end too: an older cookie of this session still holds one.
    {_count, ended} =
      Repo.delete_all(
        from t in PersonToken,
          where: t.person_id == ^person.id and t.context == "session" and t.token != ^keep,
          select: t
      )

    :ok = sign_out_terminals(person.id)
    Enum.map(ended, &retired(&1, keep_sid))
  end

  # A token `keep` was reissued from ends, but its sign-in goes on in `keep`: the caller closes
  # the pages of each ended token's sign-in, and must not close the page that made the change.
  defp retired(%PersonToken{sign_in_sid: sid} = token, sid) when is_binary(sid),
    do: %{token | sign_in_sid: nil}

  defp retired(token, _keep_sid), do: token

  ## Session

  @doc """
  The proof of a sign-in by `person` just now, with the first factor `first` (D-257). Call it only
  once a check of that factor passed: a password, or a link that EHOS mailed.
  """
  @spec authenticated(Person.t(), Factors.first()) :: Authentication.t()
  def authenticated(%Person{} = person, first), do: proof(person, Factors.first_only(first))

  @doc """
  Starts a session for `authentication`, a sign-in just made, and returns its token (D-257). A
  person who signs in again over their own session passes its `sign_in_sid`, so that its sign-ins
  through EHOS stay its own (D-64); a new session gets one of its own.

  It records the sign-in, made by `method` (`"password"`, `"magic_link"`, `"reset"` or
  `"invitation"`), with the kind of its second factor, in the same transaction (D-39). It refuses,
  starts nothing and records the refusal: as `:changed` when the person's password changed since
  the sign-in checked it, the person was disabled or removed meanwhile, or the second factor that
  answered is no longer theirs, and as
  `:second_factor_required` for a proof without a second factor of a person who has one, so that
  no way in can skip the question, and as `:new_password_required` for a person whose second
  factors someone else removed, until they set a new password (D-257).
  """
  @spec generate_person_session_token(Authentication.t(), String.t() | nil, String.t()) ::
          {:ok, binary()}
          | {:error, :changed | :second_factor_required | :new_password_required}
  def generate_person_session_token(
        %Authentication{person: person} = authentication,
        sign_in_sid,
        method
      ) do
    Repo.transact(fn ->
      with :ok <- unchanged_since(authentication) do
        # D-39: the row commits with the session, so there is no session without one, and no
        # row for a session that did not start.
        _ =
          Audit.allowed!(Scope.for_person(person), "session.sign_in",
            details: sign_in_details(method, authentication.factors)
          )

        {token, person_token} = PersonToken.build_session_token(authentication, sign_in_sid)
        Repo.insert!(person_token)
        {:ok, token}
      end
    end)
    |> session_refused(person, method)
  end

  defp sign_in_details(method, %Factors{second: nil}), do: %{"method" => method}

  defp sign_in_details(method, %Factors{second: second}),
    do: %{"method" => method, "second_factor" => Atom.to_string(second)}

  defp session_refused({:error, reason} = refused, person, method) do
    _ =
      Audit.refused(nil, "session.sign_in", reason,
        subject_id: person.id,
        details: %{"method" => method}
      )

    refused
  end

  defp session_refused(started, _person, _method), do: started

  # #2823: under the lock a change of password, a reset and a disabling take, so that one of them
  # either sees this session's token and ends it, or comes first and is seen here. A token's insert
  # alone takes only a key share of the person's row, which none of them waits for.
  defp unchanged_since(%Authentication{
         person: %Person{id: id, hashed_password: checked},
         factors: factors
       }) do
    case lock_person(id) do
      %Person{disabled_at: nil, hashed_password: ^checked} = person -> may_start(person, factors)
      _changed_or_gone -> {:error, :changed}
    end
  end

  defp may_start(person, factors) do
    with :ok <- enough(person, factors), do: password_current(person)
  end

  # D-257: after a removal by someone else, no sign-in starts a session until a new password is
  # set, since a thief who has the old one may have caused the removal.
  defp password_current(%Person{new_password_required_at: nil}), do: :ok
  defp password_current(%Person{}), do: {:error, :new_password_required}

  # D-257: under the same lock, which adding a factor takes, so a factor added meanwhile is seen.
  # #2905: and which removing one takes, so the factor that answered is still the person's, or its
  # removal comes after this session and ends it.
  defp enough(person, %Factors{second: second, second_id: answered}) when not is_nil(second) do
    if SecondFactor.still_answers?(person, second, answered),
      do: :ok,
      else: {:error, :changed}
  end

  defp enough(person, %Factors{}) do
    if SecondFactor.has_second_factor?(person),
      do: {:error, :second_factor_required},
      else: :ok
  end

  @doc """
  Reissues the live session that `token` is the token of: a new token with the session's person,
  the time of its sign-in, its factors and its sign-ins through EHOS (D-257). The old token is kept
  until the session ends, as a copy of an older cookie may still present it. `:error` when the
  session is not live, or its sign-in has ended.
  """
  @spec reissue_person_session_token(binary()) :: {:ok, binary()} | :error
  def reissue_person_session_token(token) when is_binary(token) do
    Repo.transact(fn -> reissue(live_session(token)) end)
    |> case do
      {:ok, new_token} -> {:ok, new_token}
      {:error, :ended} -> :error
    end
  end

  defp reissue(nil), do: {:error, :ended}

  # A session that names no sign-in has no lock for a sign-out to take, so it is not reissued and
  # ends 14 days after its token; every session since D-64 names one.
  defp reissue({_person, %PersonToken{sign_in_sid: nil}}), do: {:error, :ended}

  # Whatever ends a session, a sign-out or a change of password, ends its sign-in (D-64) before it
  # deletes its tokens, and `session_ended?/1` waits on the lock that ending holds: an end that
  # meets this reissue either is seen here or deletes the reissued token after it.
  #
  # A change to the person's factors ends their other tokens under the person's lock (#2869): the
  # reissue takes that lock first, as the change does before it ends sign-ins, and reads its row
  # again under it: a token the change deleted meanwhile is not reissued, and one it kept is
  # reissued with the factors the change gave it.
  defp reissue({person, %PersonToken{id: id}}) do
    _locked = lock_person!(person.id)

    case Repo.get(PersonToken, id) do
      nil -> {:error, :ended}
      %PersonToken{} = row -> reissue_unless_ended(row)
    end
  end

  defp reissue_unless_ended(row) do
    if SignInSessions.session_ended?(row.sign_in_sid),
      do: {:error, :ended},
      else: {:ok, reissued_token!(row)}
  end

  defp reissued_token!(row) do
    {new_token, reissued} = PersonToken.build_reissued_token(row)
    Repo.insert!(reissued)
    new_token
  end

  @doc """
  How long a console session lives from its sign-in, in seconds (D-257): 14 days, or the
  installation's absolute limit for a sign-in to an application when that is longer (D-113).
  """
  @spec console_session_seconds() :: pos_integer()
  def console_session_seconds do
    days = PersonToken.session_validity_in_days() * 24 * 60 * 60
    max(days, Settings.current().workload_limits().absolute)
  end

  @doc """
  When the session that `token` is a token of ends (D-257), or nil when it is not live: an open
  page of the console closes then. The session lives in its newest live token, which a reissue
  since `token` may have made, so a page opened before a reissue stays open while it lasts.
  """
  @spec session_ends_at(binary() | nil) :: DateTime.t() | nil
  def session_ends_at(token) when is_binary(token) do
    limit = console_session_seconds()

    token
    |> PersonToken.newest_live_token_query(Ehos.Clock.current().utc_now(), limit)
    |> Repo.one()
    |> ends_at(limit)
  end

  def session_ends_at(_none), do: nil

  @doc """
  When the session of `token` ends by its age, for a session that the requirement of a second
  factor leaves only the page that adds one (D-257); nil for any other token. That page closes
  then, as `session_ends_at/1` answers nil for such a session.
  """
  @spec due_session_ends_at(binary() | nil) :: DateTime.t() | nil
  def due_session_ends_at(token) when is_binary(token) do
    limit = console_session_seconds()

    with %PersonToken{} = row <-
           token
           |> PersonToken.newest_live_token_query(Ehos.Clock.current().utc_now(), limit)
           |> Repo.one(),
         :due <- second_factor_due(row) do
      PersonToken.session_ends_at(row, limit)
    else
      _other -> nil
    end
  end

  def due_session_ends_at(_none), do: nil

  defp ends_at(nil, _limit), do: nil

  # D-257 (#2952): a session without a second factor ends for the console's pages where the
  # requirement starts, if that comes first, and is no session from then on.
  defp ends_at(%PersonToken{} = row, limit) do
    ends_at = PersonToken.session_ends_at(row, limit)

    case second_factor_due(row) do
      :none -> ends_at
      :due -> nil
      {:from, starts_at} -> Enum.min([ends_at, starts_at], DateTime)
    end
  end

  # What the requirement of a second factor means for the session of `row`: nothing for one that
  # gave a second factor, while the requirement is off, or when it does not cover the person;
  # `:due` once it is in force for them, as the session then opens nothing but the page that adds a
  # factor; and when it starts for them, before that.
  defp second_factor_due(%PersonToken{} = row) do
    with 1 <- row |> PersonToken.factors() |> Factors.count(),
         %Date{} = day <- required_day(row.person_id) do
      if SecondFactorRequirement.in_force?(day, Ehos.Clock.current().utc_now()),
        do: :due,
        else: {:from, SecondFactorRequirement.starts_at(day)}
    else
      _none -> :none
    end
  end

  defp required_day(person_id) do
    with %Date{} = day <- SecondFactorRequirement.starts_on(),
         %DateTime{} = joined <-
           Repo.one(from p in Person, where: p.id == ^person_id, select: p.inserted_at) do
      SecondFactorCover.required_from(
        day,
        SecondFactorCover.read(),
        joined,
        Ehos.Clock.current().utc_now()
      )
    end
  end

  ## The requirement of a second factor

  @doc """
  The day from which the requirement asks every person it covers for a second factor (D-257), or
  nil while it is off. It starts at 00:00 UTC that day. A person's own day can be later, or the
  requirement may not cover them (`second_factor_required_from/1`).
  """
  @spec second_factor_requirement_day() :: Date.t() | nil
  def second_factor_requirement_day, do: SecondFactorRequirement.starts_on()

  @doc """
  The day from which `person` needs a second factor (D-257), or nil when the requirement is off or
  does not cover them. After the last Enterprise license that names `required_second_factor`
  ends, it covers only the people whose accounts existed then; a renewal covers everyone again,
  and gives each person it newly covers a later day (`Ehos.Accounts.SecondFactorCover`).
  """
  @spec second_factor_required_from(Person.t()) :: Date.t() | nil
  def second_factor_required_from(%Person{inserted_at: joined}) do
    SecondFactorCover.required_from(
      SecondFactorRequirement.starts_on(),
      SecondFactorCover.read(),
      joined,
      Ehos.Clock.current().utc_now()
    )
  end

  @doc "Whether `person` needs a second factor now (D-257)."
  @spec second_factor_required_now?(Person.t()) :: boolean()
  def second_factor_required_now?(%Person{} = person),
    do:
      SecondFactorRequirement.in_force?(
        second_factor_required_from(person),
        Ehos.Clock.current().utc_now()
      )

  @doc """
  Whether the requirement still covers everyone (D-257): nil while it does or while it is off,
  and else when the last Enterprise license that named `required_second_factor` ended, with
  whether the requirement's day had come by then. If it had not, the requirement covers nobody.
  """
  @spec second_factor_lapse() :: nil | %{lapsed_at: DateTime.t(), started: boolean()}
  def second_factor_lapse do
    case SecondFactorRequirement.starts_on() do
      nil ->
        nil

      day ->
        SecondFactorCover.lapse(day, SecondFactorCover.read(), Ehos.Clock.current().utc_now())
    end
  end

  @doc """
  The day the requirement starts, read under a lock that the next change waits for, for
  `Ehos.RequiredSecondFactor` inside its transaction alone.
  """
  @spec lock_second_factor_requirement() :: Date.t() | nil
  def lock_second_factor_requirement, do: SecondFactorRequirement.locked_starts_on()

  @doc """
  Sets the day the requirement starts to `day`, set by `person`, or turns it off for `nil`. Called
  by `Ehos.RequiredSecondFactor` alone, which decides it, after `lock_second_factor_requirement/0`.
  After the cover of `required_second_factor` ended, the first new day keeps the one it replaces:
  whom the requirement covers then follows the day as it stood at the end.
  """
  @spec put_second_factor_requirement!(Date.t() | nil, Person.t()) :: :ok
  def put_second_factor_requirement!(nil, _person), do: SecondFactorRequirement.delete!()

  def put_second_factor_requirement!(%Date{} = day, %Person{} = person) do
    # After the cover ended, whom the requirement covers follows the day it had then.
    :ok =
      SecondFactorCover.keep_day_at_end!(
        SecondFactorRequirement.starts_on(),
        Ehos.Clock.current().utc_now()
      )

    _row = SecondFactorRequirement.put!(day, person)
    :ok
  end

  @doc """
  Stores when the cover of `required_second_factor` ends (D-257): `covered_until`, the latest end
  of the licenses that name it, or nil when none ever did. Called by `Ehos.Licensing` alone, in the
  transaction of each write of licenses, and at a load that finds the stored end out of date, at
  `now`. A cover that had ended and holds again is a renewal: after the write commits,
  `mail_second_factor_renewals/0` mails the people it newly covers.
  """
  @spec put_second_factor_cover!(DateTime.t() | nil, DateTime.t()) :: :ok
  defdelegate put_second_factor_cover!(covered_until, now), to: SecondFactorCover, as: :put!

  @doc "How many days after a renewal the people it newly covers need a second factor (D-257)."
  @spec second_factor_renewal_days() :: pos_integer()
  defdelegate second_factor_renewal_days, to: SecondFactorCover, as: :renewal_days

  @doc """
  The end of the cover of `required_second_factor` as stored (D-257), `{:ok, covered_until}`, or
  `:none` when nothing is stored yet. `opts` go to the read.
  """
  @spec second_factor_cover_stored(keyword()) :: {:ok, DateTime.t() | nil} | :none
  defdelegate second_factor_cover_stored(opts \\ []), to: SecondFactorCover, as: :stored

  @doc """
  The enabled people without a second factor whom the requirement covers (D-257), each with the
  day from which it asks them for one, in the order of their email addresses. None while it is off.
  """
  @spec people_without_second_factor() :: [{Person.t(), Date.t()}]
  def people_without_second_factor do
    case SecondFactorRequirement.starts_on() do
      nil -> []
      day -> required_of(without_factor_query(), day)
    end
  end

  defp required_of(query, day) do
    cover = SecondFactorCover.read()
    now = Ehos.Clock.current().utc_now()

    for person <- Repo.all(from p in query, order_by: p.email),
        %Date{} = due <- [SecondFactorCover.required_from(day, cover, person.inserted_at, now)],
        do: {person, due}
  end

  defp without_factor_query,
    do:
      from(p in Person,
        where: is_nil(p.disabled_at),
        where: p.id not in subquery(SecondFactor.people_with_factor_query())
      )

  @doc """
  How many enabled people without a second factor the requirement covers (D-257); while it is off,
  how many enabled people have none.
  """
  @spec count_people_without_second_factor() :: non_neg_integer()
  def count_people_without_second_factor do
    case SecondFactorRequirement.starts_on() do
      nil -> Repo.aggregate(without_factor_query(), :count)
      day -> Repo.aggregate(covered(without_factor_query(), day, true), :count)
    end
  end

  @doc """
  How many enabled people the requirement does not cover (D-257): those who joined after the last
  Enterprise license that named `required_second_factor` ended, or everyone when the
  requirement's day had not come by then. 0 while it is off or covers everyone.
  """
  @spec count_people_not_covered() :: non_neg_integer()
  def count_people_not_covered do
    case SecondFactorRequirement.starts_on() do
      nil ->
        0

      day ->
        Repo.aggregate(
          covered(from(p in Person, where: is_nil(p.disabled_at)), day, false),
          :count
        )
    end
  end

  defp covered(query, day, covered?),
    do:
      SecondFactorCover.where_covered(
        query,
        day,
        SecondFactorCover.read(),
        Ehos.Clock.current().utc_now(),
        covered?
      )

  @doc """
  Mails each person whom a renewal of `required_second_factor` newly covers, who has no second
  factor, the day from which they need one (D-257), off the caller's process. The mail claims each
  renewal once in the database, so a renewal that two nodes see is mailed once, and one whose mail
  did not start goes with the next call: after a write of licenses, and at each load of them.
  Nothing where the installation sends no mail (D-36): the renewals are claimed all the same.
  """
  @spec mail_second_factor_renewals() :: :ok
  defdelegate mail_second_factor_renewals, to: SecondFactorMail, as: :renewed

  @doc """
  Mails each enabled person without a second factor whom the requirement covers the day from which
  they need one (D-257), off the caller's process, and returns at once: whether a message reached
  anyone decides nothing. Nothing while the requirement is off, or where the installation sends no
  mail (D-36).
  """
  @spec mail_second_factor_required() :: :ok
  defdelegate mail_second_factor_required, to: SecondFactorMail, as: :required

  @doc "The process that sends the mail of the requirement of a second factor, for `Ehos.Application`."
  @spec second_factor_mail_child() :: Supervisor.child_spec()
  def second_factor_mail_child, do: SecondFactorMail.child_spec([])

  @doc """
  The people of `renewals` whom one of them newly covers, without a second factor, each with the
  day from which the requirement asks them for one. None while the requirement is off.
  """
  @spec people_newly_covered([SecondFactorRenewal.t()]) :: [{Person.t(), Date.t()}]
  def people_newly_covered([]), do: []

  def people_newly_covered(renewals) do
    case SecondFactorRequirement.starts_on() do
      nil -> []
      day -> newly_covered(required_of(without_factor_query(), day), renewals)
    end
  end

  defp newly_covered(people, renewals),
    do:
      for(
        {person, due} <- people,
        Enum.any?(renewals, &SecondFactorCover.newly_covered?(&1, person.inserted_at)),
        do: {person, due}
      )

  @doc """
  The person of the session that `token` is the token of, while the requirement of a second
  factor is in force and the session gave none (D-257): the session then opens the page that adds
  a factor, the link that page mails and signing out, and nothing else. Nil for any other token:
  `get_person_by_session_token/1` reads those.
  """
  @spec get_person_to_add_second_factor(binary() | nil) :: Person.t() | nil
  def get_person_to_add_second_factor(token) when is_binary(token) do
    with {person, row} <- live_session(token),
         :due <- second_factor_due(row) do
      %{person | authenticated_at: row.authenticated_at, factors: PersonToken.factors(row)}
    else
      _other -> nil
    end
  end

  def get_person_to_add_second_factor(_none), do: nil

  @doc """
  Whether `token` is the token of a live session, one that the requirement of a second factor
  leaves only the page that adds one included (D-257): its person signed in, and that page too
  opens a live connection (D-261).
  """
  @spec live_session?(binary()) :: boolean()
  def live_session?(token) when is_binary(token), do: live_session(token) != nil

  defp live_session(token) do
    token
    |> PersonToken.verify_session_token_query(
      Ehos.Clock.current().utc_now(),
      console_session_seconds()
    )
    |> Repo.one()
  end

  @doc """
  The `sign_in_sid` of the session `token` belongs to, and when its person signed in, or nil for
  no session (D-64).
  """
  @spec session_sign_in(binary() | nil) :: {String.t(), DateTime.t()} | nil
  def session_sign_in(token) when is_binary(token) do
    Repo.one(
      from t in PersonToken,
        where: t.token == ^token and t.context == "session" and not is_nil(t.sign_in_sid),
        select: {t.sign_in_sid, t.authenticated_at}
    )
  end

  def session_sign_in(_none), do: nil

  @doc """
  Whether a session of the browser session `sign_in_sid` still exists: a password change, a
  disabling or signing out deletes them (D-89).
  """
  @spec session_exists?(String.t() | nil) :: boolean()
  def session_exists?(sign_in_sid) when is_binary(sign_in_sid) do
    Repo.exists?(
      from t in PersonToken, where: t.sign_in_sid == ^sign_in_sid and t.context == "session"
    )
  end

  def session_exists?(_none), do: false

  @doc "The `sign_in_sid` of the session `token` belongs to, or nil for no session."
  @spec session_sign_in_sid(binary() | nil) :: String.t() | nil
  def session_sign_in_sid(token) do
    case session_sign_in(token) do
      {sid, _authenticated_at} -> sid
      nil -> nil
    end
  end

  @doc """
  Deletes every session token of the session `sign_in_sid`: the current one, and those it was
  reissued from, which a copy of an older cookie could still present. Returns the rows it deleted,
  so the caller can disconnect the pages each one opened.
  """
  @spec delete_session_tokens(String.t()) :: [PersonToken.t()]
  def delete_session_tokens(sign_in_sid) when is_binary(sign_in_sid) do
    {_count, deleted} =
      Repo.delete_all(
        from(t in PersonToken,
          where: t.sign_in_sid == ^sign_in_sid and t.context == "session",
          select: t
        )
      )

    deleted
  end

  @doc """
  The person of the live session that `token` is the token of, with the time of its sign-in and
  its factors (D-257), and when the token was issued; nil when the session is not live, and while
  the requirement of a second factor is in force and the session gave none
  (`get_person_to_add_second_factor/1`).
  """
  @spec get_person_by_session_token(binary()) :: {Person.t(), DateTime.t()} | nil
  def get_person_by_session_token(token) do
    with {person, row} <- live_session(token),
         false <- second_factor_due(row) == :due do
      {%{person | authenticated_at: row.authenticated_at, factors: PersonToken.factors(row)},
       row.inserted_at}
    else
      _none_or_due -> nil
    end
  end

  @doc "How long a sign-in link works: minutes after it was made."
  @spec magic_link_validity_in_minutes() :: pos_integer()
  defdelegate magic_link_validity_in_minutes, to: PersonToken

  @doc "How long a mailed invitation link works: days after it was made (D-163)."
  @spec invitation_validity_in_days() :: pos_integer()
  defdelegate invitation_validity_in_days, to: PersonToken

  @doc """
  Gets the person with the given magic link token.
  """
  @spec get_person_by_magic_link_token(String.t()) :: Person.t() | nil
  def get_person_by_magic_link_token(token) do
    with {:ok, query} <- PersonToken.verify_magic_link_token_query(token),
         {person, _token} <- Repo.one(query) do
      person
    else
      _ -> nil
    end
  end

  @doc """
  Logs the person in by magic link.

  There are three cases to consider:

  1. The person has already confirmed their email. They are logged in
     and the magic link is expired.

  2. The person has not confirmed their email and no password is set.
     In this case, the person gets confirmed, logged in, and all tokens -
     including session ones - are expired. In theory, no other tokens
     exist but we delete all of them for best security practices.

  3. The person has not confirmed their email but a password is set.
     This cannot happen in the default implementation but may be the
     source of security pitfalls. See the "Mixing magic link and password registration" section of
     `mix help phx.gen.auth`.

  A person who has a second factor is refused as `:second_factor_required`, and the link stays
  unused: `log_in_by_link/2` takes their code (D-257).
  """
  @spec login_person_by_magic_link(term()) ::
          {:ok, {Person.t(), [PersonToken.t()]}}
          | {:error, :not_found | Ecto.Changeset.t() | second_factor_refusal()}
  # A token that is not a string, or not even Base64, is refused as one that matches nothing, so
  # the caller records it.
  def login_person_by_magic_link(token) do
    with {:ok, {%Authentication{person: person}, expired}} <- log_in_by_link(token, nil),
         do: {:ok, {person, expired}}
  end

  @doc """
  Signs in by the sign-in link `token`, as `login_person_by_magic_link/1` does, and returns the
  proof of the sign-in with the session tokens to disconnect (D-257). A person who has a second
  factor gives it as `typed`, a code from an app or a recovery code, which is checked before the
  link is used: a refused one leaves the link unused. A person whose second factors someone else
  removed is refused as `:new_password_required` until they set a new password, and the link
  stays unused.
  """
  @spec log_in_by_link(term(), term()) ::
          {:ok, {Authentication.t(), [PersonToken.t()]}}
          | {:error,
             :not_found | :new_password_required | Ecto.Changeset.t() | second_factor_refusal()}
  def log_in_by_link(token, _typed) when not is_binary(token), do: {:error, :not_found}

  def log_in_by_link(token, typed) do
    with {:ok, person, _row} <- link_unlocked(:sign_in, token),
         {:ok, factors} <- factors_given(person, :mailbox, typed, "magic_link"),
         {:ok, {person, expired}} <- Repo.transact(fn -> used_sign_in_link(token, factors) end) do
      {:ok, {proof(person, factors), expired}}
    end
  end

  defp used_sign_in_link(token, factors) do
    with {:ok, person, row} <- link_locked(:sign_in, token),
         :ok <- enough(person, factors),
         :ok <- password_current(person),
         do: logged_in(person, row)
  end

  # #1322: under the person's lock and the token's, as accepting an invitation takes them, so a
  # link that a password set meanwhile ended signs nobody in.
  defp logged_in(person, row) do
    case {person, row} do
      # Prevent session fixation attacks by disallowing magic links for unconfirmed users with password
      {%Person{confirmed_at: nil, hashed_password: hash}, _token} when not is_nil(hash) ->
        raise """
        magic link log in is not allowed for unconfirmed users with a password set!

        This cannot happen with the default implementation, which indicates that you
        might have adapted the code to a different use case. Please make sure to read the
        "Mixing magic link and password registration" section of `mix help phx.gen.auth`.
        """

      {%Person{confirmed_at: nil} = person, _token} ->
        person
        |> Person.confirm_changeset()
        |> update_and_expire_tokens()

      {person, token} ->
        Repo.delete!(token)
        {:ok, {person, []}}
    end
  end

  @doc """
  Mails a sign-in link to whoever has `email`, as the login page asks, and records the request
  (D-46): allowed, naming the person, or refused as `:disabled` or, past three links an hour for
  one person (D-163), as `:too_many_links`, naming them too, or as `:unknown_email`, keeping
  nothing of the address. The caller tells nobody which it was. A refusal is recorded within a
  bound (D-145): at most 60 a minute for addresses nobody holds, and 60 for one person; past it,
  the request is refused unrecorded (#1323).

  Someone brought in through an application who has not joined is mailed an invitation link
  instead, which signs them in only with a password (D-163). No link this makes ends another.

  The link is mailed once the request has committed; a relay that refuses returns
  `{:error, :not_mailed}`. An `email` that is not a string, as a form can send, is an address that
  is nobody's; one that PostgreSQL cannot hold is refused before it gets here (D-49).
  """
  @spec request_login_link(Scope.t() | nil, term(), (String.t() -> String.t())) ::
          {:ok, Person.t()}
          | {:error, :unknown_email | :disabled | :too_many_links | :not_mailed}
  def request_login_link(scope, email, magic_link_url_fun)
      when is_function(magic_link_url_fun, 1) do
    request_link(scope, "session.link_request", email, magic_link_url_fun, {
      "accounts:link_requests",
      &requested_token!/1
    })
  end

  # The log-in page's requests, a sign-in link's and a reset's (D-163): each kind with its own
  # limit for one person, `key`, and the link `token_fun` makes. The page is open to anyone, so a
  # refusal is recorded within a bound (D-145): one for an address nobody holds at most 60 a minute
  # for the installation, one naming a person at most 60 a minute for that person; past it, the
  # request is refused unrecorded (#1323).
  defp request_link(scope, action, email, url_fun, {key, token_fun}) do
    case person_for_link(email) do
      nil ->
        refused_request(scope, action, :unknown_email, nil, "accounts:unknown_link_requests")

      %Person{disabled_at: %DateTime{}} = person ->
        refused_request(scope, action, :disabled, person.id, refused_key(person))

      %Person{} = person ->
        within_link_limit(scope, action, person, url_fun, {"#{key}:#{person.id}", token_fun})
    end
  end

  defp within_link_limit(scope, action, person, url_fun, {key, token_fun}) do
    case link_hit(key) do
      {:allow, _count} ->
        link_requested(scope, action, person, url_fun, token_fun)

      {:deny, _retry_after_ms} ->
        refused_request(scope, action, :too_many_links, person.id, refused_key(person))
    end
  end

  # A link asked for while the person is being disabled is refused while they are disabled, and
  # deleted when they are re-enabled: nothing here is locked, since the page is open to anyone and
  # a lock taken from there could hold off disabling the person.
  defp link_requested(scope, action, person, url_fun, token_fun) do
    decided =
      Audit.decide(scope, action, [subject_id: person.id], fn -> {:ok, token_fun.(person), []} end)

    with {:ok, {kind, token}} <- decided do
      person |> deliver_link(kind, url_fun.(token), nil) |> mailed(person)
    end
  end

  defp refused_request(scope, action, reason, subject_id, bound_key) do
    _ =
      if Audit.recordable?([bound_key]),
        do: Audit.refused(scope, action, reason, subject_id: subject_id)

    {:error, reason}
  end

  defp refused_key(person), do: "accounts:refused_link_requests:#{person.id}"

  # D-163: at most `@link_requests_an_hour` links an hour for one person of each kind asked for, so
  # that nobody can fill their mailbox; an invitation link, which someone who has not joined gets
  # from any of them, counts against the kind asked for. Counted on each node.
  defp link_hit(key), do: Ehos.RateLimit.current().hit(key, @hour_ms, @link_requests_an_hour, 1)

  defp person_for_link(email) when is_binary(email), do: get_person_by_email(email)
  defp person_for_link(_not_a_string), do: nil

  # D-36: the relay refused; the notifier has logged why. The row stays: it records the decision,
  # not the delivery, as an invitation's does.
  defp mailed({:ok, _email}, value), do: {:ok, value}
  defp mailed({:error, _reason}, _value), do: {:error, :not_mailed}

  # D-163: a person brought in through an application who has not joined gets an invitation link
  # from the login page, which signs them in only with a password; it binds nothing and names no
  # application. Anyone else gets a sign-in link.
  defp requested_token!(%Person{confirmed_at: nil} = person) do
    if Authority.console?(person),
      do: {:sign_in, login_token!(person)},
      else: {:invitation, invitation_token!(person, nil)}
  end

  defp requested_token!(person), do: {:sign_in, login_token!(person)}

  defp deliver_link(person, :sign_in, url, _requester),
    do: PersonNotifier.deliver_login_instructions(person, url)

  defp deliver_link(person, :invitation, url, %Person{} = requester),
    do: PersonNotifier.deliver_invitation(person, url, requester)

  defp deliver_link(person, :invitation, url, _requester),
    do: PersonNotifier.deliver_invitation(person, url, nil)

  defp deliver_link(person, :reset, url, requester),
    do: PersonNotifier.deliver_password_reset(person, url, requester)

  @doc """
  Ends every sign-in link of the person `person_id` names, if they have not joined, and returns
  how many it ended (D-47): one handed over, and one the log-in page mailed to a person who may
  open the console. Such a link was made after a check of what the person held then, so a role
  bound to them since would reach them through it. Their invitation links are kept: only the
  person holds them, and they sign nobody in without their page (D-163). A person who has joined,
  and an id that is no person's, end nothing.

  It takes the person's row, then their tokens', as accepting an invitation does (#1322), so it
  runs inside the caller's transaction, which holds both until it commits.
  """
  @spec end_pending_sign_in_links(Ecto.UUID.t()) :: non_neg_integer()
  def end_pending_sign_in_links(person_id) do
    true = Repo.in_transaction?()

    case lock_person(person_id) do
      %Person{confirmed_at: nil} ->
        {ended, _} =
          Repo.delete_all(
            from t in PersonToken, where: t.person_id == ^person_id and t.context == "login"
          )

        ended

      _joined_or_nobody ->
        0
    end
  end

  # #446, D-163: an invitation ends the person's earlier sign-in and invitation links. The login
  # page's links end none: anyone may ask it for one, and would end the one the person was sent.
  # #1322: the person's row first, then the tokens', as accepting an invitation takes them.
  defp end_links(person) do
    _person = lock_person!(person.id)

    Repo.delete_all(
      from(t in PersonToken,
        where: t.person_id == ^person.id and t.context in ["login", "invitation"]
      )
    )

    :ok
  end

  defp invitation_token!(person, target) do
    {encoded_token, person_token} = PersonToken.build_invitation_token(person, target)
    Repo.insert!(person_token)
    encoded_token
  end

  defp login_token!(person) do
    {encoded_token, person_token} = PersonToken.build_email_token(person, "login")
    Repo.insert!(person_token)
    encoded_token
  end

  @doc """
  The id of the person a refused magic link was sent to, while its token is kept, as an expired
  one's is; or nil, when the link is not one or its token is gone, as a used one's is.
  """
  @spec magic_link_person_id(term()) :: Ecto.UUID.t() | nil
  def magic_link_person_id(token) when is_binary(token) do
    case PersonToken.magic_link_person_id_query(token) do
      {:ok, query} -> Repo.one(query)
      :error -> nil
    end
  end

  # A request's form can send a map or a list where the token should be.
  def magic_link_person_id(_not_a_string), do: nil

  @doc """
  Deletes the signed token with the given context.
  """
  @spec delete_person_session_token(binary()) :: :ok
  def delete_person_session_token(token) do
    Repo.delete_all(from(PersonToken, where: [token: ^token, context: "session"]))
    :ok
  end

  @doc """
  Ends every terminal sign-in of the person `person_id` (D-89), which no session at EHOS names:
  what a password changed or reset ends, beside the sessions it ends. The MCP Inspector's sign-ins,
  from a program on the person's computer too, end with them (D-214). The person is marked
  (`terminals_signed_out_at`), and those clients' codes and refresh tokens for them end
  (`Ehos.SignInSessions.end_subject/2`), in one transaction.
  """
  @spec sign_out_terminals(Ecto.UUID.t()) :: :ok
  def sign_out_terminals(person_id) do
    {:ok, :ok} =
      Repo.transact(fn ->
        # Exclusive against a terminal's code exchange, which holds it shared: one under way
        # either commits its sign-in first, revoked below, or reads the mark set here and is
        # refused (D-89), whichever way the signing-out came.
        :ok = SignInSessions.lock_terminals(person_id, :exclusive)

        _ =
          Repo.update_all(from(p in Person, where: p.id == ^person_id),
            set: [terminals_signed_out_at: Ehos.Clock.current().utc_now()]
          )

        Enum.each(
          SignInSessions.loopback_client_ids(),
          &(:ok = SignInSessions.end_subject(&1, person_id))
        )

        # D-214: and the AI assistants' clients the installation lists.
        :ok = SignInSessions.end_listed_subject(person_id)

        {:ok, :ok}
      end)

    :ok
  end

  ## Token helper

  # Without a transaction of its own, for a decision's: a refusal returned from one nested in
  # `Audit.decide/4` would abort the outer one and lose its reason.
  defp update_and_expire_tokens(changeset) do
    new_password? = Ecto.Changeset.changed?(changeset, :hashed_password)
    # D-257: the code a people manager, or the release command, gave for the first factor after a
    # removal outlives the new password that the removal asked for, which the person sets first.
    keep_code? = new_password? and not is_nil(changeset.data.new_password_required_at)

    changeset =
      if new_password?,
        do: Ecto.Changeset.put_change(changeset, :new_password_required_at, nil),
        else: changeset

    with {:ok, person} <- Repo.update(changeset) do
      # D-257: a new password starts the count of wrong codes again.
      :ok = if new_password?, do: SecondFactor.start_count_again(person), else: :ok

      # D-64: every session ended here ends what it signed in to through EHOS, on every browser.
      # Its sign-in ends before its tokens are deleted, as a sign-out's does, so a reissue that
      # meets this change either finds the sign-in ended or has its token deleted below.
      sign_ins =
        Repo.all(
          from t in PersonToken,
            where: t.person_id == ^person.id and not is_nil(t.sign_in_sid),
            distinct: true,
            select: t.sign_in_sid
        )

      :ok = SignInSessions.end_sessions(sign_ins)

      # The rows come from the delete itself, so a row a concurrent sign-out deleted first is not
      # among them.
      {_count, tokens_to_expire} =
        Repo.delete_all(from t in PersonToken, where: t.person_id == ^person.id, select: t)

      # A session that signed in after the read above, under a sid not among those read, ends
      # here with the others.
      :ok =
        tokens_to_expire
        |> Enum.map(& &1.sign_in_sid)
        |> Enum.reject(&(is_nil(&1) or &1 in sign_ins))
        |> SignInSessions.end_sessions()

      # D-89: the terminal's sign-ins name no session, and end here too; the person is read again
      # with the mark that sets.
      :ok = sign_out_terminals(person.id)

      # D-257: a change of address someone asked for with the old password ends with it, as the
      # mail to the old address tells its owner, and so do the codes given for it: on a change
      # of password, a reset, a disabling, an enabling and a joining alike.
      Repo.delete_all(from c in EmailChange, where: c.person_id == ^person.id)
      end_mailbox_codes!(person, :email_change)
      # D-257: a code given in place of the mailbox before a first phone ends with the password.
      _ended = if not keep_code?, do: end_mailbox_codes!(person, :second_factor)

      {:ok, {Repo.reload!(person), tokens_to_expire}}
    end
  end
end
