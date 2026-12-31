defmodule Ehos.LicensingFixtures do
  @moduledoc """
  Licenses signed with a key of the test's own (D-212), which a test trusts by stubbing
  `Ehos.Licensing.ReleaseMock` with `trusted/1`, or passes to its own `Ehos.Licensing.Node`. No
  test key is in the release's file.

  The installation's key pair is one row, so a module that makes it, through `Ehos.Licensing` or
  `Ehos.Licensing.Store.identity/0`, runs in `group: :licensing`.
  """

  use Boundary, top_level?: true, check: [out: false]

  import Ecto.Query, only: [from: 2]

  alias Ehos.Audit.Event
  alias Ehos.Licensing.Keys

  @day 86_400
  @roles %{ce: :community, ee: :closed_network, enterprise: :enterprise}

  @typedoc """
  A new Ed25519 key for each edition: `ce` trusted as the Community key and `ee` as the
  closed-network key, which is marked offline (D-254); with `enterprise`, a key trusted as the
  Enterprise key, marked online.
  """
  @type signing_keys :: %{
          required(:ce) => JOSE.JWK.t(),
          required(:ee) => JOSE.JWK.t(),
          optional(:enterprise) => JOSE.JWK.t()
        }

  @doc "A new Ed25519 key for each edition that signs its licenses."
  @spec signing_key() :: signing_keys()
  def signing_key, do: %{ce: new_key(), ee: new_key()}

  @doc "A new Ed25519 key."
  @spec new_key() :: JOSE.JWK.t()
  def new_key do
    %JOSE.JWK{} = key = JOSE.JWK.generate_key({:okp, :Ed25519})
    key
  end

  @doc "The `kid` of the key that signs `edition` among `keys`."
  @spec kid(signing_keys(), :ce | :ee) :: String.t()
  def kid(keys, edition) do
    <<_::binary>> = kid = JOSE.JWK.thumbprint(Map.fetch!(keys, edition))
    kid
  end

  @doc "A release's keys that trust each of `keys` under its role, and revoke nothing."
  @spec trusted([signing_keys()]) :: Keys.t()
  def trusted(keys) do
    keys
    |> Enum.flat_map(&Map.to_list/1)
    |> Enum.map(fn {name, jwk} -> {Map.fetch!(@roles, name), jwk} end)
    |> Keys.new()
  end

  @doc """
  The claims of a license for the installation `sub` at `now`: CE by default, with no `exp` and
  `report` 7; `overrides` replace or add claims, and a claim set to `:drop` is left out.
  """
  @spec claims(String.t(), integer(), map()) :: map()
  def claims(sub, now, overrides \\ %{}) do
    %{
      "iss" => "https://get-license.empowered.house",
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
  `claims` signed as a license with the key among `keys` that D-254 lets sign them, or with the one key
  given, with the header D-212 names; `header` replaces or adds fields, and a field set to `:drop`
  is left out.
  """
  @spec sign(signing_keys() | JOSE.JWK.t(), map(), map()) :: String.t()
  def sign(keys, claims, header \\ %{})

  def sign(%{ce: ce, ee: ee}, claims, header),
    do: sign(if(signed_by_ee?(claims), do: ee, else: ce), claims, header)

  def sign(%JOSE.JWK{} = key, claims, header) do
    header =
      %{"alg" => "Ed25519", "typ" => "ehos-license+jwt", "kid" => JOSE.JWK.thumbprint(key)}
      |> Map.merge(header)
      |> Map.reject(fn {_key, value} -> value == :drop end)

    {_modules, <<_::binary>> = token} =
      key |> JOSE.JWS.sign(Jason.encode!(claims), header) |> JOSE.JWS.compact()

    token
  end

  @doc """
  The details of each `action` that the governance plane recorded as its own decision, allowed and
  with no actor, in the order recorded: a write of licenses that no person made (D-266).
  """
  @spec governance_decisions(String.t()) :: [map()]
  def governance_decisions(action) do
    Ehos.Repo.all(
      from(e in Event,
        where:
          e.action == ^action and e.via == :governance and e.outcome == :allowed and
            is_nil(e.actor_id),
        order_by: [e.occurred_at, e.id],
        select: e.details
      )
    )
  end

  # D-254: the closed-network key signs every EE license, and a CE license with `report` `none`.
  defp signed_by_ee?(%{"edition" => "ee"}), do: true
  defp signed_by_ee?(%{"report" => "none"}), do: true
  defp signed_by_ee?(_claims), do: false
end
