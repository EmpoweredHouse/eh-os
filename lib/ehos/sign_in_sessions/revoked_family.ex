defmodule Ehos.SignInSessions.RevokedFamily do
  @moduledoc """
  A family of refresh tokens revoked for good, because one of them was used twice or the sign-in
  ended: no token is inserted into it again (`c:Attesto.RefreshStore.revoke_family/1`).
  """

  use Ecto.Schema

  @primary_key {:family_id, :string, autogenerate: false}
  schema "sign_in_revoked_families" do
    field :revoked_at, :utc_datetime_usec, read_after_writes: true
  end

  @type t :: %__MODULE__{}
end
