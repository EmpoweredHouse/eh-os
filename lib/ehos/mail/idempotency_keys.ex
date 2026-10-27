defmodule Ehos.Mail.IdempotencyKeys do
  @moduledoc """
  The keys a workload names its mail calls with (D-147), in `mail_idempotency_keys`, which every
  node of the governance plane shares.

  `claim/3` takes a key for a call, or says what an earlier call with it came to; `finish/2`
  keeps what the call sent, and `release/1` gives the key back for a call refused after it took
  it. A key is remembered for 24 hours from its first call; past that, a call takes it over, and
  `prune/0`, which `Ehos.SignIn.Pruner` calls on a schedule, deletes it.
  """

  import Ecto.Query, only: [from: 2]

  alias Ehos.Mail.IdempotencyKey
  alias Ehos.Repo
  alias Ehos.SignIn.Prune

  @kept_seconds 24 * 60 * 60
  # D-140 bounds a call to 2 minutes; a call that began this long ago and never ended was abandoned,
  # as when its node stopped while it sent.
  @abandoned_seconds 5 * 60

  @typedoc "A key a call holds: the workload's, the key itself, and when the call took it."
  @type claim :: {Ecto.UUID.t(), String.t(), DateTime.t()}

  @doc """
  Takes `key` for a call of the workload `workload_id` whose body's digest is `digest`, unless an
  earlier call with it is remembered: `{:done, results}` when it ended, as `finish/2` kept them,
  `:in_progress` while it sends, `:abandoned` when it began 5 minutes ago or more and never ended,
  and `:reused` when its body was another, whatever its state.
  """
  @spec claim(Ecto.UUID.t(), String.t(), binary()) ::
          {:claimed, claim()}
          | {:done, [map()]}
          | :in_progress
          | :abandoned
          | :reused
  def claim(workload_id, key, digest) do
    now = DateTime.utc_now()
    expired = DateTime.add(now, -@kept_seconds)

    # The primary key decides which of two calls at once takes it, on any node; a row past the
    # day is taken over in the same statement, so none is answered from a forgotten call.
    {taken, _rows} =
      Repo.insert_all(
        IdempotencyKey,
        [%{workload_id: workload_id, key: key, digest: digest, began_at: now}],
        on_conflict:
          from(k in IdempotencyKey,
            where: k.began_at < ^expired,
            update: [set: [digest: ^digest, results: nil, began_at: ^now]]
          ),
        conflict_target: [:workload_id, :key]
      )

    if taken == 1,
      do: {:claimed, {workload_id, key, now}},
      else: earlier(workload_id, key, digest, now)
  end

  defp earlier(workload_id, key, digest, now) do
    case Repo.get_by(IdempotencyKey, workload_id: workload_id, key: key) do
      # Pruned between the two statements: the key is free again.
      nil -> claim(workload_id, key, digest)
      %IdempotencyKey{digest: other} when other != digest -> :reused
      %IdempotencyKey{results: [_ | _] = results} -> {:done, results}
      %IdempotencyKey{began_at: began_at} -> since(began_at, now)
    end
  end

  defp since(began_at, now) do
    if DateTime.diff(now, began_at) < @abandoned_seconds, do: :in_progress, else: :abandoned
  end

  @doc "Keeps what the call holding `claim` sent, each recipient's result without the recipient."
  @spec finish(claim(), [map()]) :: :ok
  def finish({workload_id, key, began_at}, results) do
    {_rows, _} =
      Repo.update_all(held(workload_id, key, began_at), set: [results: results])

    :ok
  end

  @doc "Gives back the key of a call refused after it took it, which sent nothing."
  @spec release(claim()) :: :ok
  def release({workload_id, key, began_at}) do
    {_rows, _} =
      Repo.delete_all(from k in held(workload_id, key, began_at), where: is_nil(k.results))

    :ok
  end

  # The row as the call took it: one a later call took over after the day is not its own.
  defp held(workload_id, key, began_at),
    do:
      from(k in IdempotencyKey,
        where: k.workload_id == ^workload_id and k.key == ^key and k.began_at == ^began_at
      )

  @doc "Deletes the keys whose first call began more than 24 hours ago."
  @spec prune() :: :ok
  def prune do
    _deleted =
      Prune.delete_before(
        IdempotencyKey,
        :began_at,
        DateTime.add(DateTime.utc_now(), -@kept_seconds)
      )

    :ok
  end
end
