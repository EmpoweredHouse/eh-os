defmodule Ehos.SignIn.Clients.None do
  @moduledoc """
  No clients: what a release serves until Stage 9's step 2 derives clients from the workloads EHOS
  deploys. Every sign-in request names an unknown client and is refused without a redirect.
  """

  @behaviour Ehos.SignIn.Clients

  @impl true
  def fetch(_client_id), do: :error
end
