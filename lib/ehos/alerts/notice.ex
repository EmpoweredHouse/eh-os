defmodule Ehos.Alerts.Notice do
  @moduledoc """
  When a kind of alert was last logged and mailed, for the whole installation (D-263), so its
  servers together send at most one mail of a kind in an hour.
  """

  use Ecto.Schema

  import Ecto.Query

  alias Ehos.Repo

  @typedoc "What an alert is about."
  @type kind :: :restart | :refusals | :role_changes

  @type t :: %__MODULE__{}

  @hour 3600
  # A server that stopped while it mailed gives the claim up after this.
  @claim 10 * 60

  @primary_key {:kind, Ecto.Enum, values: [:restart, :refusals, :role_changes]}
  schema "alert_notices" do
    field :logged_at, :utc_datetime_usec
    field :mailed_at, :utc_datetime_usec
    field :claimed_at, :utc_datetime_usec
  end

  @doc "The notice of `kind`, made when there is none."
  @spec get(kind()) :: t()
  def get(kind) do
    _inserted = Repo.insert_all(__MODULE__, [%{kind: kind}], on_conflict: :nothing)
    Repo.get!(__MODULE__, kind)
  end

  @doc "Whether the caller logs `notice` at `now`: false when another server logged it meanwhile."
  @spec log?(t(), DateTime.t()) :: boolean()
  def log?(%__MODULE__{kind: kind, logged_at: seen}, now) do
    since =
      if seen, do: dynamic([n], n.logged_at == ^seen), else: dynamic([n], is_nil(n.logged_at))

    set?(from(n in __MODULE__, where: n.kind == ^kind, where: ^since), logged_at: now)
  end

  @doc """
  Whether the caller mails `kind` at `now`: no mail of it was sent within the hour, and no other
  server is sending one. Whoever gets true answers with `mailed/2` or `not_mailed/2`, with the same
  `now`.
  """
  @spec claim?(kind(), DateTime.t()) :: boolean()
  def claim?(kind, now) do
    hour_ago = DateTime.add(now, -@hour)
    given_up = DateTime.add(now, -@claim)

    set?(
      from(n in __MODULE__,
        where: n.kind == ^kind,
        where: is_nil(n.mailed_at) or n.mailed_at <= ^hour_ago,
        where: is_nil(n.claimed_at) or n.claimed_at <= ^given_up
      ),
      claimed_at: now
    )
  end

  @doc """
  Writes that a mail of `kind`, claimed at `now` and with what was known then, was accepted by the
  relay. The mail counts also when another server took the claim over meanwhile; that server gives
  its own claim back.
  """
  @spec mailed(kind(), DateTime.t()) :: :ok
  def mailed(kind, now) do
    earlier =
      from n in __MODULE__,
        where: n.kind == ^kind,
        where: is_nil(n.mailed_at) or n.mailed_at < ^now

    _updated = Repo.update_all(earlier, set: [mailed_at: now])
    not_mailed(kind, now)
  end

  @doc """
  Gives the claim of `kind` made at `now` back: no message was accepted, and the next minute tries
  again. Nothing when another server took it over meanwhile.
  """
  @spec not_mailed(kind(), DateTime.t()) :: :ok
  def not_mailed(kind, now) do
    own = from n in __MODULE__, where: n.kind == ^kind and n.claimed_at == ^now
    _updated = Repo.update_all(own, set: [claimed_at: nil])
    :ok
  end

  # The row's own state decides between two servers.
  defp set?(query, changes), do: match?({1, _rows}, Repo.update_all(query, set: changes))
end
