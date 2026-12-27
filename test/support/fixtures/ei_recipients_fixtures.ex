defmodule Ehos.EiRecipientsFixtures do
  @moduledoc """
  Recipients of the `ei` role (D-EI) for tests: one with its key file, a second key, and an
  assertion signed by a key file, as the role's reader signs one at the token endpoint. The rows are
  written here, as `Ehos.EiRecipients.add/2` and `add_key/3` write them, since those ask the
  Enterprise license, whose node an async test does not run; `ei_recipients_test.exs` holds what
  they write themselves. A test that adds one stubs the role's address first
  (`stub_ei_address/0`): without it, the installation runs no `ei` role.
  """

  alias Ehos.Authority.Principal
  alias Ehos.Clock
  alias Ehos.Credentials
  alias Ehos.EiRecipients.{Key, KeyFile, Recipient}
  alias Ehos.Repo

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
  A recipient that `scope`'s person added, named uniquely unless `params` has `"name"`, and the key
  file of its first key, which lives `"expiresInDays"` days, 365 unless given.
  """
  @spec ei_recipient_fixture(Ehos.Accounts.Scope.t(), map()) :: KeyFile.t()
  def ei_recipient_fixture(scope, params \\ %{}) do
    principal = Repo.insert!(%Principal{kind: :recipient})

    recipient =
      Repo.insert!(%Recipient{
        id: principal.id,
        name: Map.get_lazy(params, "name", &unique_recipient_name/0),
        created_by_id: scope.person.id
      })

    key_fixture(scope, recipient, Map.get(params, "expiresInDays", 365))
  end

  @doc "The key file of a further key of the recipient `file` names, which lives `days` days."
  @spec ei_key_fixture(Ehos.Accounts.Scope.t(), KeyFile.t(), pos_integer()) :: KeyFile.t()
  def ei_key_fixture(scope, %KeyFile{recipient_id: id}, days \\ 365),
    do: key_fixture(scope, Repo.get!(Recipient, id), days)

  defp key_fixture(scope, recipient, days) do
    jwk = JOSE.JWK.generate_key({:okp, :Ed25519})
    kid = JOSE.JWK.thumbprint(jwk)
    {_modules, public} = JOSE.JWK.to_public_map(jwk)
    {_modules, private} = JOSE.JWK.to_map(jwk)

    key =
      Repo.insert!(%Key{
        kid: kid,
        recipient_id: recipient.id,
        public_jwk: Map.put(public, "kid", kid),
        not_after:
          Clock.current().utc_now() |> DateTime.add(days, :day) |> DateTime.truncate(:second),
        added_by_id: scope.person.id
      })

    %KeyFile{
      recipient_id: recipient.id,
      recipient_name: recipient.name,
      token_endpoint: Credentials.issuer() <> "/oauth/token",
      role_address: @address,
      not_after: key.not_after,
      private_jwk: Map.put(private, "kid", kid)
    }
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
