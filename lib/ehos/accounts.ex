defmodule Ehos.Accounts do
  @moduledoc """
  The Accounts context.
  """

  import Ecto.Query, warn: false
  alias Ehos.Repo

  alias Ehos.Accounts.{Person, PersonNotifier, PersonToken, Principal, Scope}

  ## Database getters

  @doc """
  Gets a person by email.

  ## Examples

      iex> get_person_by_email("foo@example.com")
      %Person{}

      iex> get_person_by_email("unknown@example.com")
      nil

  """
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
  def get_person_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    person = Repo.get_by(Person, email: email)
    if Person.valid_password?(person, password), do: person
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
  def get_person!(id), do: Repo.get!(Person, id)

  @doc """
  Lists every person, invited or joined, in the order of their email, for a caller who holds
  `ehos.people.manage` (D-31).
  """
  @spec list_people(Scope.t() | nil) :: {:ok, [Person.t()]} | {:error, :forbidden}
  def list_people(scope) do
    if Ehos.Authority.allowed?(scope && scope.person, "ehos.people.manage", :platform) do
      {:ok, Repo.all(from p in Person, order_by: p.email)}
    else
      {:error, :forbidden}
    end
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
  lifetime. Signing in with it confirms them, as it does after the generated registration.
  """
  @spec invite_person(String.t()) :: {:ok, Person.t(), String.t()} | {:error, Ecto.Changeset.t()}
  def invite_person(email) when is_binary(email) do
    with {:ok, person} <- fetch_or_register_person(email) do
      {encoded_token, person_token} = PersonToken.build_email_token(person, "login")
      Repo.insert!(person_token)
      {:ok, person, encoded_token}
    end
  end

  defp fetch_or_register_person(email) do
    case get_person_by_email(email) do
      %Person{} = person -> {:ok, person}
      nil -> register_person(%{email: email})
    end
  end

  ## Settings

  @doc """
  Checks whether the person is in sudo mode.

  The person is in sudo mode when the last authentication was done no further
  than 20 minutes ago. The limit can be given as second argument in minutes.
  """
  def sudo_mode?(person, minutes \\ -20)

  def sudo_mode?(%Person{authenticated_at: ts}, minutes) when is_struct(ts, DateTime) do
    DateTime.after?(ts, DateTime.utc_now() |> DateTime.add(minutes, :minute))
  end

  def sudo_mode?(_person, _minutes), do: false

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the person email.

  See `Ehos.Accounts.Person.email_changeset/3` for a list of supported options.

  ## Examples

      iex> change_person_email(person)
      %Ecto.Changeset{data: %Person{}}

  """
  def change_person_email(person, attrs \\ %{}, opts \\ []) do
    Person.email_changeset(person, attrs, opts)
  end

  @doc """
  Updates the person email using the given token.

  If the token matches, the person email is updated and the token is deleted.
  """
  def update_person_email(person, token) do
    context = "change:#{person.email}"

    Repo.transact(fn ->
      with {:ok, query} <- PersonToken.verify_change_email_token_query(token, context),
           %PersonToken{sent_to: email} <- Repo.one(query),
           {:ok, person} <- Repo.update(Person.email_changeset(person, %{email: email})),
           {_count, _result} <-
             Repo.delete_all(from(PersonToken, where: [person_id: ^person.id, context: ^context])) do
        {:ok, person}
      else
        _ -> {:error, :transaction_aborted}
      end
    end)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the person password.

  See `Ehos.Accounts.Person.password_changeset/3` for a list of supported options.

  ## Examples

      iex> change_person_password(person)
      %Ecto.Changeset{data: %Person{}}

  """
  def change_person_password(person, attrs \\ %{}, opts \\ []) do
    Person.password_changeset(person, attrs, opts)
  end

  @doc """
  Updates the person password.

  Returns a tuple with the updated person, as well as a list of expired tokens.

  ## Examples

      iex> update_person_password(person, %{password: ...})
      {:ok, {%Person{}, [...]}}

      iex> update_person_password(person, %{password: "too short"})
      {:error, %Ecto.Changeset{}}

  """
  def update_person_password(person, attrs) do
    person
    |> Person.password_changeset(attrs)
    |> update_person_and_delete_all_tokens()
  end

  ## Session

  @doc """
  Generates a session token.
  """
  def generate_person_session_token(person) do
    {token, person_token} = PersonToken.build_session_token(person)
    Repo.insert!(person_token)
    token
  end

  @doc """
  Gets the person with the given signed token.

  If the token is valid `{person, token_inserted_at}` is returned, otherwise `nil` is returned.
  """
  def get_person_by_session_token(token) do
    {:ok, query} = PersonToken.verify_session_token_query(token)
    Repo.one(query)
  end

  @doc """
  Gets the person with the given magic link token.
  """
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
  """
  def login_person_by_magic_link(token) do
    {:ok, query} = PersonToken.verify_magic_link_token_query(token)

    case Repo.one(query) do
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
        |> update_person_and_delete_all_tokens()

      {person, token} ->
        Repo.delete!(token)
        {:ok, {person, []}}

      nil ->
        {:error, :not_found}
    end
  end

  @doc ~S"""
  Delivers the update email instructions to the given person.

  ## Examples

      iex> deliver_person_update_email_instructions(person, current_email, &url(~p"/people/settings/confirm-email/#{&1}"))
      {:ok, %{to: ..., body: ...}}

  """
  def deliver_person_update_email_instructions(
        %Person{} = person,
        current_email,
        update_email_url_fun
      )
      when is_function(update_email_url_fun, 1) do
    {encoded_token, person_token} =
      PersonToken.build_email_token(person, "change:#{current_email}")

    Repo.insert!(person_token)
    PersonNotifier.deliver_update_email_instructions(person, update_email_url_fun.(encoded_token))
  end

  @doc """
  Delivers the magic link login instructions to the given person.
  """
  def deliver_login_instructions(%Person{} = person, magic_link_url_fun)
      when is_function(magic_link_url_fun, 1) do
    {encoded_token, person_token} = PersonToken.build_email_token(person, "login")
    Repo.insert!(person_token)
    PersonNotifier.deliver_login_instructions(person, magic_link_url_fun.(encoded_token))
  end

  @doc """
  Deletes the signed token with the given context.
  """
  def delete_person_session_token(token) do
    Repo.delete_all(from(PersonToken, where: [token: ^token, context: "session"]))
    :ok
  end

  ## Token helper

  defp update_person_and_delete_all_tokens(changeset) do
    Repo.transact(fn ->
      with {:ok, person} <- Repo.update(changeset) do
        tokens_to_expire = Repo.all_by(PersonToken, person_id: person.id)

        Repo.delete_all(
          from(t in PersonToken, where: t.id in ^Enum.map(tokens_to_expire, & &1.id))
        )

        {:ok, {person, tokens_to_expire}}
      end
    end)
  end
end
