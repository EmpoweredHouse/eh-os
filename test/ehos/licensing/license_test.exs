defmodule Ehos.Licensing.LicenseTest do
  # D-212 (#2589), D-254: the check of a license with no network call, rule by rule.
  use ExUnit.Case, async: true

  import Ehos.LicensingFixtures

  alias Ehos.Licensing.{Keys, License}

  @moduletag evidence: "D-212"

  @sub "installation-identifier"
  @now 1_800_000_000
  @day 86_400

  setup do
    key = signing_key()
    %{key: key, context: context(key)}
  end

  test "an EE license with a valid signature, the installation's sub and a future exp holds", c do
    claims = ee_claims(@sub, @now, features: ["sso", "sso"])
    token = sign(c.key, claims)

    assert License.verify(token, c.context) ==
             {:ok,
              %License{
                jti: claims["jti"],
                edition: :ee,
                org: "Kestrow",
                features: ["sso"],
                report: 7,
                iat: @now,
                nbf: @now,
                exp: @now + 30 * @day,
                kid: kid(c.key, :ee),
                token: token
              }}
  end

  test "a CE license with no exp holds with no end", c do
    claims = claims(@sub, @now)
    token = sign(c.key, claims)

    assert {:ok, %License{edition: :ce, exp: nil, features: []}} =
             License.verify(token, %{c.context | now: @now + 100 * 365 * @day})
  end

  test "the closed-network key signs an EE license with report none for ten years, as a file",
       c do
    claims = Map.put(ee_claims(@sub, @now, exp: @now + 3653 * @day), "report", "none")

    assert {:ok, %License{report: :none}} = License.verify(sign(c.key, claims), c.context)
  end

  test "a CE license with report none holds when the closed-network key signed it", c do
    assert {:ok, %License{edition: :ce, report: :none}} =
             License.verify(sign(c.key.ee, claims(@sub, @now, %{"report" => "none"})), c.context)
  end

  describe "a key marked online (D-254)" do
    setup c do
      online = %{enterprise: new_key(), recovery: new_key()}

      keys =
        Keys.new([
          {:community, c.key.ce},
          {:closed_network, c.key.ee},
          {:enterprise, online.enterprise},
          {:enterprise_recovery, online.recovery}
        ])

      %{online: online, online_context: %{c.context | keys: keys.keys, from_report: true}}
    end

    test "signs an EE license that reports for up to 458 days from iat, from a report's answer",
         c do
      longest = ee_claims(@sub, @now, iat: @now - @day, exp: @now - @day + 458 * @day)

      for key <- [c.online.enterprise, c.online.recovery] do
        assert {:ok, %License{edition: :ee, exp: exp}} =
                 License.verify(sign(key, longest), c.online_context)

        assert exp == @now - @day + License.online_lifetime()
      end
    end

    test "signs no license with report none, an EE one or a CE one", c do
      ee = Map.put(ee_claims(@sub, @now), "report", "none")
      ce = claims(@sub, @now, %{"report" => "none"})

      for key <- [c.online.enterprise, c.online.recovery], claims <- [ee, ce] do
        assert License.verify(sign(key, claims), c.online_context) ==
                 {:error, :online_report_none}
      end
    end

    test "signs no license whose exp is more than 458 days after its iat", c do
      too_long = ee_claims(@sub, @now, exp: @now + 458 * @day + 1)
      # A period that starts far ahead counts from iat too, not from nbf.
      ahead = ee_claims(@sub, @now, nbf: @now + 400 * @day, exp: @now + 500 * @day)

      for claims <- [too_long, ahead] do
        assert License.verify(sign(c.online.enterprise, claims), c.online_context) ==
                 {:error, :online_lifetime}
      end
    end

    test "has its EE license refused when it came from no report's answer, as a file does", c do
      token = sign(c.online.enterprise, ee_claims(@sub, @now))
      context = %{c.online_context | from_report: false}

      assert License.verify(token, context) == {:error, :online_not_from_report}
    end

    # A refusal that holds for good comes first, so a node drops the row and the console says
    # what a report cannot fix.
    test "has an ended or revoked license refused as such, before its own rules", c do
      ended = ee_claims(@sub, @now - 30 * @day, exp: @now - @day)
      revoked = ee_claims(@sub, @now)
      context = %{c.online_context | from_report: false}

      assert License.verify(sign(c.online.enterprise, ended), context) == {:error, :expired}

      assert License.verify(sign(c.online.enterprise, revoked), %{
               context
               | revoked_jtis: MapSet.new([revoked["jti"]])
             }) == {:error, :jti_revoked}
    end

    test "has its CE license taken from a file too", c do
      context = %{c.online_context | from_report: false}

      assert {:ok, %License{edition: :ce}} =
               License.verify(sign(c.key, claims(@sub, @now)), context)
    end
  end

  describe "is no license" do
    test "with a changed claim", c do
      [header, _payload, signature] = String.split(sign(c.key, claims(@sub, @now)), ".")
      changed = Base.url_encode64(Jason.encode!(ee_claims(@sub, @now)), padding: false)

      assert License.verify(Enum.join([header, changed, signature], "."), c.context) ==
               {:error, :signature}
    end

    test "for another installation or from another issuer", c do
      assert refused(c, claims(@sub, @now, %{"sub" => "another"})) == {:error, :sub}

      assert refused(c, claims(@sub, @now, %{"iss" => "get-license.example"})) ==
               {:error, :iss}

      assert refused(c, claims(@sub, @now, %{"iss" => "get-license.empowered.house"})) ==
               {:error, :iss}
    end

    test "with no typ, an alg other than Ed25519, or a key in its header", c do
      claims = claims(@sub, @now)

      assert License.verify(sign(c.key, claims, %{"typ" => :drop}), c.context) == {:error, :typ}

      assert License.verify(sign(c.key, claims, %{"typ" => "ehos-key-revocation+jwt"}), c.context) ==
               {:error, :typ}

      assert License.verify(forged(c.key.ce, claims, %{"alg" => "EdDSA"}), c.context) ==
               {:error, :alg}

      assert License.verify(forged(c.key.ce, claims, %{"alg" => "none"}), c.context) ==
               {:error, :alg}

      {_modules, public} = c.key.ce |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()

      for field <- [%{"jwk" => public}, %{"jku" => "https://k.example"}, %{"x5u" => "https://x"}] do
        assert License.verify(sign(c.key, claims, field), c.context) == {:error, :key_in_header}
      end
    end

    test "signed with an unknown or a revoked key", c do
      claims = claims(@sub, @now)

      assert License.verify(sign(signing_key(), claims), c.context) == {:error, :kid_unknown}

      revoked = %{c.context | revoked_kids: MapSet.new([kid(c.key, :ce)])}
      assert License.verify(sign(c.key, claims), revoked) == {:error, :kid_revoked}
    end

    test "with a kid it does not sign for", c do
      other = new_key()
      trusted = %{jwk: JOSE.JWK.to_public(other), role: :community, edition: :ce, online: true}
      context = %{c.context | keys: Map.put(c.context.keys, JOSE.JWK.thumbprint(other), trusted)}

      token = sign(c.key, claims(@sub, @now), %{"kid" => JOSE.JWK.thumbprint(other)})

      assert License.verify(token, context) == {:error, :signature}
    end

    test "signed with a key of the other edition", c do
      assert License.verify(sign(c.key.ce, ee_claims(@sub, @now)), c.context) ==
               {:error, :kid_edition}

      assert License.verify(sign(c.key.ee, claims(@sub, @now)), c.context) ==
               {:error, :kid_edition}
    end

    test "a CE license with report none signed by the CE key", c do
      assert License.verify(sign(c.key.ce, claims(@sub, @now, %{"report" => "none"})), c.context) ==
               {:error, :kid_edition}
    end

    test "when its jti is revoked", c do
      claims = claims(@sub, @now)

      assert License.verify(sign(c.key, claims), %{
               c.context
               | revoked_jtis: MapSet.new([claims["jti"]])
             }) == {:error, :jti_revoked}
    end

    test "as an EE license with a past exp, with no exp, or with an exp before nbf", c do
      assert refused(c, ee_claims(@sub, @now, nbf: @now - 10 * @day, exp: @now)) ==
               {:error, :expired}

      assert refused(c, Map.delete(ee_claims(@sub, @now), "exp")) == {:error, :exp}

      assert refused(c, ee_claims(@sub, @now, nbf: @now + @day, exp: @now + @day)) ==
               {:error, :exp}
    end

    test "as a CE license with an exp or with features", c do
      assert refused(c, claims(@sub, @now, %{"exp" => @now + @day})) == {:error, :exp}
      assert refused(c, claims(@sub, @now, %{"features" => ["sso"]})) == {:error, :features}
    end

    test "with a report outside 1 to 30 that is not none", c do
      for report <- [0, 31, "7", "never", nil] do
        assert refused(c, claims(@sub, @now, %{"report" => report})) == {:error, :report}
      end
    end

    test "issued ahead of the clock by more than 60 seconds", c do
      assert {:ok, _license} = License.verify(sign(c.key, claims(@sub, @now + 60)), c.context)
      assert refused(c, claims(@sub, @now + 61)) == {:error, :iat}
    end

    test "with an unknown edition, or a claim missing", c do
      assert refused(c, claims(@sub, @now, %{"edition" => "enterprise"})) == {:error, :edition}

      for claim <- ["org", "jti", "iat", "nbf"] do
        assert refused(c, claims(@sub, @now, %{claim => :drop})) == {:error, :claims}
      end
    end

    test "when it is not a token", c do
      for token <- ["", "a.b.c", "not a token", 42, String.duplicate("a", 16_001)] do
        assert License.verify(token, c.context) == {:error, :malformed}
      end
    end
  end

  test "an EE license whose exp passed less than a day ago is still held when loaded again", c do
    token = sign(c.key, ee_claims(@sub, @now - 30 * @day, exp: @now - @day + 1))

    assert {:ok, %License{}} = License.verify(token, %{c.context | margin: @day})
    assert License.verify(token, c.context) == {:error, :expired}
  end

  defp refused(c, claims), do: License.verify(sign(c.key, claims), c.context)

  # A token with a header JOSE would not sign with an Ed25519 key: the check refuses its header
  # before it reads the signature.
  defp forged(key, claims, header) do
    header = Map.merge(%{"typ" => "ehos-license+jwt", "kid" => JOSE.JWK.thumbprint(key)}, header)
    encode = &Base.url_encode64(Jason.encode!(&1), padding: false)
    encode.(header) <> "." <> encode.(claims) <> ".c2lnbmF0dXJl"
  end

  defp context(key) do
    %{
      keys: trusted([key]).keys,
      revoked_kids: MapSet.new(),
      revoked_jtis: MapSet.new(),
      sub: @sub,
      now: @now,
      margin: 0,
      from_report: false
    }
  end
end
