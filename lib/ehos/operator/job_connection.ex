defmodule Ehos.Operator.JobConnection do
  @moduledoc """
  How long a Job of a resource binding waits for its database: the grants and reclaim Jobs
  (`Ehos.Operator.Grants`, `Ehos.Operator.Reclaim`), the resource check Job
  (`Ehos.Operator.ResourceCheck`) and the provisioning and removal Job (`Ehos.Operator.Provision`).
  Each opens a pool of one connection and sends its transaction at once, while that connection is
  still being made: on a busy node, TLS and the sign-in can take seconds.

  The transaction's call has a deadline of `call_timeout/0` from when it is made, queue included:
  a connection handed over after it is refused, and the statements run in what is left. While the
  call waits in the queue, only the queue ends the wait: with `:queue_target` not below
  `:queue_interval`, it drops the pool's first request three intervals after the pool starts. So
  the interval is a third of the timeout, and the two give up together.
  """

  # #3085: with DBConnection's defaults the queue dropped the first request at 4 to 6 s, before a
  # slow first connection came.
  @call_timeout 30_000

  @doc "The timeout of a Job's transaction call, queue included, in milliseconds."
  @spec call_timeout() :: pos_integer()
  def call_timeout, do: @call_timeout

  @doc """
  The pool's options: one connection, no retry, and a queue that drops the first request at
  `call_timeout/0`, not before.

      iex> Ehos.Operator.JobConnection.pool()
      [pool_size: 1, backoff_type: :stop, queue_target: 10_000, queue_interval: 10_000]
  """
  @spec pool() :: keyword()
  def pool do
    [
      pool_size: 1,
      backoff_type: :stop,
      queue_target: div(@call_timeout, 3),
      queue_interval: div(@call_timeout, 3)
    ]
  end
end
