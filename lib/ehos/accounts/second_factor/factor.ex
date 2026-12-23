defmodule Ehos.Accounts.SecondFactor.Factor do
  @moduledoc """
  A second factor of a person (D-257): its kind, the name the person gave it and, for a code from
  an app, the secret the phone shares with EHOS, encrypted, and the time step of the last code
  accepted. A later kind is a new value of `kind`.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Accounts.SecondFactor.EncryptedBinary

  @name_length 60

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "second_factors" do
    belongs_to :person, Ehos.Accounts.Person
    field :kind, Ecto.Enum, values: [:totp]
    field :name, :string
    field :totp_secret, EncryptedBinary, redact: true
    # The 30-second step (Unix seconds divided by 30) of the last code accepted: no code of this
    # step or an earlier one is accepted again.
    field :totp_last_step, :integer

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
