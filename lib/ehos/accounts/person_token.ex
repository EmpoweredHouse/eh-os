defmodule Ehos.Accounts.PersonToken do
  @moduledoc """
  A token a person holds: a browser session's, or the hash of a link mailed to them (sign-in,
  invitation, password reset). Builds each kind and the query that finds a valid one.
  """

  use Ecto.Schema
  import Ecto.Query
  alias Ehos.Accounts.{Authentication, Factors, PersonToken}

  @hash_algorithm :sha256
  @rand_size 32

  @type t :: %__MODULE__{}

  # It is very important to keep the magic link token expiry short,
  # since someone with access to the email may take over the account.
  @magic_link_validity_in_minutes 15
  # D-163: a mailed invitation is read late more often than a sign-in link; it signs nobody in until
  # its page is submitted with a password.
  @invitation_validity_in_days 7
  # D-163: a reset is asked for when the person is there to use it.
  @reset_validity_in_minutes 60
  @change_email_validity_in_days 7
  # A session token lives this long from its issue; a reissue makes a new one, and the session ends
  # at its absolute limit from the sign-in all the same (D-257, `verify_session_token_query/3`).
  @session_validity_in_days 14

  @doc """
  How long a sign-in link works: minutes after it was made. An invitation whose link is handed over
  instead of mailed makes one (D-163).
  """
  @spec magic_link_validity_in_minutes() :: pos_integer()
  def magic_link_validity_in_minutes, do: @magic_link_validity_in_minutes

  @doc "How long a mailed invitation link works: days after it was made (D-163)."
  @spec invitation_validity_in_days() :: pos_integer()
  def invitation_validity_in_days, do: @invitation_validity_in_days

  @doc "How long a link that resets a password works: minutes after it was made (D-163)."
  @spec reset_validity_in_minutes() :: pos_integer()
  def reset_validity_in_minutes, do: @reset_validity_in_minutes

  @doc "How long a session token lives from its issue, and a console session at least: days (D-257)."
  @spec session_validity_in_days() :: pos_integer()
  def session_validity_in_days, do: @session_validity_in_days

  @doc """
  How long the links that confirm a change of address work: days after it was asked for
  (`Ehos.Accounts.EmailChange`).
  """
  @spec change_email_validity_in_days() :: pos_integer()
  def change_email_validity_in_days, do: @change_email_validity_in_days

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "people_tokens" do
    field :token, :binary
    field :context, :string
    field :sent_to, :string
    field :authenticated_at, :utc_datetime
    # D-257: how the person signed in to the session; none for one from before EHOS recorded it.
    field :first_factor, Ecto.Enum, values: Factors.firsts()
    field :second_factor, Ecto.Enum, values: Factors.seconds()
    field :second_factor_at, :utc_datetime
    # D-64: what a session signs in to through EHOS names it, so that ending it ends them. A link
    # that shows the mailbox before a first second factor names the session that asked for it, and
    # works only there (D-257).
    field :sign_in_sid, :string
    belongs_to :person, Ehos.Accounts.Person
    # D-163: the application environment an invitation made through an application takes them to.
    field :application_id, :binary_id
    field :environment_id, :binary_id

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc """
  Builds the token of a new session for `authentication`, a sign-in just made (D-257): the token for
  the browser's session and cookie, and the row that keeps it, with the time of the sign-in and its
  factors. The token is signed where it is stored, so the row keeps it as it is.

  `sign_in_sid` names the session's sign-ins through EHOS: the person's own previous session's,
  when they sign in again over it, or a new one (D-64).
  """
  @spec build_session_token(Authentication.t(), String.t() | nil) :: {binary(), t()}
  def build_session_token(
        %Authentication{person: person, factors: factors, at: at},
        sign_in_sid \\ nil
      ) do
    session_token(%PersonToken{
      person_id: person.id,
      authenticated_at: at,
      first_factor: factors.first,
      second_factor: factors.second,
      second_factor_at: factors.second_at,
      sign_in_sid: sign_in_sid || new_sign_in_sid()
    })
  end

  @doc """
  Builds the token that reissues the live session `row` (D-257): a new token, with the row's person,
  the time of its sign-in and its factors, so a reissue never moves the session's end. It keeps
  the row's sign-ins through EHOS, unless `sign_in_sid` names new ones (D-64): a change of password
  ends those.
  """
  @spec build_reissued_token(t(), String.t() | nil) :: {binary(), t()}
  def build_reissued_token(%PersonToken{context: "session"} = row, sign_in_sid \\ nil) do
    session_token(%PersonToken{
      person_id: row.person_id,
      authenticated_at: row.authenticated_at,
      first_factor: row.first_factor,
      second_factor: row.second_factor,
      second_factor_at: row.second_factor_at,
      sign_in_sid: sign_in_sid || row.sign_in_sid
    })
  end

  defp session_token(%PersonToken{} = row) do
    token = :crypto.strong_rand_bytes(@rand_size)
    # On the clock EhosWeb.PersonAuth measures a session's age with (D-160).
    now = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)
    {token, %PersonToken{row | token: token, context: "session", inserted_at: now}}
  end

  @doc "The factors the session `row` keeps (D-257): one factor for a row from before they were kept."
  @spec factors(t()) :: Factors.t()
  def factors(%PersonToken{first_factor: nil, second_factor: nil}), do: Factors.before_recorded()

  def factors(%PersonToken{} = row),
    do: %Factors{
      first: row.first_factor,
      second: row.second_factor,
      second_at: row.second_factor_at
    }

  @doc """
  When the session whose live token is `row` ends, for a session that lives `limit_seconds` from
  its sign-in (D-257): at that limit, or sooner when the token is not reissued before it expires.
  """
  @spec session_ends_at(t(), pos_integer()) :: DateTime.t()
  def session_ends_at(%PersonToken{} = row, limit_seconds) do
    Enum.min(
      [
        DateTime.add(row.inserted_at, @session_validity_in_days, :day),
        DateTime.add(row.authenticated_at, limit_seconds, :second)
      ],
      DateTime
    )
  end

  @doc "A new identifier for a session's sign-ins through EHOS: 32 random bytes (D-64)."
  @spec new_sign_in_sid() :: String.t()
  def new_sign_in_sid,
    do: Base.url_encode64(:crypto.strong_rand_bytes(@rand_size), padding: false)

  @doc """
  The query for the live session that `token` is the token of, at `now`, for a session that lives
  `limit_seconds` from its sign-in: its person, with the time of the sign-in and its factors, and
  its row.

  A token lives #{@session_validity_in_days} days from its issue, and a session ends `limit_seconds`
  after its sign-in, whatever its reissues (D-257). A disabled person's session is not live.
  """
  @spec verify_session_token_query(binary(), DateTime.t(), pos_integer()) :: Ecto.Query.t()
  def verify_session_token_query(token, now, limit_seconds) do
    from [row, person] in live_session_query(now, limit_seconds),
      where: row.token == ^token,
      select: {person, row}
  end

  @doc """
  The query for the newest live token of the session that `page_token` is a token of, at `now`, for
  a session that lives `limit_seconds` from its sign-in: `page_token` itself, or one a reissue made
  since, as `verify_session_token_query/3` holds each of them live (D-257). A reissue keeps the
  sign-in's time; a new sign-in over the same session shares its `sign_in_sid` but not that time,
  so its token is another session's.
  """
  @spec newest_live_token_query(binary(), DateTime.t(), pos_integer()) :: Ecto.Query.t()
  def newest_live_token_query(page_token, now, limit_seconds) do
    from [token, _person] in live_session_query(now, limit_seconds),
      join: own in PersonToken,
      on:
        own.token == ^page_token and own.context == "session" and
          own.sign_in_sid == token.sign_in_sid and own.authenticated_at == token.authenticated_at,
      order_by: [desc: token.inserted_at],
      limit: 1,
      select: token
  end

  defp live_session_query(now, limit_seconds) do
    issued_after = DateTime.add(now, -@session_validity_in_days, :day)
    signed_in_after = DateTime.add(now, -limit_seconds, :second)

    from token in PersonToken,
      join: person in assoc(token, :person),
      where: token.context == "session",
      where: token.inserted_at > ^issued_after,
      where: token.authenticated_at > ^signed_in_after,
      # Disabling deletes a person's tokens; this refuses any that a race let through.
      where: is_nil(person.disabled_at)
  end

  @doc """
  Builds a token and its hash to be delivered to the person's email.

  The non-hashed token is sent to the person email while the
  hashed part is stored in the database. The original token cannot be reconstructed,
  which means anyone with read-only access to the database cannot directly use
  the token in the application to gain access. Furthermore, if the person changes
  their email in the system, the tokens sent to the previous email are no longer
  valid.

  Users can easily adapt the existing code to provide other types of delivery methods,
  for example, by phone numbers.
  """
  @spec build_email_token(Ehos.Accounts.Person.t(), String.t()) :: {String.t(), t()}
  def build_email_token(person, context) do
    build_hashed_token(person, context, person.email)
  end

  @doc """
  Builds the token of a link that shows the mailbox of `person` before their first second factor
  (D-257), as `build_email_token/2` builds a sign-in link's, for the session `sign_in_sid` that
  asked for it: the link works only in that session.
  """
  @spec build_second_factor_token(Ehos.Accounts.Person.t(), String.t()) :: {String.t(), t()}
  def build_second_factor_token(person, sign_in_sid) when is_binary(sign_in_sid) do
    {encoded, row} = build_hashed_token(person, "second_factor", person.email)
    {encoded, %{row | sign_in_sid: sign_in_sid}}
  end

  @doc """
  Builds an invitation token to mail to the person (D-163), as `build_email_token/2` builds a
  sign-in link's: the encoded token for the link, and the row that holds its hash, with the
  application and environment `target` names, or none.
  """
  @spec build_invitation_token(Ehos.Accounts.Person.t(), {Ecto.UUID.t(), Ecto.UUID.t()} | nil) ::
          {String.t(), t()}
  def build_invitation_token(person, {application_id, environment_id}) do
    {encoded, row} = build_hashed_token(person, "invitation", person.email)
    {encoded, %{row | application_id: application_id, environment_id: environment_id}}
  end

  def build_invitation_token(person, nil),
    do: build_hashed_token(person, "invitation", person.email)

  @doc """
  The query for a valid invitation token's person and row (D-163): within
  `invitation_validity_in_days/0`, sent to the person's present address, and they neither disabled
  nor joined.
  `:error` for a token that is not Base64.
  """
  @spec verify_invitation_token_query(String.t()) :: {:ok, Ecto.Query.t()} | :error
  def verify_invitation_token_query(token) do
    with {:ok, decoded_token} <- Base.url_decode64(token, padding: false) do
      hashed_token = :crypto.hash(@hash_algorithm, decoded_token)

      {:ok,
       from(token in by_token_and_context_query(hashed_token, "invitation"),
         join: person in assoc(token, :person),
         where: token.inserted_at > ago(^@invitation_validity_in_days, "day"),
         where: token.sent_to == person.email,
         where: is_nil(person.disabled_at),
         # An invitation is for someone who has not joined: one that a race let a joined person
         # keep sets no password of theirs.
         where: is_nil(person.confirmed_at),
         select: {person, token}
       )}
    end
  end

  @doc """
  The query for a valid reset token's person and row (D-163): within `reset_validity_in_minutes/0`,
  sent to the person's present address, and they neither disabled nor yet to join, since someone
  who has not joined is mailed an invitation instead. `:error` for a token that is not Base64.
  """
  @spec verify_reset_token_query(String.t()) :: {:ok, Ecto.Query.t()} | :error
  def verify_reset_token_query(token) do
    with {:ok, decoded_token} <- Base.url_decode64(token, padding: false) do
      hashed_token = :crypto.hash(@hash_algorithm, decoded_token)

      {:ok,
       from(token in by_token_and_context_query(hashed_token, "reset"),
         join: person in assoc(token, :person),
         where: token.inserted_at > ago(^@reset_validity_in_minutes, "minute"),
         where: token.sent_to == person.email,
         where: is_nil(person.disabled_at),
         where: not is_nil(person.confirmed_at),
         select: {person, token}
       )}
    end
  end

  @doc """
  The query for the row of a valid link that shows the mailbox of `person_id` before their first
  second factor (D-257): within `magic_link_validity_in_minutes/0`, made for that person, and sent
  to their present address, which they did not disable. `:error` for a token that is not Base64.
  The row names the session that asked for the link in `sign_in_sid`, which the caller compares
  with the session in use: a link opened in another session is refused, and told apart from one
  that is not valid.
  """
  @spec verify_second_factor_token_query(String.t(), Ecto.UUID.t()) ::
          {:ok, Ecto.Query.t()} | :error
  def verify_second_factor_token_query(token, person_id) when is_binary(token) do
    with {:ok, decoded_token} <- Base.url_decode64(token, padding: false) do
      hashed_token = :crypto.hash(@hash_algorithm, decoded_token)

      {:ok,
       from(token in by_token_and_context_query(hashed_token, "second_factor"),
         join: person in assoc(token, :person),
         where: token.person_id == ^person_id,
         where: token.inserted_at > ago(^@magic_link_validity_in_minutes, "minute"),
         where: token.sent_to == person.email,
         where: is_nil(person.disabled_at),
         select: token
       )}
    end
  end

  def verify_second_factor_token_query(_token, _person_id), do: :error

  defp build_hashed_token(person, context, sent_to) do
    token = :crypto.strong_rand_bytes(@rand_size)
    hashed_token = :crypto.hash(@hash_algorithm, token)

    {Base.url_encode64(token, padding: false),
     %PersonToken{
       token: hashed_token,
       context: context,
       sent_to: sent_to,
       person_id: person.id
     }}
  end

  @doc """
  Checks if the token is valid and returns its underlying lookup query.

  If found, the query returns a tuple of the form `{person, token}`.

  The given token is valid if it matches its hashed counterpart in the
  database. This function also checks whether the token has expired. The context
  of a magic link token is always "login".
  """
  @spec verify_magic_link_token_query(String.t()) :: {:ok, Ecto.Query.t()} | :error
  def verify_magic_link_token_query(token) do
    case Base.url_decode64(token, padding: false) do
      {:ok, decoded_token} ->
        hashed_token = :crypto.hash(@hash_algorithm, decoded_token)

        query =
          from token in by_token_and_context_query(hashed_token, "login"),
            join: person in assoc(token, :person),
            where: token.inserted_at > ago(^@magic_link_validity_in_minutes, "minute"),
            where: token.sent_to == person.email,
            where: is_nil(person.disabled_at),
            select: {person, token}

        {:ok, query}

      :error ->
        :error
    end
  end

  @doc """
  The query for the id of the person a sign-in, invitation or reset link was sent to, whether or not it is
  still valid: expired, or sent to an address they have since changed. A token that was used, or deleted
  when they were disabled, is not found.
  """
  @spec magic_link_person_id_query(String.t()) :: {:ok, Ecto.Query.t()} | :error
  def magic_link_person_id_query(token) do
    with {:ok, decoded_token} <- Base.url_decode64(token, padding: false) do
      hashed_token = :crypto.hash(@hash_algorithm, decoded_token)

      {:ok,
       from(t in PersonToken,
         where: t.token == ^hashed_token and t.context in ["login", "invitation", "reset"],
         select: t.person_id
       )}
    end
  end

  defp by_token_and_context_query(token, context) do
    from PersonToken, where: [token: ^token, context: ^context]
  end
end
