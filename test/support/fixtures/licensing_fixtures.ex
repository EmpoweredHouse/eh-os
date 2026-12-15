defmodule Ehos.LicensingFixtures do
  @moduledoc """
  Licenses signed with a key of the test's own (D-212), which a test trusts by stubbing
  `Ehos.Licensing.ReleaseMock` with `trusted/1`, or passes to its own `Ehos.Licensing.Node`. No
  test key is in the release's file.

  The installation's key pair is one row, so a module that makes it, through `Ehos.Licensing` or
  `Ehos.Licensing.Store.identity/0`, runs in `group: :licensing`.
  """

  alias Ehos.Licensing.Keys

  @day 86_400

  @doc "A new Ed25519 key that signs licenses."
  @spec signing_key() :: JOSE.JWK.t()
  def signing_key, do: JOSE.JWK.generate_key({:okp, :Ed25519})

  @doc "A release's keys that trust `keys` alone and revoke nothing."
  @spec trusted([JOSE.JWK.t()]) :: Keys.t()
  def trusted(keys), do: Keys.new(keys)

  @doc """
  The claims of a license for the installation `sub` at `now`: CE by default, with no `exp` and
  `report` 7; `overrides` replace or add claims, and a claim set to `:drop` is left out.
  """
  @spec claims(String.t(), integer(), map()) :: map()
  def claims(sub, now, overrides \\ %{}) do
    %{
      "iss" => "get-license.empowered.house",
      "sub" => sub,
      "org" => "Kestrow",
      "edition" => "ce",
      "features" => [],
      "report" => 7,
      "jti" => "license-#{System.unique_integer([:positive])}",
      "iat" => now,
      "nbf" => now
    }
    |> Map.merge(overrides)
    |> Map.reject(fn {_key, value} -> value == :drop end)
  end

  @doc "The claims of an EE license naming `features`, from `nbf` to `exp`, issued at `iat`."
  @spec ee_claims(String.t(), integer(), keyword()) :: map()
  def ee_claims(sub, now, opts \\ []) do
    claims(sub, now, %{
      "edition" => "ee",
      "features" => Keyword.get(opts, :features, ["sso"]),
      "iat" => Keyword.get(opts, :iat, now),
      "nbf" => Keyword.get(opts, :nbf, now),
      "exp" => Keyword.get(opts, :exp, now + 30 * @day)
    })
  end

  @doc """
  `claims` signed with `key` as a license, with the header D-212 names; `header` replaces or adds
  fields, and a field set to `:drop` is left out.
  """
  @spec sign(JOSE.JWK.t(), map(), map()) :: String.t()
  def sign(key, claims, header \\ %{}) do
    header =
      %{"alg" => "Ed25519", "typ" => "ehos-license+jwt", "kid" => JOSE.JWK.thumbprint(key)}
      |> Map.merge(header)
      |> Map.reject(fn {_key, value} -> value == :drop end)

    {_modules, token} = key |> JOSE.JWS.sign(Jason.encode!(claims), header) |> JOSE.JWS.compact()
    token
  end
end
