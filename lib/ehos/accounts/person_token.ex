defmodule Ehos.Accounts.PersonToken do
  @moduledoc """
  A token a person holds: a browser session's, or the hash of a link mailed to them (sign-in,
  invitation, password reset, email change). Builds each kind and the query that finds a valid one.
  """

  use Ecto.Schema
  import Ecto.Query
  alias Ehos.Accounts.PersonToken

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

  @doc "How long a link that confirms a new address works: days after it was made."
  @spec change_email_validity_in_days() :: pos_integer()
  def change_email_validity_in_days, do: @change_email_validity_in_days

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "people_tokens" do
    field :token, :binary
    field :context, :string
    field :sent_to, :string
    field :authenticated_at, :utc_datetime
    # D-64: what a session signs in to through EHOS names it, so that ending it ends them.
    field :sign_in_sid, :string
    belongs_to :person, Ehos.Accounts.Person
    # D-163: the application environment an invitation made through an application takes them to.
    field :application_id, :binary_id
    field :environment_id, :binary_id

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc """
  Generates a token that will be stored in a signed place,
  such as session or cookie. As they are signed, those
  tokens do not need to be hashed.

  The reason why we store session tokens in the database, even
  though Phoenix already provides a session cookie, is because
  Phoenix's default session cookies are not persisted, they are
  simply signed and potentially encrypted. This means they are
  valid indefinitely, unless you change the signing/encryption
  salt.

  Therefore, storing them allows individual person
  sessions to be expired. The token system can also be extended
  to store additional data, such as the device used for logging in.
  You could then use this information to display all valid sessions
  and devices in the UI and allow users to explicitly expire any
  session they deem invalid.
  """
  @spec build_session_token(Ehos.Accounts.Person.t(), String.t() | nil) :: {binary(), t()}
  def build_session_token(person, sign_in_sid \\ nil) do
    token = :crypto.strong_rand_bytes(@rand_size)
    # On the clock EhosWeb.PersonAuth measures a session's age with (D-160).
    now = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)
    dt = person.authenticated_at || now

    {token,
     %PersonToken{
       token: token,
       context: "session",
       person_id: person.id,
       authenticated_at: dt,
       inserted_at: now,
       sign_in_sid: sign_in_sid || new_sign_in_sid()
     }}
  end

  @doc "A new identifier for a session's sign-ins through EHOS: 32 random bytes (D-64)."
  @spec new_sign_in_sid() :: String.t()
  def new_sign_in_sid,
    do: Base.url_encode64(:crypto.strong_rand_bytes(@rand_size), padding: false)

  @doc """
  Checks if the token is valid and returns its underlying lookup query.

  The query returns the person found by the token, if any, along with the token's creation time.

  The token is valid if it matches the value in the database and it has
  not expired (after @session_validity_in_days).
  """
  @spec verify_session_token_query(binary()) :: {:ok, Ecto.Query.t()}
  def verify_session_token_query(token) do
    query =
      from token in by_token_and_context_query(token, "session"),
        join: person in assoc(token, :person),
        where: token.inserted_at > ago(@session_validity_in_days, "day"),
        # Disabling deletes a person's tokens; this refuses any that a race let through.
        where: is_nil(person.disabled_at),
        select: {%{person | authenticated_at: token.authenticated_at}, token.inserted_at}

    {:ok, query}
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

  @doc """
  Checks if the token is valid and returns its underlying lookup query.

  The query returns the person_token found by the token, if any.

  This is used to validate requests to change the person
  email.
  The given token is valid if it matches its hashed counterpart in the
  database and if it has not expired (after @change_email_validity_in_days).
  The context must always start with "change:".
  """
  @spec verify_change_email_token_query(String.t(), String.t()) :: {:ok, Ecto.Query.t()} | :error
  def verify_change_email_token_query(token, "change:" <> _ = context) do
    case Base.url_decode64(token, padding: false) do
      {:ok, decoded_token} ->
        hashed_token = :crypto.hash(@hash_algorithm, decoded_token)

        query =
          from token in by_token_and_context_query(hashed_token, context),
            where: token.inserted_at > ago(@change_email_validity_in_days, "day")

        {:ok, query}

      :error ->
        :error
    end
  end

  defp by_token_and_context_query(token, context) do
    from PersonToken, where: [token: ^token, context: ^context]
  end
end
