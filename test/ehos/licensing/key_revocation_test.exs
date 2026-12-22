defmodule Ehos.Licensing.KeyRevocationTest do
  # D-212, D-254: a statement that a key is revoked holds only with its own typ, signed by the
  # recovery key of the revoked key's edition, and naming a kid the release carries.
  use ExUnit.Case, async: true

  import Ehos.LicensingFixtures

  alias Ehos.Licensing.{KeyRevocation, Keys}

  @moduletag evidence: "D-254"

  @iat 1_800_000_000

  setup do
    keys = %{
      community: new_key(),
      community_recovery: new_key(),
      enterprise: new_key(),
      closed_network: new_key(),
      enterprise_recovery: new_key()
    }

    %{keys: keys, context: %{keys: Keys.new(Map.to_list(keys)).keys, revoked_kids: MapSet.new()}}
  end

  test "the Enterprise recovery key revokes the Enterprise key and the closed-network key", c do
    enterprise = JOSE.JWK.thumbprint(c.keys.enterprise)
    closed_network = JOSE.JWK.thumbprint(c.keys.closed_network)

    assert KeyRevocation.verify(statement(c.keys.enterprise_recovery, enterprise), c.context) ==
             {:ok, enterprise}

    assert KeyRevocation.verify(statement(c.keys.enterprise_recovery, closed_network), c.context) ==
             {:ok, closed_network}
  end

  test "the Community recovery key revokes only the Community key", c do
    community = JOSE.JWK.thumbprint(c.keys.community)

    assert KeyRevocation.verify(statement(c.keys.community_recovery, community), c.context) ==
             {:ok, community}

    for key <- [:enterprise, :closed_network] do
      kid = JOSE.JWK.thumbprint(c.keys[key])

      assert KeyRevocation.verify(statement(c.keys.community_recovery, kid), c.context) ==
               {:error, :revoked_kid}
    end
  end

  test "a statement issued at any time revokes, so a clock that runs behind still drops the key",
       c do
    community = JOSE.JWK.thumbprint(c.keys.community)
    later = Map.put(claims(community), "iat", @iat + 86_400 * 365)

    assert KeyRevocation.verify(signed(c.keys.community_recovery, later, %{}), c.context) ==
             {:ok, community}
  end

  describe "revokes nothing" do
    test "when a key other than the recovery key of the edition signed it", c do
      community = JOSE.JWK.thumbprint(c.keys.community)

      for key <- [:community, :enterprise, :closed_network] do
        assert KeyRevocation.verify(statement(c.keys[key], community), c.context) ==
                 {:error, :not_recovery}
      end

      assert KeyRevocation.verify(statement(c.keys.enterprise_recovery, community), c.context) ==
               {:error, :revoked_kid}

      assert KeyRevocation.verify(statement(new_key(), community), c.context) ==
               {:error, :kid_unknown}
    end

    test "when it names a kid the release does not carry, or a recovery key", c do
      recovery = JOSE.JWK.thumbprint(c.keys.community_recovery)
      later = JOSE.JWK.thumbprint(new_key())

      assert KeyRevocation.verify(statement(c.keys.community_recovery, later), c.context) ==
               {:error, :revoked_kid}

      assert KeyRevocation.verify(statement(c.keys.community_recovery, recovery), c.context) ==
               {:error, :revoked_kid}

      assert KeyRevocation.verify(statement(c.keys.community_recovery, 7), c.context) ==
               {:error, :revoked_kid}

      second = new_key()
      second_kid = JOSE.JWK.thumbprint(second)

      trusted = %{
        jwk: JOSE.JWK.to_public(second),
        role: :community_recovery,
        edition: :ce,
        online: true
      }

      context = %{c.context | keys: Map.put(c.context.keys, second_kid, trusted)}

      assert KeyRevocation.verify(statement(c.keys.community_recovery, second_kid), context) ==
               {:error, :revoked_kid}
    end

    test "with a license's typ, another alg or a key in its header", c do
      ce = JOSE.JWK.thumbprint(c.keys.community)
      recovery = c.keys.community_recovery

      assert KeyRevocation.verify(
               statement(recovery, ce, %{"typ" => "ehos-license+jwt"}),
               c.context
             ) ==
               {:error, :typ}

      assert KeyRevocation.verify(statement(recovery, ce, %{"typ" => :drop}), c.context) ==
               {:error, :typ}

      assert KeyRevocation.verify(statement(recovery, ce, %{"alg" => "EdDSA"}), c.context) ==
               {:error, :alg}

      assert KeyRevocation.verify(
               statement(recovery, ce, %{"jku" => "https://x.example"}),
               c.context
             ) ==
               {:error, :key_in_header}
    end

    test "with a changed claim, another issuer or no token", c do
      ce = JOSE.JWK.thumbprint(c.keys.community)
      ee = JOSE.JWK.thumbprint(c.keys.enterprise)
      [header, _claims, signature] = String.split(statement(c.keys.community_recovery, ce), ".")
      changed = Base.url_encode64(Jason.encode!(claims(ee)), padding: false)

      assert KeyRevocation.verify(Enum.join([header, changed, signature], "."), c.context) ==
               {:error, :signature}

      other_iss = Map.put(claims(ce), "iss", "https://get-license.example")

      assert KeyRevocation.verify(signed(c.keys.community_recovery, other_iss, %{}), c.context) ==
               {:error, :iss}

      assert KeyRevocation.verify("not.a.token", c.context) == {:error, :malformed}
      assert KeyRevocation.verify(nil, c.context) == {:error, :malformed}
    end

    test "when its iat is missing or not an integer", c do
      ce = JOSE.JWK.thumbprint(c.keys.community)

      for iat <- [:drop, "1800000000", 1.8e9] do
        claims =
          if iat == :drop,
            do: Map.delete(claims(ce), "iat"),
            else: Map.put(claims(ce), "iat", iat)

        assert KeyRevocation.verify(signed(c.keys.community_recovery, claims, %{}), c.context) ==
                 {:error, :iat}
      end
    end

    test "when the recovery key is revoked", c do
      ce = JOSE.JWK.thumbprint(c.keys.community)
      recovery = JOSE.JWK.thumbprint(c.keys.community_recovery)
      context = %{c.context | revoked_kids: MapSet.new([recovery])}

      assert KeyRevocation.verify(statement(c.keys.community_recovery, ce), context) ==
               {:error, :kid_revoked}
    end
  end

  defp statement(key, revoked_kid, header \\ %{}), do: signed(key, claims(revoked_kid), header)

  defp claims(revoked_kid) do
    %{
      "iss" => "https://get-license.empowered.house",
      "iat" => @iat,
      "jti" => "statement-#{System.unique_integer([:positive])}",
      "revoked_kid" => revoked_kid
    }
  end

  defp signed(key, claims, header) do
    header =
      %{"alg" => "Ed25519", "typ" => "ehos-key-revocation+jwt", "kid" => JOSE.JWK.thumbprint(key)}
      |> Map.merge(header)
      |> Map.reject(fn {_key, value} -> value == :drop end)

    {_modules, <<_::binary>> = token} =
      key |> JOSE.JWS.sign(Jason.encode!(claims), header) |> JOSE.JWS.compact()

    token
  end
end
