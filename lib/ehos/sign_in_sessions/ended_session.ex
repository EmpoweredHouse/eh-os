defmodule Ehos.SignInSessions.EndedSession do
  @moduledoc """
  A browser's session at EHOS that has ended (D-64, *Signing out*): kept for as long as a sign-in
  can live, so that a code exchange or a renewal under way when it ended is refused when it
  reaches its transaction.
  """

  use Ecto.Schema

  @primary_key {:sid, :string, autogenerate: false}
  schema "sign_in_ended_sessions" do
    field :ended_at, :integer
  end

  @type t :: %__MODULE__{}
end
