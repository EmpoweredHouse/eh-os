defmodule Ehos.Operator.JobConnection do
  @moduledoc """
  How long a Job of a resource binding waits for its database: the grants and reclaim Jobs
  (`Ehos.Operator.Grants`, `Ehos.Operator.Reclaim`), the resource check Job
  (`Ehos.Operator.ResourceCheck`) and the provisioning and removal Job (`Ehos.Operator.Provision`).
  Each opens a pool of one connection and sends its transaction at once, while that connection is
  still being made: on a busy node, TLS and the sign-in can take seconds (#3085).

  The transaction's call waits `call_timeout/0` in all. DBConnection's queue drops a request
  still waiting at its third poll, three `:queue_interval`s after the pool starts (6 s by
  default), and the call's own deadline starts only once a connection is handed over, so the
  queue is set to give up at the same time as the call.
  """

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
