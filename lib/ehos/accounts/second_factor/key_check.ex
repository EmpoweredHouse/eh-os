defmodule Ehos.Accounts.SecondFactor.KeyCheck do
  @moduledoc """
  The one row that tells whether the key of second factors in use is the one the database's
  secrets were written with (D-257): a fixed text, encrypted with the key when the first phone was
  added. Under another key it does not decrypt, and EHOS adds no phone, which that key alone could
  read.
  """

  use Ecto.Schema

  alias Ehos.Accounts.SecondFactor.EncryptedBinary

  @type t :: %__MODULE__{}

  @text "EHOS second factor key"

  @primary_key {:id, :boolean, autogenerate: false}
  schema "second_factor_key_checks" do
    field :check, EncryptedBinary, redact: true

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc "The row for the key in use."
  @spec new() :: t()
  def new, do: %__MODULE__{id: true, check: @text}

  @doc "Whether `check` was written with the key in use."
  @spec matches?(t()) :: boolean()
  def matches?(%__MODULE__{check: check}), do: check == @text
end
