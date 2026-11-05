defmodule Ehos.Conformance.Clients do
  @moduledoc """
  The clients of sign-in in the conformance build (D-66): the OpenID Foundation suite's two,
  read from the JSON file `mix ehos.conformance` seeds (`config :ehos, Ehos.Conformance,
  clients_file:`). It lives in `conformance/lib`, which no release compiles. The test build
  compiles it too, so `mix check` sees a change that breaks it, but configures no sign-in to use
  it: only the conformance build names it, as `config :ehos, Ehos.SignIn.Clients, impl:`.
  """

  @behaviour Ehos.SignIn.Clients

  alias Ehos.SignIn.Client

  @impl true
  def fetch(client_id) when is_binary(client_id) do
    case Enum.find(clients(), &(&1.client_id == client_id)) do
      nil -> :error
      client -> {:ok, client}
    end
  end

  defp clients do
    :ehos
    |> Application.fetch_env!(Ehos.Conformance)
    |> Keyword.fetch!(:clients_file)
    |> File.read!()
    |> Jason.decode!()
    |> Enum.map(fn client ->
      %Client{
        client_id: client["client_id"],
        redirect_uri: client["redirect_uri"],
        post_logout_redirect_uri: client["post_logout_redirect_uri"],
        jwks: client["jwks"],
        own: client["own"],
        resources: client["resources"]
      }
    end)
  end
end
