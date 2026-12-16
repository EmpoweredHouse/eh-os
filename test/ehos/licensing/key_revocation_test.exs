defmodule Ehos.Licensing.KeyRevocationTest do
  # D-212, D-236 (#2589): a statement that a key is revoked holds only with its own typ, signed by
  # the standby key of the revoked key's edition, and naming a kid the release carries.
  use ExUnit.Case, async: true

  import Ehos.LicensingFixtures

  alias Ehos.Licensing.KeyRevocation

  @moduletag evidence: "D-236"

  @iat 1_800_000_000

  setup do
    keys = %{ce: new_key(), ce_standby: new_key(), ee: new_key(), ee_standby: new_key()}

    trusted =
      Map.new(keys, fn {name, jwk} ->
        {edition, role} =
          case name do
            :ce -> {:ce, :signing}
            :ce_standby -> {:ce, :standby}
            :ee -> {:ee, :signing}
            :ee_standby -> {:ee, :standby}
          end

        {JOSE.JWK.thumbprint(jwk), %{jwk: JOSE.JWK.to_public(jwk), edition: edition, role: role}}
      end)

    %{keys: keys, context: %{keys: trusted, revoked_kids: MapSet.new(), now: @iat}}
  end

  test "the standby key of the edition revokes that edition's signing key", c do
    ce = JOSE.JWK.thumbprint(c.keys.ce)
    ee = JOSE.JWK.thumbprint(c.keys.ee)

    assert KeyRevocation.verify(statement(c.keys.ce_standby, ce), c.context) == {:ok, ce}
    assert KeyRevocation.verify(statement(c.keys.ee_standby, ee), c.context) == {:ok, ee}
  end

  describe "revokes nothing" do
    test "when a key other than the standby of the edition signed it", c do
      ce = JOSE.JWK.thumbprint(c.keys.ce)

      assert KeyRevocation.verify(statement(c.keys.ee, ce), c.context) == {:error, :not_standby}
      assert KeyRevocation.verify(statement(c.keys.ce, ce), c.context) == {:error, :not_standby}

      assert KeyRevocation.verify(statement(c.keys.ee_standby, ce), c.context) ==
               {:error, :revoked_kid}

      assert KeyRevocation.verify(statement(new_key(), ce), c.context) == {:error, :kid_unknown}
    end

    test "when it names a kid the release does not carry, or a standby key", c do
      standby = JOSE.JWK.thumbprint(c.keys.ce_standby)
      later = JOSE.JWK.thumbprint(new_key())

      assert KeyRevocation.verify(statement(c.keys.ce_standby, later), c.context) ==
               {:error, :revoked_kid}

      assert KeyRevocation.verify(statement(c.keys.ce_standby, standby), c.context) ==
               {:error, :revoked_kid}

      assert KeyRevocation.verify(statement(c.keys.ce_standby, 7), c.context) ==
               {:error, :revoked_kid}

      second = new_key()
      second_kid = JOSE.JWK.thumbprint(second)
      trusted = %{jwk: JOSE.JWK.to_public(second), edition: :ce, role: :standby}
      context = %{c.context | keys: Map.put(c.context.keys, second_kid, trusted)}

      assert KeyRevocation.verify(statement(c.keys.ce_standby, second_kid), context) ==
               {:error, :revoked_kid}
    end

    test "with a license's typ, another alg or a key in its header", c do
      ce = JOSE.JWK.thumbprint(c.keys.ce)
      standby = c.keys.ce_standby

      assert KeyRevocation.verify(
               statement(standby, ce, %{"typ" => "ehos-license+jwt"}),
               c.context
             ) ==
               {:error, :typ}

      assert KeyRevocation.verify(statement(standby, ce, %{"typ" => :drop}), c.context) ==
               {:error, :typ}

      assert KeyRevocation.verify(statement(standby, ce, %{"alg" => "EdDSA"}), c.context) ==
               {:error, :alg}

      assert KeyRevocation.verify(
               statement(standby, ce, %{"jku" => "https://x.example"}),
               c.context
             ) ==
               {:error, :key_in_header}
    end

    test "with a changed claim, another issuer or no token", c do
      ce = JOSE.JWK.thumbprint(c.keys.ce)
      ee = JOSE.JWK.thumbprint(c.keys.ee)
      [header, _claims, signature] = String.split(statement(c.keys.ce_standby, ce), ".")
      changed = Base.url_encode64(Jason.encode!(claims(ee)), padding: false)

      assert KeyRevocation.verify(Enum.join([header, changed, signature], "."), c.context) ==
               {:error, :signature}

      other_iss = Map.put(claims(ce), "iss", "https://get-license.example")

      assert KeyRevocation.verify(signed(c.keys.ce_standby, other_iss, %{}), c.context) ==
               {:error, :iss}

      assert KeyRevocation.verify("not.a.token", c.context) == {:error, :malformed}
      assert KeyRevocation.verify(nil, c.context) == {:error, :malformed}
    end

    test "when it was issued more than 60 seconds ahead of the clock", c do
      ce = JOSE.JWK.thumbprint(c.keys.ce)
      token = statement(c.keys.ce_standby, ce)

      assert KeyRevocation.verify(token, %{c.context | now: @iat - 60}) == {:ok, ce}
      assert KeyRevocation.verify(token, %{c.context | now: @iat - 61}) == {:error, :iat}
    end

    test "when its iat is missing or not an integer", c do
      ce = JOSE.JWK.thumbprint(c.keys.ce)

      for iat <- [:drop, "1800000000", 1.8e9] do
        claims =
          if iat == :drop,
            do: Map.delete(claims(ce), "iat"),
            else: Map.put(claims(ce), "iat", iat)

        assert KeyRevocation.verify(signed(c.keys.ce_standby, claims, %{}), c.context) ==
                 {:error, :iat}
      end
    end

    test "when the standby key is revoked", c do
      ce = JOSE.JWK.thumbprint(c.keys.ce)
      standby = JOSE.JWK.thumbprint(c.keys.ce_standby)
      context = %{c.context | revoked_kids: MapSet.new([standby])}

      assert KeyRevocation.verify(statement(c.keys.ce_standby, ce), context) ==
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
