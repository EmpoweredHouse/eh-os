defmodule Mix.Tasks.Ehos.Invite do
  @shortdoc "Invites a person to the local console and prints their sign-in link"

  @moduledoc """
  Invites a person to the console running from source and prints a link that signs them in once.

      $ mix ehos.invite ada@example.com

  People join EHOS only by invitation (D-35), so this is how a developer gets an account for
  `mix phx.server`. It is `Ehos.Release.invite/1`, the command a release runs as
  `bin/ehos eval 'Ehos.Release.invite("ada@example.com")'`, from Mix.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos

  @requirements ["app.config"]

  @impl Mix.Task
  def run([email]), do: Ehos.Release.invite(email)
  def run(_args), do: Mix.raise("usage: mix ehos.invite EMAIL")
end
