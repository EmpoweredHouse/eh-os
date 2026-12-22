defmodule Ehos.EiRecipientsFixtures do
  @moduledoc """
  Recipients of the `ei` role (D-EI) for tests: one added through `Ehos.EiRecipients.add/2`, as an
  administrator adds it, with its key file, and an assertion signed by a key file, as the role's
  reader signs one at the token endpoint. A test that adds one stubs the role's address first
  (`stub_ei_address/0`): without it, the installation runs no `ei` role.
  """

  alias Ehos.Clock
  alias Ehos.Credentials
  alias Ehos.EiRecipients
  alias Ehos.EiRecipients.KeyFile

  @address "https://ei.ehos.test/"

  @doc "The `ei` role's address the tests stub."
  @spec ei_address() :: String.t()
  def ei_address, do: @address

  @doc "Stubs the `ei` role's address for the test's process, as the chart sets it when the role is on."
  @spec stub_ei_address(String.t() | nil) :: :ok
  def stub_ei_address(address \\ @address) do
    Hammox.stub(Ehos.EiRecipients.SettingsMock, :address, fn -> address end)
    :ok
  end

  @doc "A name no other test gives a recipient."
  @spec unique_recipient_name() :: String.t()
  def unique_recipient_name, do: "reader-#{System.unique_integer([:positive])}"

  @doc """
  Adds a recipient as `scope` decides, named uniquely unless `params` names it, and answers its key
  file; raises when it is refused.
  """
  @spec ei_recipient_fixture(Ehos.Accounts.Scope.t(), map()) :: KeyFile.t()
  def ei_recipient_fixture(scope, params \\ %{}) do
    {:ok, file} =
      EiRecipients.add(scope, Map.put_new_lazy(params, "name", &unique_recipient_name/0))

    file
  end

  @doc """
  An assertion signed by the key of `file`, for the token endpoint, as RFC 7523 says and the plan
  asks: `alg` `EdDSA` and the key's `kid` in the header, `iss` and `sub` the `client_id`, sixty
  seconds by EHOS's clock. `claims` and `header` change or add members; a member given `nil` is
  left out.
  """
  @spec ei_assertion(KeyFile.t(), map(), map()) :: String.t()
  def ei_assertion(%KeyFile{} = file, claims \\ %{}, header \\ %{}) do
    client_id = "recipient:" <> file.recipient_id
    now = Clock.unix_now()

    claims =
      %{
        "iss" => client_id,
        "sub" => client_id,
        "aud" => Credentials.issuer() <> "/oauth/token",
        "jti" => Ecto.UUID.generate(),
        "iat" => now,
        "exp" => now + 60
      }
      |> Map.merge(claims)
      |> without_nil()

    header =
      %{"alg" => "EdDSA", "kid" => file.private_jwk["kid"]} |> Map.merge(header) |> without_nil()

    {_modules, token} =
      file.private_jwk
      |> JOSE.JWK.from_map()
      |> JOSE.JWT.sign(header, claims)
      |> JOSE.JWS.compact()

    # JOSE's spec allows iodata; its compact form is a binary.
    IO.iodata_to_binary(token)
  end

  defp without_nil(map),
    do: map |> Enum.reject(fn {_key, value} -> is_nil(value) end) |> Map.new()
end
