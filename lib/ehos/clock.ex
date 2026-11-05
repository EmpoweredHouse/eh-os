defmodule Ehos.Clock do
  @moduledoc """
  The time, as a way out, where a test must say what time it is: when a person signed in, when a
  credential, a sign-in, a code or a refresh token expires and when the pruner forgets them, when
  the expirers find a build or an environment due, and when a live tail of the logs ends (D-160).
  Code that no test asks the time of reads the clock directly, as the mail's idempotency keys do.

  attesto's check of an end-session request's `id_token_hint` reads the system clock: its
  `EndSession.parse/2` takes no `now:`, so a test that stubs a time far from the real one does not
  end a session with a hint.

  A test stubs `Ehos.ClockMock` with the time it means; `Ehos.DataCase` stubs it with the real
  clock for the rest. The implementation is `Ehos.ClockImpl`, chosen at compile time with
  `config :ehos, Ehos.Clock, impl: …`.
  """

  use Boundary

  @doc "Now, in UTC, to the microsecond."
  @callback utc_now() :: DateTime.t()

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
end

defmodule Ehos.ClockImpl do
  @moduledoc "The system's clock."

  @behaviour Ehos.Clock

  @impl true
  def utc_now, do: DateTime.utc_now()
end
