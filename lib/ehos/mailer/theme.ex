defmodule Ehos.Mailer.Theme do
  @moduledoc """
  The design system's tokens as EHOS's mail uses them (D-122): the light theme's values, resolved
  by `Ehos.Mailer.Stylesheet` when EHOS compiles from `priv/mail/colors_and_type.css`, a copy of
  `ehos_design`'s file that a test holds equal to the package's (D-72).

  A hairline is translucent in the design system, so it has two values here, each the solid colour
  it shows over what is under it: `:border` around the panel, over the canvas, and `:divider`
  inside it, over the panel's surface.
  """

  alias Ehos.Mailer.Stylesheet

  @source Path.expand("../../../priv/mail/colors_and_type.css", __DIR__)
  @external_resource @source

  @tokens @source |> File.read!() |> Stylesheet.tokens()

  @doc "The tokens the mail's layout uses, resolved when EHOS compiled."
  @spec tokens() :: %{atom() => Stylesheet.value()}
  def tokens, do: @tokens
end
