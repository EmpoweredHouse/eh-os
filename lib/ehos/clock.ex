defmodule Ehos.Clock do
  @moduledoc """
  The time, as a way out, where a test must say what time it is: when a person signed in, when a
  credential, a sign-in, a code or a refresh token expires and when the pruner forgets them, when
  the expirers find a build or an environment due, when a live tail of the logs ends, and, by
  this node's monotonic time, when an AI assistant's client document is due again and when the
  operator's pass over an environment's streams of events begins nothing more (D-160).
  Code that no test asks the time of reads the clock directly, as the mail's idempotency keys do.

  attesto's check of an end-session request's `id_token_hint` reads the system clock: its
  `EndSession.parse/2` takes no `now:`, so a test that stubs a time far from the real one does not
  end a session with a hint.

  A test stubs `Ehos.ClockMock` with the time it means; `Ehos.DataCase` stubs it with the real
  clock for the rest. The implementation is `Ehos.ClockImpl`, chosen at compile time with
  `config :ehos, Ehos.Clock, impl: …`.
  """

  use Boundary, top_level?: true, deps: []

  @doc "Now, in UTC, to the microsecond."
  @callback utc_now() :: DateTime.t()

  @doc """
  This node's monotonic time, in milliseconds: for how long something is kept on the node, which a
  step of the wall clock must not move. It means nothing across nodes or restarts.
  """
  @callback monotonic_ms() :: integer()

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module

  @doc """
  Now, in whole seconds since the Unix epoch, as JWTs and the sign-in tables count it, from
  `current/0`.
  """
  @spec unix_now() :: integer()
  def unix_now, do: DateTime.to_unix(current().utc_now())

  @doc """
  Runs `call`, made at `now` (Unix seconds), and answers its result with the time it ended: `now`
  and the whole seconds it took on this node's monotonic clock, so a step of the wall clock does
  not move it. A license server's answer is checked against that time.
  """
  @spec timed(integer(), (-> result)) :: {result, integer()} when result: var
  def timed(now, call) do
    started = current().monotonic_ms()
    result = call.()
    {result, now + div(current().monotonic_ms() - started, 1_000)}
  end
end

defmodule Ehos.ClockImpl do
  @moduledoc "The system's clock."

  @behaviour Ehos.Clock

  @impl true
  def utc_now, do: DateTime.utc_now()

  @impl true
  def monotonic_ms, do: System.monotonic_time(:millisecond)
end
