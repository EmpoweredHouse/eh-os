defmodule Ehos.Accounts.SecondFactor.Factor do
  @moduledoc """
  A second factor of a person (D-257): its kind, the name the person gave it and, for a code from
  an app, the secret the phone shares with EHOS, encrypted, and the time step of the last code
  accepted. For a passkey, it holds the passkey's id, its public key and the count of signatures
  its authenticator last gave, and no secret.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Accounts.SecondFactor.{CoseKey, EncryptedBinary}

  @name_length 60

  @type t :: %__MODULE__{}

  @typedoc "The kind of a second factor: a code from an app on a phone, or a passkey."
  @type kind :: :totp | :passkey

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "second_factors" do
    belongs_to :person, Ehos.Accounts.Person
    field :kind, Ecto.Enum, values: [:totp, :passkey]
    field :name, :string
    field :totp_secret, EncryptedBinary, redact: true
    # The 30-second step (Unix seconds divided by 30) of the last code accepted: no code of this
    # step or an earlier one is accepted again.
    field :totp_last_step, :integer
    field :passkey_credential_id, :binary
    field :passkey_public_key, CoseKey, redact: true
    field :passkey_sign_count, :integer
    # The person's handle that the authenticator keeps with the passkey: the person's id.
    field :passkey_user_handle, :binary
    field :passkey_aaguid, :binary
    field :passkey_transports, {:array, :string}, default: []

    timestamps(type: :utc_datetime_usec)
  end

  @doc """
  A new code from an app for `person`, named by `attrs`' `name`, with `secret` and the step of the
  code it was added with.
  """
  @spec totp_changeset(Ehos.Accounts.Person.t(), map(), binary(), integer()) ::
          Ecto.Changeset.t()
  def totp_changeset(person, attrs, secret, step) do
    %__MODULE__{person_id: person.id, kind: :totp, totp_secret: secret, totp_last_step: step}
    |> name_changeset(attrs)
  end

  @doc """
  A new passkey for `person`, named by `attrs`' `name`, from `credential`, the data of a
  registration that `Ehos.Accounts.SecondFactor.Passkey.registered/3` checked. A passkey that a
  factor holds already is refused on `passkey_credential_id`.
  """
  @spec passkey_changeset(Ehos.Accounts.Person.t(), map(), map()) :: Ecto.Changeset.t()
  def passkey_changeset(person, attrs, credential) do
    %__MODULE__{
      person_id: person.id,
      kind: :passkey,
      passkey_credential_id: credential.credential_id,
      passkey_public_key: credential.public_key,
      passkey_sign_count: credential.sign_count,
      passkey_user_handle: credential.user_handle,
      passkey_aaguid: credential.aaguid,
      passkey_transports: credential.transports
    }
    |> name_changeset(attrs)
    |> unique_constraint(:passkey_credential_id)
  end

  @doc "The longest name a factor may have."
  @spec name_length() :: pos_integer()
  def name_length, do: @name_length

  @doc "A new name for `factor`, from `attrs`' `name`."
  @spec name_changeset(t() | Ecto.Changeset.t(), map()) :: Ecto.Changeset.t()
  def name_changeset(factor, attrs) do
    factor
    |> cast(attrs, [:name])
    |> update_change(:name, &trim/1)
    |> validate_required([:name])
    |> validate_length(:name, max: @name_length)
  end

  defp trim(name) when is_binary(name), do: String.trim(name)
  defp trim(nil), do: nil
end
