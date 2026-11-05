defmodule Ehos.Mailer.Delivery do
  @moduledoc """
  Hands a message to the relay, as a way out: `Ehos.Mailer`, Swoosh's mailer, with the adapter
  `config :ehos, Ehos.Mailer` names (D-36).

  A test of what EHOS does when the relay refuses a message expects the refusal of
  `Ehos.Mailer.DeliveryMock`; `Ehos.DataCase` stubs it with `Ehos.Mailer.DeliveryImpl` for the
  rest, which delivers to Swoosh's test adapter (D-160). The implementation is chosen at compile
  time with `config :ehos, Ehos.Mailer.Delivery, impl: …`.
  """

  @doc """
  Delivers `email`: `{:ok, receipt}` with what the relay answered, or `{:error, reason}` when it
  refused the message or could not be reached.
  """
  @callback deliver(Swoosh.Email.t()) :: {:ok, term()} | {:error, term()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Mailer.DeliveryImpl do
  @moduledoc "Delivers through `Ehos.Mailer`."

  @behaviour Ehos.Mailer.Delivery

  @impl true
  def deliver(email), do: Ehos.Mailer.deliver(email)
end
