defmodule Ehos.LicensingProtocolExamplesTest do
  # D-212 and the licensing plan's decision 5: the examples that eh-os and the license
  # server both test against are well formed, and every signed token in them holds.
  use ExUnit.Case, async: true

  alias Ehos.LicensingProtocolExamples, as: Examples

  @license_typ "ehos-license+jwt"
  @statement_typ "ehos-key-revocation+jwt"
  @report_typ "ehos-report+jwt"
  @assertion_typ "ehos-registration+jwt"

  @report_minimum ~w(iss aud iat jti license version)
  @report_full @report_minimum ++ ~w(applications utility_services environments features_in_use)

  @license_ce ~w(iss sub org edition features report jti iat nbf)
  @license_ee @license_ce ++ ~w(exp)
  @statement_claims ~w(iss iat jti revoked_kid)
  @assertion_claims ~w(iss sub aud iat exp jti cnf)

  # D-236: the keys marked with each edition, its signing key and its standby key. A key marked
  # `ee` signs EE licenses and CE licenses with `report` `none`; one marked `ce` signs the other CE
  # licenses.
  @keys_of_edition %{"ce" => ~w(ce ce_standby), "ee" => ~w(ee ee_standby)}
  @standby_of %{"ce" => "ce_standby", "ee" => "ee_standby"}

  # D-212's "small skew": how far ahead of the receiver's clock an `iat` may be.
  @skew 60
  # How old a report may be when the server receives it, and how long an assertion lives.
  @max_age 300

  setup_all do
    files =
      Examples.dir()
      |> Path.join("*.json")
      |> Path.wildcard()
      |> Enum.reject(&(Path.basename(&1) == "test_keys.json"))
      |> Map.new(fn path -> {Path.basename(path), path |> File.read!() |> Jason.decode!()} end)

    %{files: files}
  end

  describe "the files" do
    test "are exactly the examples the module builds, byte for byte", %{files: files} do
      built = Examples.examples()

      assert Map.keys(files) |> Enum.sort() == Map.keys(built) |> Enum.sort()

      for {file, example} <- built do
        assert File.read!(Path.join(Examples.dir(), file)) == Examples.encode(example),
               "#{file} differs from Ehos.LicensingProtocolExamples; write the examples again"
      end
    end

    test "each names itself, says what it shows, and holds one request and its answer", %{
      files: files
    } do
      for {file, example} <- files do
        assert example["name"] <> ".json" == file
        assert is_binary(example["description"]) and example["description"] != ""
        assert is_integer(example["time"])
        assert example["request"]["method"] == "POST"

        assert example["request"]["path"] in ~w(/oauth/device_authorization /oauth/token /api/v1/reports)

        assert is_map(example["request"]["headers"])
        assert example["response"]["status"] in [200, 400]
        assert example["response"]["headers"]["content-type"] == "application/json"
        assert is_map(example["response"]["body"])
      end
    end

    test "decode every token they carry, and nothing else", %{files: files} do
      for {file, example} <- files do
        tokens = tokens(example)
        pointers = Enum.map(example["decoded"], & &1["at"])

        assert Enum.sort(pointers) == Enum.sort(Map.keys(tokens)), file

        for %{"at" => at, "header" => header, "claims" => claims} <- example["decoded"] do
          token = Map.fetch!(tokens, at)
          assert JOSE.JWS.peek_protected(token) |> Jason.decode!() == header, "#{file} #{at}"
          assert JOSE.JWS.peek_payload(token) |> Jason.decode!() == claims, "#{file} #{at}"
        end
      end
    end

    test "hold test keys that no file a release or the chart is built from names" do
      names = for {_role, map} <- test_keys(), field <- ~w(kid x d), do: map[field]

      {tracked, 0} =
        System.cmd("git", ["ls-files", "--", "priv", "config", "lib", "rel", "deploy"])

      for path <- String.split(tracked, "\n", trim: true),
          contents = File.read!(path),
          name <- names do
        refute String.contains?(contents, name),
               "#{path} names a test key of the licensing protocol"
      end
    end
  end

  describe "the test keys" do
    test "are Ed25519 keys whose kid is the RFC 7638 thumbprint of the key" do
      for {role, map} <- test_keys() do
        assert map["kty"] == "OKP" and map["crv"] == "Ed25519", role
        assert map["kid"] == Examples.kid(role), role
      end
    end
  end

  describe "registration" do
    test "the device authorization answer has RFC 8628's fields", %{files: files} do
      body = files["01-device-authorization.json"]["response"]["body"]

      assert is_binary(body["device_code"])
      assert body["user_code"] =~ ~r/\A[BCDFGHJKLMNPQRSTVWXZ]{4}-[BCDFGHJKLMNPQRSTVWXZ]{4}\z/
      assert body["verification_uri"] == Examples.server() <> "/register"
      assert String.starts_with?(body["verification_uri_complete"], body["verification_uri"])
      assert body["expires_in"] > 0
      assert body["interval"] > 0
    end

    test "every poll uses the device code of the answer, and the errors are RFC 8628's", %{
      files: files
    } do
      device_code = files["01-device-authorization.json"]["response"]["body"]["device_code"]

      errors =
        for {_file, %{"request" => %{"path" => "/oauth/token"} = request} = example} <- files,
            example["response"]["status"] == 400 do
          assert request["form"]["grant_type"] == "urn:ietf:params:oauth:grant-type:device_code"
          assert request["form"]["device_code"] == device_code
          assert example["response"]["headers"]["cache-control"] == "no-store"
          example["response"]["body"]["error"]
        end

      assert Enum.sort(errors) ==
               Enum.sort(~w(authorization_pending slow_down access_denied expired_token))
    end

    test "every assertion is signed by the key it carries, whose thumbprint is the client", %{
      files: files
    } do
      for {file, %{"request" => %{"form" => form}} = example} <- files do
        assertion = form["client_assertion"]

        assert form["client_assertion_type"] ==
                 "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"

        {header, claims} = verified!(assertion, JOSE.JWK.from_map(cnf_key(assertion)))
        installation = form["client_id"]

        assert header["typ"] == @assertion_typ, file
        assert header["kid"] == installation, file
        assert JOSE.JWK.thumbprint(JOSE.JWK.from_map(claims["cnf"]["jwk"])) == installation, file
        refute Map.has_key?(claims["cnf"]["jwk"], "d"), file
        assert claims["iss"] == installation and claims["sub"] == installation, file
        assert claims["aud"] == Examples.server(), file
        assert claims["iat"] == example["time"], file
        assert claims["exp"] > claims["iat"] and claims["exp"] - claims["iat"] <= @max_age, file
        assert Enum.sort(Map.keys(claims)) == Enum.sort(@assertion_claims), file
      end
    end

    test "every assertion has a jti of its own", %{files: files} do
      jtis =
        for {_file, %{"request" => %{"form" => form}}} <- files,
            do:
              JOSE.JWS.peek_payload(form["client_assertion"]) |> Jason.decode!() |> Map.get("jti")

      assert Enum.uniq(jtis) == jtis
    end

    test "success gives the CE license as the access token", %{files: files} do
      body = files["06-token-success.json"]["response"]["body"]

      assert body["token_type"] == "N_A"

      assert %{"edition" => "ce"} =
               license!(body["access_token"], "ce", files["06-token-success.json"])
    end
  end

  describe "the report" do
    test "is signed by the installation's key and has exactly D-212's fields", %{files: files} do
      for {file, %{"request" => %{"path" => "/api/v1/reports", "body" => body}}} <- files,
          file != "15-report-refused-signature.json" do
        {header, claims} = verified!(body, JOSE.JWK.from_map(Examples.public("installation")))

        assert header["typ"] == @report_typ, file
        assert header["kid"] == Examples.kid("installation"), file
        assert claims["iss"] == Examples.kid("installation"), file

        assert Enum.sort(Map.keys(claims)) in [
                 Enum.sort(@report_minimum),
                 Enum.sort(@report_full)
               ],
               file
      end
    end

    test "is addressed to the server, except in the refusal that shows the other address", %{
      files: files
    } do
      for {file, %{"request" => %{"path" => "/api/v1/reports", "body" => body}}} <- files do
        aud = JOSE.JWS.peek_payload(body) |> Jason.decode!() |> Map.get("aud")

        if file == "12-report-refused-audience.json",
          do: assert(aud != Examples.server()),
          else: assert(aud == Examples.server(), file)
      end
    end

    test "is signed at most 300 seconds before it arrives, except in the refusal of a stale one",
         %{files: files} do
      for {file, %{"request" => %{"path" => "/api/v1/reports", "body" => body}} = example} <-
            files do
        age = example["time"] - peek(body)["iat"]

        if file == "14-report-refused-stale.json",
          do: assert(age > @max_age and example["response"]["body"]["error"] == "stale_report"),
          else: assert(age >= -@skew and age <= @max_age, file)
      end
    end

    test "names the license in force, and only features that license names", %{files: files} do
      ce = peek(files["06-token-success.json"]["response"]["body"]["access_token"])

      ee =
        files["09-report-new-license.json"]["response"]["body"]["licenses"]
        |> Enum.map(&peek/1)
        |> Enum.find(&(&1["edition"] == "ee"))

      for {file, %{"request" => %{"path" => "/api/v1/reports", "body" => body}}} <- files do
        # The EE license reached the installation in 09's answer, and holds until 10's revokes it.
        in_force =
          if file in ~w(10-report-revoked-license.json 11-report-revoked-key.json
                        17-report-wrong-edition-revocation.json),
            do: ee,
            else: ce

        claims = peek(body)

        assert claims["license"] == in_force["jti"], file

        assert Enum.all?(Map.get(claims, "features_in_use", []), &(&1 in in_force["features"])),
               file
      end
    end

    test "with another key's signature does not verify with the installation's key", %{
      files: files
    } do
      body = files["15-report-refused-signature.json"]["request"]["body"]
      jwk = JOSE.JWK.from_map(Examples.public("installation"))

      assert {false, _payload, _jws} = JOSE.JWS.verify_strict(jwk, ["Ed25519"], body)
      verified!(body, JOSE.JWK.from_map(Examples.public("ee")))
      assert peek(body)["iss"] == Examples.kid("installation")

      assert files["15-report-refused-signature.json"]["response"]["body"]["error"] ==
               "invalid_signature"
    end

    test "the minimal report carries only the installation, the license and the version", %{
      files: files
    } do
      claims =
        JOSE.JWS.peek_payload(files["08-report-minimal.json"]["request"]["body"])
        |> Jason.decode!()

      assert Enum.sort(Map.keys(claims)) == Enum.sort(@report_minimum)
    end

    test "a replay is the same bytes as a report the server answered", %{files: files} do
      assert files["13-report-refused-replay.json"]["request"]["body"] ==
               files["07-report-nothing-new.json"]["request"]["body"]

      assert files["13-report-refused-replay.json"]["response"]["body"]["error"] ==
               "replayed_report"
    end

    test "a refusal says why, with an error code and a description", %{files: files} do
      for {file,
           %{
             "request" => %{"path" => "/api/v1/reports"},
             "response" => %{"status" => 400} = response
           }} <-
            files do
        assert response["body"]["error"] in ~w(invalid_audience replayed_report stale_report invalid_signature),
               file

        assert is_binary(response["body"]["error_description"]), file
      end
    end
  end

  describe "the answers to a report" do
    test "carry licenses that pass every check of D-212, for the installation that reported", %{
      files: files
    } do
      for {file,
           %{"response" => %{"status" => 200, "body" => %{"licenses" => licenses}}} = example} <-
            files,
          file != "16-report-wrong-edition-key.json",
          token <- licenses do
        claims = license!(token, signer_role(token), example)
        assert claims["sub"] == Examples.kid("installation"), file
      end
    end

    test "an EE license signed with the CE key is refused, and the CE license beside it is kept",
         %{files: files} do
      example = files["16-report-wrong-edition-key.json"]
      [ce, forged] = example["response"]["body"]["licenses"]

      assert %{"edition" => "ce"} = license!(ce, "ce", example)

      # Every other check holds, so only the rule that a key signs its own edition refuses it.
      assert %{"edition" => "ee"} = license!(forged, "ce", example, edition_check: false)
      refute signer_role(forged) in @keys_of_edition["ee"]
    end

    test "a statement in which the CE standby key revokes the EE key is refused, and the EE license is kept",
         %{files: files} do
      example = files["17-report-wrong-edition-revocation.json"]
      [statement] = example["response"]["body"]["revoked_keys"]
      [ce, ee] = example["response"]["body"]["licenses"]

      # The signature holds, so only the rule on the edition of the standby key refuses it.
      {header, claims} = verified!(statement, JOSE.JWK.from_map(Examples.public("ce_standby")))
      assert header["typ"] == @statement_typ
      assert header["kid"] == Examples.kid("ce_standby")
      assert claims["iss"] == Examples.server()
      assert claims["iat"] <= example["time"] + @skew
      assert Enum.sort(Map.keys(claims)) == Enum.sort(@statement_claims)
      assert claims["revoked_kid"] == Examples.kid("ee")
      refute header["kid"] == Examples.kid(@standby_of["ee"])

      assert %{"edition" => "ce"} = license!(ce, "ce", example)
      assert %{"edition" => "ee"} = license!(ee, "ee", example)
    end

    test "always list licenses, revoked licenses and revoked keys", %{files: files} do
      for {file,
           %{
             "request" => %{"path" => "/api/v1/reports"},
             "response" => %{"status" => 200, "body" => body}
           }} <-
            files do
        assert Enum.sort(Map.keys(body)) == ~w(licenses revoked_keys revoked_licenses), file
      end
    end

    test "a new license is an EE license that holds after the CE one", %{files: files} do
      example = files["09-report-new-license.json"]

      [ce, ee] =
        Enum.map(example["response"]["body"]["licenses"], &license!(&1, signer_role(&1), example))

      assert signer_role(example["response"]["body"]["licenses"] |> List.last()) == "ee"

      assert ce["edition"] == "ce"
      assert ee["edition"] == "ee"
      assert ee["iat"] > ce["iat"]
      assert ee["nbf"] <= example["time"] and ee["exp"] > example["time"]
    end

    test "a revoked license names a license the installation holds, with its exp", %{files: files} do
      held = files["09-report-new-license.json"]["response"]["body"]["licenses"]
      ee = held |> Enum.map(&peek/1) |> Enum.find(&(&1["edition"] == "ee"))

      assert files["10-report-revoked-license.json"]["response"]["body"]["revoked_licenses"] == [
               %{"jti" => ee["jti"], "exp" => ee["exp"]}
             ]

      refute Enum.any?(
               files["10-report-revoked-license.json"]["response"]["body"]["licenses"],
               &(peek(&1)["jti"] == ee["jti"])
             )
    end

    test "a revoked CE key comes as a statement the CE standby key signed, with the CE license signed again",
         %{files: files} do
      example = files["11-report-revoked-key.json"]
      [statement] = example["response"]["body"]["revoked_keys"]

      {header, claims} = verified!(statement, JOSE.JWK.from_map(Examples.public("ce_standby")))

      assert header["typ"] == @statement_typ
      assert header["kid"] == Examples.kid("ce_standby")
      assert claims["revoked_kid"] == Examples.kid("ce")

      # Only a signing key is revoked by a statement, and only by the standby key of its edition.
      revoked = Enum.find(Map.keys(@standby_of), &(Examples.kid(&1) == claims["revoked_kid"]))
      assert revoked, "a statement revokes only a signing key"
      assert header["kid"] == Examples.kid(@standby_of[revoked])
      assert claims["revoked_kid"] != header["kid"]
      assert claims["iss"] == Examples.server()
      assert claims["iat"] <= example["time"]
      assert is_binary(claims["jti"])
      assert Enum.sort(Map.keys(claims)) == Enum.sort(@statement_claims)

      before =
        files["09-report-new-license.json"]["response"]["body"]["licenses"] |> Enum.map(&peek/1)

      [ce, ee] = example["response"]["body"]["licenses"]
      again = [license!(ce, "ce_standby", example), license!(ee, "ee", example)]

      assert again == before
    end
  end

  ## Helpers

  defp test_keys do
    Examples.dir() |> Path.join("test_keys.json") |> File.read!() |> Jason.decode!()
  end

  # D-236: the edition of the key that may sign a license.
  defp signing_edition(%{"edition" => "ee"}), do: "ee"
  defp signing_edition(%{"edition" => "ce", "report" => "none"}), do: "ee"
  defp signing_edition(%{"edition" => "ce"}), do: "ce"

  # The role of the test key whose `kid` the token's header names.
  defp signer_role(token) do
    kid = token |> JOSE.JWS.peek_protected() |> Jason.decode!() |> Map.fetch!("kid")

    Enum.find_value(test_keys(), fn {role, map} -> if map["kid"] == kid, do: role end) ||
      flunk("#{kid} is the kid of no test key")
  end

  defp peek(token), do: token |> JOSE.JWS.peek_payload() |> Jason.decode!()

  defp cnf_key(token), do: peek(token)["cnf"]["jwk"]

  # The signature holds under Ed25519 only, and the header carries no key of its own.
  defp verified!(token, jwk) do
    assert {true, payload, _jws} = JOSE.JWS.verify_strict(jwk, ["Ed25519"], token)
    header = token |> JOSE.JWS.peek_protected() |> Jason.decode!()

    assert header["alg"] == "Ed25519"
    refute Enum.any?(~w(jwk jku x5u x5c), &Map.has_key?(header, &1))

    {header, Jason.decode!(payload)}
  end

  # D-212, "The governance plane checks a license with no network call", at the example's time.
  defp license!(token, role, example, opts \\ []) do
    {header, claims} = verified!(token, JOSE.JWK.from_map(Examples.public(role)))
    now = example["time"]

    if Keyword.get(opts, :edition_check, true) do
      assert role in Map.fetch!(@keys_of_edition, signing_edition(claims)),
             "a #{role} key signed an #{claims["edition"]} license with report #{claims["report"]}"
    end

    assert header["typ"] == @license_typ
    assert header["kid"] == Examples.kid(role)
    assert claims["iss"] == Examples.server()
    assert claims["sub"] == Examples.kid("installation")
    assert is_binary(claims["org"]) and is_binary(claims["jti"])
    assert claims["iat"] <= now + @skew
    assert claims["report"] == "none" or claims["report"] in 1..30
    assert is_list(claims["features"])

    case claims["edition"] do
      "ce" ->
        assert claims["features"] == []
        assert Enum.sort(Map.keys(claims)) == Enum.sort(@license_ce)

      "ee" ->
        assert Enum.sort(Map.keys(claims)) == Enum.sort(@license_ee)
        assert is_integer(claims["exp"]) and claims["exp"] > claims["nbf"]
        assert claims["exp"] > now
    end

    claims
  end

  # Every compact JWS in an example, by its JSON pointer.
  defp tokens(example), do: tokens(example, "") |> Map.new()

  defp tokens(map, at) when is_map(map),
    do:
      Enum.flat_map(map, fn {key, value} ->
        if(key == "decoded", do: [], else: tokens(value, "#{at}/#{key}"))
      end)

  defp tokens(list, at) when is_list(list),
    do:
      list
      |> Enum.with_index()
      |> Enum.flat_map(fn {value, index} -> tokens(value, "#{at}/#{index}") end)

  defp tokens(value, at) when is_binary(value) do
    if value =~ ~r/\A[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\z/,
      do: [{at, value}],
      else: []
  end

  defp tokens(_value, _at), do: []
end
