defmodule Ehos.Accounts.SecondFactor.Notice do
  @moduledoc """
  A change to a person's second factors that the console tells them at their next sign-in, where
  the installation sends no mail (D-257). It names the change, never a secret, and is gone once
  shown.
  """

  use Ecto.Schema

  @typedoc "A change to a person's second factors, as a mail or a notice names it."
  @type change ::
          :added
          | :removed
          | :passkey_added
          | :passkey_removed
          | :recovery_codes
          | :removed_by_manager
          | :count_again
          | :removed_on_server

  @type t :: %__MODULE__{}

  @changes [
    :added,
    :removed,
    :passkey_added,
    :passkey_removed,
    :recovery_codes,
    :removed_by_manager,
    :count_again,
    :removed_on_server
  ]

  @own_changes [:added, :removed, :passkey_added, :passkey_removed, :recovery_codes]

  @doc """
  The changes that a person makes to their own second factors, signed in as themselves: one they
  did not make asks them to set a new password.
  """
  @spec own_changes() :: [change()]
  def own_changes, do: @own_changes

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "second_factor_notices" do
    belongs_to :person, Ehos.Accounts.Person
    field :change, Ecto.Enum, values: @changes

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc "The changes a notice can name."
  @spec changes() :: [change()]
  def changes, do: @changes
end
