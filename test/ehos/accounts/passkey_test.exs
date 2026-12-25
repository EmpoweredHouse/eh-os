defmodule Ehos.Accounts.PasskeyTest do
  # D-257: `wax_`'s part of a passkey, on answers that Chromium's virtual authenticator gave to
  # known challenges (`test/support/fixtures/passkeys/recorded.json`): one authenticator that
  # verifies its user, and one that does not. The answers name the origin and the user handle they
  # were made for, so these tests use those, not the console's.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures

  alias Ehos.Accounts.SecondFactor.{Factor, Passkey, PasskeyChallenge}

  @moduletag evidence: "D-257"

  @recorded "test/support/fixtures/passkeys/recorded.json" |> File.read!() |> JSON.decode!()
  @rp %{id: @recorded["rp_id"], origin: @recorded["origin"], name: "EHOS"}
  @now ~U[2026-12-24 12:00:00Z]

  setup do
    Hammox.stub(Ehos.ClockMock, :utc_now, fn -> @now end)
    :ok
  end

  describe "registered/3" do
    test "answers the passkey of a registration with user verification, with the user handle" do
      registration = @recorded["verified"]["registration"]

      assert {:ok, credential} =
               Passkey.registered(challenge(:registration), handle(), registration)

      assert %{
               credential_id: credential.credential_id,
               transports: credential.transports,
               user_handle: credential.user_handle,
               sign_count: credential.sign_count,
               algorithm: credential.public_key[3]
             } == %{
               credential_id: decode(registration["id"]),
               transports: ["internal"],
               user_handle: handle(),
               sign_count: 1,
               algorithm: -7
             }
    end

    test "refuses an authenticator that did not verify its user" do
      assert Passkey.registered(
               challenge(:registration),
               handle(),
               @recorded["unverified"]["registration"]
             ) == {:error, :invalid_passkey}
    end

    test "refuses an answer to another challenge" do
      {other, _options} = Passkey.registration(@rp, {handle(), "a@example.com"}, [])

      assert Passkey.registered(other, handle(), @recorded["verified"]["registration"]) ==
               {:error, :invalid_passkey}
    end

    test "refuses a passkey made at another address" do
      challenge =
        %{
          challenge(:registration)
          | origin: "https://console.other.example",
            rp_id: "other.example"
        }

      assert Passkey.registered(challenge, handle(), @recorded["verified"]["registration"]) ==
               {:error, :invalid_passkey}
    end

    test "refuses an answer that does not decode" do
      registration = %{@recorded["verified"]["registration"] | "attestation_object" => "%%%"}

      assert Passkey.registered(challenge(:registration), handle(), registration) ==
               {:error, :invalid_passkey}
    end

    test "refuses an attestation that is not an authenticator's, and does not fail" do
      verified = @recorded["verified"]["registration"]

      for attestation <- [
            %{"fmt" => "none"},
            %{"fmt" => "none", "attStmt" => %{}, "authData" => "text, not bytes"},
            %{"fmt" => "none", "attStmt" => [], "authData" => %CBOR.Tag{tag: :bytes, value: ""}},
            %{"fmt" => 1, "attStmt" => %{}, "authData" => %CBOR.Tag{tag: :bytes, value: ""}},
            [1, 2]
          ] do
        registration = %{verified | "attestation_object" => encode(CBOR.encode(attestation))}

        assert Passkey.registered(challenge(:registration), handle(), registration) ==
                 {:error, :invalid_passkey}
      end
    end

    # A browser asked for no attestation sends "none", or "packed" from an authenticator that
    # attests itself: `wax_` raises on the other formats' statements and on a key without its parts.
    test "refuses another format's statement, or a key without its parts, and does not fail" do
      {challenge, options} = Passkey.registration(@rp, {handle(), "a@example.com"}, [])

      {_soft, registration} =
        Ehos.SoftAuthenticator.register(Ehos.SoftAuthenticator.new(), options, @rp.origin)

      made = attestation(registration)
      keyless = key_replaced(made["authData"], %{1 => 2, 3 => -7})

      off_curve =
        key_replaced(made["authData"], %{
          1 => 2,
          3 => -7,
          -1 => 1,
          -2 => %CBOR.Tag{tag: :bytes, value: <<1::256>>},
          -3 => %CBOR.Tag{tag: :bytes, value: <<1::256>>}
        })

      short_rsa =
        key_replaced(made["authData"], %{
          1 => 3,
          3 => -257,
          -1 => %CBOR.Tag{tag: :bytes, value: <<255::1024>>},
          -2 => %CBOR.Tag{tag: :bytes, value: <<1, 0, 1>>}
        })

      tagged_key =
        key_replaced(made["authData"], %{1 => 2, 3 => -7, -1 => %CBOR.Tag{tag: 1, value: 1}})

      tagged_extension = extended(made["authData"], %{"x" => %CBOR.Tag{tag: 1, value: 1}})

      signed = %{"alg" => -7, "sig" => %CBOR.Tag{tag: :bytes, value: <<1, 2>>}}

      for attestation <- [
            %{made | "fmt" => "apple", "attStmt" => %{"x5c" => "x"}},
            %{made | "fmt" => "apple", "attStmt" => %{"x5c" => [made["authData"]]}},
            %{made | "fmt" => "packed", "attStmt" => signed, "authData" => keyless},
            %{made | "fmt" => "packed", "attStmt" => signed, "authData" => off_curve},
            %{made | "fmt" => "packed", "attStmt" => %CBOR.Tag{tag: :bytes, value: "x"}},
            %{made | "attStmt" => %CBOR.Tag{tag: :bytes, value: "x"}},
            %{made | "authData" => keyless},
            %{made | "authData" => off_curve},
            %{made | "authData" => short_rsa},
            %{made | "authData" => tagged_key},
            %{made | "authData" => tagged_extension},
            Map.put(made, "x", %CBOR.Tag{tag: 1, value: 1})
          ] do
        registration = %{registration | "attestation_object" => encode(CBOR.encode(attestation))}

        assert Passkey.registered(challenge, handle(), registration) == {:error, :invalid_passkey}
      end

      assert {:ok, _credential} = Passkey.registered(challenge, handle(), registration)
    end

    test "refuses client data that is not a registration's, and does not fail" do
      verified = @recorded["verified"]["registration"]

      for client_data <- [~s({}), ~s({"type":"webauthn.get","challenge":"x"}), ~s([1000])] do
        registration = %{verified | "client_data_json" => encode(client_data)}

        assert Passkey.registered(challenge(:registration), handle(), registration) ==
                 {:error, :invalid_passkey}
      end
    end
  end

  describe "used/3" do
    setup do
      %{factor: factor(:verified)}
    end

    test "accepts a passkey the browser found itself, and keeps its signature count", c do
      assert Passkey.used(@rp, answer(:discoverable), finder(c.factor)) == {:ok, c.factor}

      # The recorded authenticator counted 1 at the registration, and 2 here.
      assert Repo.get!(Factor, c.factor.id).passkey_sign_count == 2

      assert [%PasskeyChallenge{challenge_hash: hash, expires_at: expires_at}] =
               Repo.all(PasskeyChallenge)

      assert {hash, expires_at} ==
               {:crypto.hash(:sha256, bytes(:discoverable)), DateTime.add(@now, 360)}
    end

    test "accepts a passkey among those the options allowed, with a count that grew", c do
      assert {:ok, _factor} = Passkey.used(@rp, answer(:discoverable), finder(c.factor))
      found = Repo.get!(Factor, c.factor.id)

      assert Passkey.used(@rp, answer(:allowed), finder(c.factor)) == {:ok, found}

      assert Repo.get!(Factor, c.factor.id).passkey_sign_count == 3
    end

    # A passkey that counts nothing would pass the count again: only the kept challenge refuses.
    test "accepts an answer once" do
      {soft, factor} = soft_factor(Ehos.SoftAuthenticator.new(sign_count: 0))
      answer = soft_assertion(soft)

      assert {:ok, _factor} = Passkey.used(@rp, answer, finder(factor))

      assert Passkey.used(@rp, answer, finder(factor)) ==
               {:error, {:invalid_passkey, factor.person_id}}
    end

    test "clears the challenges answered that ended, as it keeps one", c do
      Repo.insert!(%PasskeyChallenge{
        challenge_hash: :crypto.hash(:sha256, "old"),
        expires_at: @now,
        inserted_at: DateTime.add(@now, -300)
      })

      assert {:ok, _factor} = Passkey.used(@rp, answer(:discoverable), finder(c.factor))

      assert [%PasskeyChallenge{challenge_hash: hash}] = Repo.all(PasskeyChallenge)
      assert hash == :crypto.hash(:sha256, bytes(:discoverable))
    end

    test "refuses an answer to another challenge than the caller's, and keeps nothing", c do
      answer = %{answer(:discoverable) | challenge: bytes(:allowed)}

      assert Passkey.used(@rp, answer, finder(c.factor)) == {:error, :invalid_passkey}
      assert Repo.all(PasskeyChallenge) == []
    end

    test "refuses an answer without the caller's challenge", c do
      answer = Map.delete(answer(:discoverable), :challenge)

      assert Passkey.used(@rp, answer, finder(c.factor)) == {:error, :invalid_passkey}
    end

    test "refuses client data that holds no challenge, and does not fail", c do
      for client_data <- [~s({}), ~s({"challenge":5}), ~s([1000]), ~s("text")] do
        answer = %{answer(:discoverable) | "client_data_json" => encode(client_data)}

        assert Passkey.used(@rp, answer, finder(c.factor)) == {:error, :invalid_passkey}
      end
    end

    test "refuses a count that did not grow, as from a copy of the passkey", c do
      Repo.update_all(Factor, set: [passkey_sign_count: 5])

      assert Passkey.used(@rp, answer(:allowed), finder(c.factor)) ==
               {:error, {:invalid_passkey, c.factor.person_id}}
    end

    test "accepts a passkey that counts nothing, each time" do
      {soft, factor} = soft_factor(Ehos.SoftAuthenticator.new(sign_count: 0))

      for _use <- 1..2 do
        assert {:ok, _factor} = Passkey.used(@rp, soft_assertion(soft), finder(factor))
      end
    end

    test "refuses a count of 0 from a passkey that counted before" do
      {soft, factor} = soft_factor(Ehos.SoftAuthenticator.new(sign_count: 0))
      Repo.update_all(from(f in Factor, where: f.id == ^factor.id), set: [passkey_sign_count: 5])

      assert Passkey.used(@rp, soft_assertion(soft), finder(factor)) ==
               {:error, {:invalid_passkey, factor.person_id}}
    end

    test "refuses an authenticator that did not verify its user" do
      factor = factor(:unverified)

      assert Passkey.used(@rp, answer(:allowed, "unverified"), finder(factor)) ==
               {:error, {:invalid_passkey, factor.person_id}}
    end

    test "refuses a passkey that names another person than its own", c do
      answer = %{answer(:discoverable) | "user_handle" => encode(<<9::128>>)}

      assert Passkey.used(@rp, answer, finder(c.factor)) ==
               {:error, {:invalid_passkey, c.factor.person_id}}
    end

    test "refuses an answer made at another address", c do
      rp = %{@rp | origin: "https://console.other.example", id: "other.example"}

      assert Passkey.used(rp, answer(:discoverable), finder(c.factor)) ==
               {:error, {:invalid_passkey, c.factor.person_id}}
    end

    test "answers :unknown_passkey for a passkey that no factor holds" do
      assert Passkey.used(@rp, answer(:discoverable), fn _id -> nil end) ==
               {:error, :unknown_passkey}
    end

    # `wax_` raises on CBOR in the extensions that is not what an authenticator writes. The
    # answers are signed, so only the check of the extensions refuses them.
    test "refuses signed extensions an authenticator does not write, and accepts plain ones" do
      plain = CBOR.encode(%{"credProtect" => 2})
      {soft, factor} = soft_factor(Ehos.SoftAuthenticator.new(extensions: plain))

      assert {:ok, _factor} = Passkey.used(@rp, soft_assertion(soft), finder(factor))

      for extensions <- [
            CBOR.encode(%{"x" => %CBOR.Tag{tag: 1, value: 1}}),
            plain <> <<0>>,
            ""
          ] do
        signed = soft_assertion(%{soft | extensions: extensions})

        assert Passkey.used(@rp, signed, finder(factor)) ==
                 {:error, {:invalid_passkey, factor.person_id}}
      end
    end

    test "refuses what is not an answer", c do
      answer = %{"client_data_json" => String.duplicate("A", 20_000), challenge: bytes(:allowed)}

      assert Passkey.used(@rp, answer, finder(c.factor)) == {:error, :invalid_passkey}
      assert Passkey.used(@rp, "an answer", finder(c.factor)) == {:error, :invalid_passkey}
    end
  end

  describe "sign_in_options/2" do
    test "gives a new challenge with the passkeys allowed, and keeps nothing" do
      {bytes, options} = Passkey.sign_in_options(@rp, ["id-1"])

      assert options == %{
               "challenge" => encode(bytes),
               "rpId" => "localhost",
               "allowCredentials" => [%{"type" => "public-key", "id" => encode("id-1")}],
               "userVerification" => "required",
               "timeout" => 120_000
             }

      assert byte_size(bytes) == 32
      assert Repo.all(PasskeyChallenge) == []
    end
  end

  # The recorded challenge of `name`, as a registration's challenge that EHOS made.
  defp challenge(name) do
    {challenge, _options} = Passkey.registration(@rp, {handle(), "a@example.com"}, [])
    %{challenge | bytes: bytes(name)}
  end

  # The recorded answer of `authenticator` to the challenge `name`, which the caller put back.
  defp answer(name, authenticator \\ "verified"),
    do: Map.put(@recorded[authenticator][Atom.to_string(name)], :challenge, bytes(name))

  # The recorded authenticator's passkey, kept as a factor of a person. One that does not verify
  # its user is checked without asking for it, as EHOS never checks one.
  defp factor(authenticator) do
    challenge = %{challenge(:registration) | user_verification: "discouraged"}

    {:ok, credential} =
      Passkey.registered(
        challenge,
        handle(),
        @recorded[Atom.to_string(authenticator)]["registration"]
      )

    person_fixture()
    |> Factor.passkey_changeset(%{name: "Laptop"}, credential)
    |> Repo.insert!()
  end

  # A passkey of the software authenticator, kept as a factor of a person.
  defp soft_factor(soft) do
    {challenge, options} = Passkey.registration(@rp, {handle(), "a@example.com"}, [])
    {soft, registration} = Ehos.SoftAuthenticator.register(soft, options, @rp.origin)
    {:ok, credential} = Passkey.registered(challenge, handle(), registration)

    factor =
      person_fixture()
      |> Factor.passkey_changeset(%{name: "Key"}, credential)
      |> Repo.insert!()

    {soft, factor}
  end

  defp soft_assertion(soft) do
    {bytes, options} = Passkey.sign_in_options(@rp, [])
    {_soft, assertion} = Ehos.SoftAuthenticator.assert(soft, options, @rp.origin)
    Map.put(assertion, :challenge, bytes)
  end

  defp finder(factor) do
    fn id -> if id == factor.passkey_credential_id, do: Repo.get!(Factor, factor.id) end
  end

  defp attestation(registration) do
    {:ok, attestation, ""} = registration["attestation_object"] |> decode() |> CBOR.decode()
    attestation
  end

  # The authenticator data `tag` holds, with `key` as the new passkey's key.
  defp key_replaced(%CBOR.Tag{value: data} = tag, key) do
    <<head::binary-size(53), length::16, id::binary-size(length), _key::binary>> = data
    %{tag | value: <<head::binary, length::16, id::binary, CBOR.encode(key)::binary>>}
  end

  # The authenticator data `tag` holds, with the flag ED set and `extensions` after the key.
  defp extended(%CBOR.Tag{value: data} = tag, extensions) do
    <<rp_id_hash::binary-32, flags, rest::binary>> = data
    extended = <<rp_id_hash::binary, Bitwise.bor(flags, 0x80), rest::binary>>
    %{tag | value: extended <> CBOR.encode(extensions)}
  end

  defp bytes(name), do: :binary.list_to_bin(@recorded["challenges"][Atom.to_string(name)])
  defp handle, do: decode(@recorded["user_handle"])
  defp decode(value), do: Base.url_decode64!(value, padding: false)
  defp encode(bytes), do: Base.url_encode64(bytes, padding: false)
end
