defmodule Ehos.Alerts.RoleChangesNotice do
  @moduledoc """
  When many role changes through one application in one environment were last logged and mailed
  (D-267). Each application is told alone, so telling of one resets the count of no other.
  """

  use Ecto.Schema

  import Ecto.Query

  alias Ehos.Repo

  @typedoc "An application in an environment, by their ids."
  @type place :: {Ecto.UUID.t(), Ecto.UUID.t()}

  @type t :: %__MODULE__{}

  @primary_key false
  schema "role_changes_notices" do
    field :application_id, :binary_id, primary_key: true
    field :environment_id, :binary_id, primary_key: true
    field :logged_at, :utc_datetime_usec
    field :mailed_at, :utc_datetime_usec
  end

  @doc "The notices there are, by place."
  @spec all() :: %{place() => t()}
  def all, do: Map.new(Repo.all(__MODULE__), &{{&1.application_id, &1.environment_id}, &1})

  @doc """
  Whether the caller logs `place` at `now`, `seen` being when it was last logged as far as the
  caller read: false when another server logged it meanwhile.
  """
  @spec log?(place(), DateTime.t() | nil, DateTime.t()) :: boolean()
  def log?(place, seen, now) do
    since =
      if seen, do: dynamic([n], n.logged_at == ^seen), else: dynamic([n], is_nil(n.logged_at))

    unchanged = from n in __MODULE__, where: ^since, update: [set: [logged_at: ^now]]
    match?({1, _rows}, put([place], :logged_at, now, unchanged))
  end

  @doc """
  Writes that the mail of `now`, which told of `places`, was accepted by the relay. A later mail's
  time stays: the relay can accept this one after it.
  """
  @spec mailed([place()], DateTime.t()) :: :ok
  def mailed(places, now) do
    earlier =
      from n in __MODULE__,
        where: is_nil(n.mailed_at) or n.mailed_at < ^now,
        update: [set: [mailed_at: ^now]]

    _written = put(places, :mailed_at, now, earlier)
    :ok
  end

  @doc "Forgets the notices from before `time`, which hold nothing back any more."
  @spec forget(DateTime.t()) :: :ok
  def forget(time) do
    _deleted =
      Repo.delete_all(
        from n in __MODULE__,
          where: is_nil(n.logged_at) or n.logged_at < ^time,
          where: is_nil(n.mailed_at) or n.mailed_at < ^time
      )

    :ok
  end

  defp put(places, field, now, on_conflict) do
    rows =
      for {application_id, environment_id} <- places,
          do: %{
            :application_id => application_id,
            :environment_id => environment_id,
            field => now
          }

    Repo.insert_all(__MODULE__, rows,
      on_conflict: on_conflict,
      conflict_target: [:application_id, :environment_id]
    )
  end
end
