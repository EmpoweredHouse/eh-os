defmodule Ehos.DeploymentIdentities.GitHubAccessToken do
  @moduledoc """
  A user access token GitHub gave for a sign-in with GitHub (D-222), held only while EHOS asks
  GitHub who signed in and revokes the grant. `inspect/1` shows no part of it, so it reaches no log
  line or error; nothing writes it to a column or an audit detail.
  """

  @enforce_keys [:value]
  defstruct [:value]

  @typedoc "The token, as GitHub gave it."
  @type t :: %__MODULE__{value: String.t()}

  defimpl Inspect do
    @impl true
    def inspect(_token, _opts), do: "#Ehos.DeploymentIdentities.GitHubAccessToken<redacted>"
  end
end
