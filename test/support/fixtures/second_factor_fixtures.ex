defmodule Ehos.SecondFactorFixtures do
  @moduledoc """
  A person's second factor in a test (D-257), added as `Ehos.Accounts.SecondFactor` adds one:
  nothing outside `Ehos.Accounts` may call it, so this module stands outside its boundary.
  """
  use Boundary, top_level?: true, check: [out: false]

  alias Ehos.Accounts.SecondFactor

  @doc """
  A phone added as `person`'s second factor (D-257), with its secret and the recovery codes shown
  for it. It is added with the code of the 30 seconds before now, so a code of now is still
  accepted once.
  """
  def second_factor_fixture(person) do
    secret = SecondFactor.new_app_secret()

    {:ok, %{recovery_codes: recovery_codes}} =
      SecondFactor.add_app(person, "Phone", secret, app_code(secret, -30))

    %{secret: secret, recovery_codes: recovery_codes}
  end

  @doc "The code that the phone with `secret` shows `offset` seconds from now."
  def app_code(secret, offset \\ 0) do
    NimbleTOTP.verification_code(secret,
      time: DateTime.add(Ehos.Clock.current().utc_now(), offset)
    )
  end

  @doc "A code of six digits that the phone with `secret` makes for none of the steps around now."
  def wrong_app_code(secret) do
    made = for offset <- -90..90//30, do: app_code(secret, offset)

    Stream.repeatedly(fn -> :rand.uniform(1_000_000) - 1 end)
    |> Stream.map(&(&1 |> Integer.to_string() |> String.pad_leading(6, "0")))
    |> Enum.find(&(&1 not in made))
  end
end
