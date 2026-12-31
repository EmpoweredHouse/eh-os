defmodule Ehos.Accounts.Person do
  @moduledoc """
  A person who signs in to the console: their address, name, password hash and whether they are
  confirmed or disabled. Its changesets validate what a person sets; `Ehos.Accounts` writes it.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  # D-37: the id is the person's principal's id, set by Ehos.Accounts when both are inserted.
  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id
  schema "people" do
    field :email, :string
    # D-80: optional, as the person wants to be shown; never a key, which is the id.
    field :name, :string
    field :password, :string, virtual: true, redact: true
    # Given with a change of one's own password in the settings, never stored.
    field :current_password, :string, virtual: true, redact: true
    field :hashed_password, :string, redact: true
    field :confirmed_at, :utc_datetime
    # Set by Ehos.Accounts.disable_person/2, never cast.
    field :disabled_at, :utc_datetime
    # D-89: set whenever the person's terminals are signed out, never cast from input.
    field :terminals_signed_out_at, :utc_datetime_usec
    # D-257: set when someone else removed the person's second factors, never cast; until a new
    # password clears it, no sign-in starts a session.
    field :new_password_required_at, :utc_datetime
    field :authenticated_at, :utc_datetime, virtual: true
    # D-257: how the person signed in to the session that read them, as its row keeps it.
    field :factors, :any, virtual: true

    timestamps(type: :utc_datetime)
  end

  @doc """
  A person changeset for registering or changing the email.

  It requires the email to change otherwise an error is added.

  ## Options

    * `:validate_unique` - Set to false if you don't want to validate the
      uniqueness of the email, useful when displaying live validations.
      Defaults to `true`.
  """
  @spec email_changeset(t(), map(), keyword()) :: Ecto.Changeset.t()
  def email_changeset(person, attrs, opts \\ []) do
    person
    |> cast(attrs, [:email])
    |> validate_email(opts)
  end

  defp validate_email(changeset, opts) do
    changeset =
      changeset
      |> validate_required([:email])
      |> validate_format(:email, ~r/^[^@,;\s]+@[^@,;\s]+$/,
        message: "must have the @ sign and no spaces"
      )
      # Counted in code points: one grapheme can hold any number of them.
      |> validate_length(:email, max: 160, count: :codepoints)

    if Keyword.get(opts, :validate_unique, true) do
      changeset
      |> unsafe_validate_unique(:email, Ehos.Repo)
      |> unique_constraint(:email)
      |> validate_email_changed()
    else
      changeset
    end
  end

  defp validate_email_changed(changeset) do
    if get_field(changeset, :email) && get_change(changeset, :email) == nil do
      add_error(changeset, :email, "did not change")
    else
      changeset
    end
  end

  @doc """
  A person changeset for changing the password.

  It is important to validate the length of the password, as long passwords may
  be very expensive to hash for certain algorithms.

  ## Options

    * `:hash_password` - Hashes the password so it can be stored securely
      in the database and ensures the password field is cleared to prevent
      leaks in the logs. If password hashing is not needed and clearing the
      password field is not desired (like when using this changeset for
      validations on a LiveView form), this option can be set to `false`.
      Defaults to `true`.
  """
  @spec password_changeset(t() | Ecto.Changeset.t(), map(), keyword()) :: Ecto.Changeset.t()
  def password_changeset(person, attrs, opts \\ []) do
    person
    |> cast(attrs, [:password])
    |> validate_confirmation(:password, message: "does not match password")
    |> validate_password(opts)
  end

  @doc """
  A person changeset for a change of their own password in the settings: the new password, as
  `password_changeset/3` validates it, and the current password when the person has one. It
  checks that the current password is given, not that it is correct: `Ehos.Accounts` checks it,
  within the limit of wrong passwords. It takes the options of `password_changeset/3`.
  """
  @spec own_password_changeset(t(), map(), keyword()) :: Ecto.Changeset.t()
  def own_password_changeset(person, attrs, opts \\ []) do
    person
    |> cast(attrs, [:current_password])
    |> current_password_required(person)
    |> password_changeset(attrs, opts)
    # Before the hash too, so that a form refused for its length is refused before the limit of
    # wrong current passwords, as every other refusal of the form is.
    |> validate_length(:password, max: 72, count: :bytes)
  end

  defp current_password_required(changeset, %__MODULE__{hashed_password: nil}), do: changeset

  defp current_password_required(changeset, _person),
    do: validate_required(changeset, [:current_password])

  defp validate_password(changeset, opts) do
    changeset
    |> validate_required([:password])
    |> refuse_nul_password()
    |> validate_length(:password, min: 12, max: 72)
    # Examples of additional password validation:
    # |> validate_format(:password, ~r/[a-z]/, message: "at least one lower case character")
    # |> validate_format(:password, ~r/[A-Z]/, message: "at least one upper case character")
    # |> validate_format(:password, ~r/[!?@#$%^&*_0-9]/, message: "at least one digit or punctuation character")
    |> maybe_hash_password(opts)
  end

  # bcrypt reads a password only up to its first NUL and ignores the rest: "\0" and twelve
  # characters would hash as the empty password, and "secret\0…" as "secret".
  defp refuse_nul_password(changeset) do
    validate_change(changeset, :password, fn :password, password ->
      if nul?(password), do: [password: "must not contain a NUL character"], else: []
    end)
  end

  defp nul?(password), do: String.contains?(password, <<0>>)

  defp maybe_hash_password(changeset, opts) do
    hash_password? = Keyword.get(opts, :hash_password, true)
    password = get_change(changeset, :password)

    if hash_password? && password && changeset.valid? do
      changeset
      # If using Bcrypt, then further validate it is at most 72 bytes long
      |> validate_length(:password, max: 72, count: :bytes)
      # Hashing could be done with `Ecto.Changeset.prepare_changes/2`, but that
      # would keep the database transaction open longer and hurt performance.
      |> put_change(:hashed_password, Bcrypt.hash_pwd_salt(password))
      |> delete_change(:password)
    else
      changeset
    end
  end

  @doc """
  Confirms the account by setting `confirmed_at`.
  """
  @spec confirm_changeset(t()) :: Ecto.Changeset.t()
  def confirm_changeset(person) do
    now = DateTime.utc_now(:second)
    change(person, confirmed_at: now)
  end

  @doc """
  The person as another person reads them: their name and address, or the address alone.
  """
  @spec display_name(t()) :: String.t()
  def display_name(%__MODULE__{name: name, email: email}) when is_binary(name) and name != "",
    do: "#{name} (#{email})"

  def display_name(%__MODULE__{email: email}), do: email

  @doc """
  A person changeset for their name (D-80): trimmed, empty as none, and a label by D-75's rule.
  """
  @spec name_changeset(t(), map()) :: Ecto.Changeset.t()
  def name_changeset(person, attrs) do
    person
    |> cast(attrs, [:name], empty_values: [])
    |> update_change(:name, &blank_as_nil/1)
    |> Ehos.Text.validate_label(:name)
    |> check_constraint(:name, name: :name_length, message: "is too long")
  end

  defp blank_as_nil(name) when is_binary(name) do
    case String.trim(name) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_as_nil(name), do: name

  @doc """
  Disables the person, from now, or re-enables them with `nil`.
  """
  @spec disabled_changeset(t(), DateTime.t() | nil) :: Ecto.Changeset.t()
  def disabled_changeset(person, disabled_at), do: change(person, disabled_at: disabled_at)

  @doc "Whether the person has been disabled."
  @spec disabled?(t()) :: boolean()
  def disabled?(%__MODULE__{disabled_at: disabled_at}), do: not is_nil(disabled_at)

  @doc """
  Verifies the password.

  If there is no person or the person doesn't have a password, we call
  `Bcrypt.no_user_verify/0` to avoid timing attacks.

  A password holding a NUL matches nothing, in the same time: bcrypt would read it only up to the
  NUL, so "\0" would match a password set as "\0" and twelve characters before such passwords were
  refused.
  """
  @spec valid_password?(t() | nil, String.t()) :: boolean()
  def valid_password?(%Ehos.Accounts.Person{hashed_password: hashed_password}, password)
      when is_binary(hashed_password) and byte_size(password) > 0 do
    if nul?(password) do
      Bcrypt.no_user_verify()
      false
    else
      Bcrypt.verify_pass(password, hashed_password)
    end
  end

  def valid_password?(_, _) do
    Bcrypt.no_user_verify()
    false
  end
end
