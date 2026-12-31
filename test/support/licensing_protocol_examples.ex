defmodule Ehos.LicensingProtocolExamples do
  @moduledoc """
  The example exchanges of the licensing protocol (D-212): what an installation sends
  `get-license.empowered.house` and what the server answers, as the files in
  `test/support/fixtures/licensing/protocol/` hold them. eh-os's tests replay them against its
  client, and `ehos_license`'s CI checks its server against a copy of them (the plan's decision 5).

  Every example is built here, from the test keys in `test_keys.json` and a fixed clock, so an
  example changes in code and is written again with

      MIX_ENV=test mix run --no-start -e "Ehos.LicensingProtocolExamples.write!()"

  and `Ehos.LicensingProtocolExamplesTest` fails while a file and this module differ. Ed25519
  signatures are deterministic, so the same keys and claims give the same bytes.

  The keys are test keys: they live in test support only, and no release trusts them, which
  `Ehos.LicensingProtocolExamplesTest` holds by looking for them in the tracked files a release or
  the chart is built from.
  """

  @dir Path.expand("fixtures/licensing/protocol", __DIR__)

  @server "https://get-license.empowered.house"
  @alg "Ed25519"

  # 16 December 2026, 10:00 UTC: the registration. A report follows every 7 days.
  @t0 1_797_415_200
  @day 86_400
  @first_report @t0 + 7 * @day
  @second_report @t0 + 14 * @day
  @ee_from @t0 + 3 * @day
  # 19 March 2027, 10:00 UTC: three months after the EE license starts.
  @ee_until 1_805_450_400

  # D-251: a person asks for Enterprise on the page 6 days after the registration, so the first
  # report finds the request waiting. EmpoweredHouse's internal targets are a decision within 2
  # days and the license within 1 day of the terms (D-254: sent for earlier releases, shown
  # nowhere). The terms are agreed on 2 January 2027, 10:00 UTC; the EE license is signed 4 hours
  # later and ends on 2 April 2027, 14:00 UTC.
  @asked_at @t0 + 6 * @day
  @third_report @t0 + 21 * @day
  @agreed_at @t0 + 17 * @day
  @requested_ee_from @agreed_at + 4 * 3_600
  @requested_ee_until 1_806_674_400
  @request_id "c7f3e9a1-4b2d-4e8f-a6c5-9d1e0f2b3a01"
  @requested_ee_jti "d4b8f2c6-3e1a-4c7d-b9e5-0a2f1c3d4e33"
  @legal_name "Example Company Ltd"

  # D-249: the image index and the commit of release 1.0.0, which every report names.
  @release_image "sha256:4e7a1c9d0b3f5e8a2c6d1f0b9e8a7c6d5e4f3a2b1c0d9e8f7a6b5c4d3e2f1a0b"
  @release_commit "9b1f3c7d2e4a6b8c0d1e2f3a4b5c6d7e8f9a0b1c"

  @ce_jti "6f1d2c64-2a0e-4c55-9d0b-3b8f0f6c7a11"
  @ee_jti "b3e2a8d4-61f7-4f0a-8a8e-5c2d9e4f1b22"

  @device_code "GmRhmhcxhwAzkoEqiMEg_DnyEysNkuNhszIySk9eS"
  @user_code "KQTR-WMZB"

  @form "application/x-www-form-urlencoded"
  @device_grant "urn:ietf:params:oauth:grant-type:device_code"
  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"

  @doc "The directory that holds the examples and the test keys."
  @spec dir() :: Path.t()
  def dir, do: @dir

  @doc "The address of the license server, every request's `aud` and every license's `iss`."
  @spec server() :: String.t()
  def server, do: @server

  @doc """
  The test keys, by role (D-254): `community` signs CE licenses that report, `enterprise` EE
  licenses that report, `closed_network` EE licenses and CE licenses with `report` `none`,
  `community_recovery` and `enterprise_recovery` revoke and replace a key of their edition, and
  `installation` signs what the installation sends. Each with its private JOSE key, its
  `kid` (the RFC 7638 thumbprint, SHA-256, base64url) and its public half as a JWK map.
  """
  @spec keys() :: %{String.t() => %{jwk: JOSE.JWK.t(), kid: String.t(), public: map()}}
  def keys do
    @dir
    |> Path.join("test_keys.json")
    |> File.read!()
    |> Jason.decode!()
    |> Map.new(fn {role, map} -> {role, key(Map.delete(map, "kid"))} end)
  end

  defp key(map) do
    jwk = JOSE.JWK.from_map(map)
    {_modules, public} = JOSE.JWK.to_public_map(jwk)
    %{jwk: jwk, kid: JOSE.JWK.thumbprint(jwk), public: public}
  end

  @doc "The `kid` of a test key."
  @spec kid(String.t()) :: String.t()
  def kid(role), do: Map.fetch!(keys(), role).kid

  @doc "The public half of a test key, as a JWK map."
  @spec public(String.t()) :: map()
  def public(role), do: Map.fetch!(keys(), role).public

  @doc "Every example, by its file name."
  @spec examples() :: %{String.t() => map()}
  def examples do
    keys = keys()

    Map.new(
      [
        device_authorization(keys),
        token_pending(keys),
        token_slow_down(keys),
        token_denied(keys),
        token_expired(keys),
        token_success(keys),
        report_nothing_new(keys),
        report_minimal(keys),
        report_new_license(keys),
        report_license_gains_feature(keys),
        report_revoked_license(keys),
        report_revoked_key(keys),
        report_refused_audience(keys),
        report_refused_replay(keys),
        report_refused_stale(keys),
        report_refused_signature(keys),
        report_wrong_edition_key(keys),
        report_wrong_edition_revocation(keys),
        report_online_key_no_report(keys),
        report_enterprise_waiting(keys),
        report_enterprise_accepted(keys),
        report_enterprise_terms_agreed(keys),
        report_enterprise_licensed(keys),
        report_enterprise_closed(keys),
        enterprise_page_opened(keys),
        enterprise_page_refused_expired(keys),
        enterprise_page_refused_used(keys)
      ],
      fn example -> {example["name"] <> ".json", example} end
    )
  end

  @doc "Writes every example to its file, as indented JSON."
  @spec write!() :: :ok
  def write! do
    Enum.each(examples(), fn {file, example} ->
      File.write!(Path.join(@dir, file), encode(example))
    end)
  end

  @doc "An example as its file holds it."
  @spec encode(map()) :: String.t()
  def encode(example), do: Jason.encode!(example, pretty: true) <> "\n"

  ## Registration: the device authorization grant (RFC 8628)

  defp device_authorization(keys) do
    assertion = assertion(keys, @t0, "8c1c6f0e-5d2b-4b8e-9a7d-0e3f2a1b4c01")

    example(
      "01-device-authorization",
      "The installation asks for a code to show the administrator. It proves that it holds its key with a signed assertion that carries the public key.",
      @t0,
      %{
        "method" => "POST",
        "path" => "/oauth/device_authorization",
        "headers" => %{"content-type" => @form, "accept" => "application/json"},
        "form" => %{
          "client_id" => keys["installation"].kid,
          "scope" => "license",
          "client_assertion_type" => @assertion_type,
          "client_assertion" => assertion.token
        }
      },
      response(200, %{
        "device_code" => @device_code,
        "user_code" => @user_code,
        "verification_uri" => @server <> "/register",
        "verification_uri_complete" => @server <> "/register?code=" <> @user_code,
        "expires_in" => 900,
        "interval" => 5
      }),
      [decoded("/request/form/client_assertion", assertion)]
    )
  end

  defp token_pending(keys) do
    poll(
      keys,
      "02-token-pending",
      "The administrator has not entered the code yet. The installation polls again after the interval.",
      @t0 + 5,
      "8c1c6f0e-5d2b-4b8e-9a7d-0e3f2a1b4c02",
      response(400, %{"error" => "authorization_pending"}, no_store: true)
    )
  end

  defp token_slow_down(keys) do
    poll(
      keys,
      "03-token-slow-down",
      "The installation polled too often. It adds 5 seconds to its interval, for this poll and every poll after it.",
      @t0 + 7,
      "8c1c6f0e-5d2b-4b8e-9a7d-0e3f2a1b4c03",
      response(400, %{"error" => "slow_down"}, no_store: true)
    )
  end

  defp token_denied(keys) do
    poll(
      keys,
      "04-token-denied",
      "The administrator refused the registration on the license server. The installation stops polling and stays unregistered.",
      @t0 + 20,
      "8c1c6f0e-5d2b-4b8e-9a7d-0e3f2a1b4c04",
      response(400, %{"error" => "access_denied"}, no_store: true)
    )
  end

  defp token_expired(keys) do
    poll(
      keys,
      "05-token-expired",
      "Nobody entered the code before it expired. The installation stops polling; the administrator starts the registration again.",
      @t0 + 905,
      "8c1c6f0e-5d2b-4b8e-9a7d-0e3f2a1b4c05",
      response(400, %{"error" => "expired_token"}, no_store: true)
    )
  end

  defp token_success(keys) do
    ce = license(keys, "community", ce_claims(keys))

    poll(
      keys,
      "06-token-success",
      "The administrator entered the code and chose CE. The answer carries the CE license as its access token; later licenses come with the reports.",
      @t0 + 60,
      "8c1c6f0e-5d2b-4b8e-9a7d-0e3f2a1b4c06",
      response(200, %{"access_token" => ce.token, "token_type" => "N_A"}, no_store: true),
      [decoded("/response/body/access_token", ce)]
    )
  end

  defp poll(keys, name, description, time, jti, response, more \\ []) do
    assertion = assertion(keys, time, jti)

    example(
      name,
      description,
      time,
      %{
        "method" => "POST",
        "path" => "/oauth/token",
        "headers" => %{"content-type" => @form, "accept" => "application/json"},
        "form" => %{
          "grant_type" => @device_grant,
          "device_code" => @device_code,
          "client_id" => keys["installation"].kid,
          "client_assertion_type" => @assertion_type,
          "client_assertion" => assertion.token
        }
      },
      response,
      [decoded("/request/form/client_assertion", assertion) | more]
    )
  end

  # RFC 7523's client assertion, with the installation's public key in `cnf` (RFC 7800): the
  # server learns the key here, and checks that its thumbprint is `iss`.
  defp assertion(keys, time, jti) do
    sign(
      keys,
      "installation",
      %{"typ" => "ehos-registration+jwt", "kid" => keys["installation"].kid},
      %{
        "iss" => keys["installation"].kid,
        "sub" => keys["installation"].kid,
        "aud" => @server,
        "iat" => time,
        "exp" => time + 60,
        "jti" => jti,
        "cnf" => %{"jwk" => keys["installation"].public}
      }
    )
  end

  ## The report and its answers

  defp report_nothing_new(keys) do
    report = report(keys, @first_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b01", @ce_jti, :full)
    ce = license(keys, "community", ce_claims(keys))

    example(
      "07-report-nothing-new",
      "The full report, 7 days after registration. The answer holds every license of the installation that has not ended: here only the CE license it already holds.",
      @first_report,
      report_request(report.token),
      response(200, answer([ce.token], [], [])),
      [decoded("/request/body", report), decoded("/response/body/licenses/0", ce)]
    )
  end

  defp report_minimal(keys) do
    report =
      report(keys, @first_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b02", @ce_jti, :minimal)

    ce = license(keys, "community", ce_claims(keys))

    example(
      "08-report-minimal",
      "An administrator turned the report off: the call carries only the installation, the license, the version, and the digest and commit of the image. The answer is the same as for the full report.",
      @first_report,
      report_request(report.token),
      response(200, answer([ce.token], [], [])),
      [decoded("/request/body", report), decoded("/response/body/licenses/0", ce)]
    )
  end

  defp report_new_license(keys) do
    report = report(keys, @first_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b03", @ce_jti, :full)
    ce = license(keys, "community", ce_claims(keys))
    ee = license(keys, "enterprise", ee_claims(keys))

    example(
      "09-report-new-license",
      "Staff of EmpoweredHouse issued an EE license for three months, and the license server signed it with the Enterprise key. The answer brings it beside the CE license, and the installation keeps both.",
      @first_report,
      report_request(report.token),
      response(200, answer([ce.token, ee.token], [], [])),
      [
        decoded("/request/body", report),
        decoded("/response/body/licenses/0", ce),
        decoded("/response/body/licenses/1", ee)
      ]
    )
  end

  # D-269: the license server signs an EE license for all Enterprise features again at each
  # answer, with every name of its list then: the same jti, iat, nbf and exp, one name more.
  defp report_license_gains_feature(keys) do
    report = report(keys, @second_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b17", @ee_jti, :full)
    ce = license(keys, "community", ce_claims(keys))

    ee =
      license(
        keys,
        "enterprise",
        Map.put(ee_claims(keys), "features", ["required_second_factor"])
      )

    example(
      "29-report-license-gains-feature",
      "The EE license is for all Enterprise features, and the list of features gained one. The answer brings the same EE license, with the same jti, iat, nbf and exp, signed again with the new name; the installation keeps it in place of the one it held.",
      @second_report,
      report_request(report.token),
      response(200, answer([ce.token, ee.token], [], [])),
      [
        decoded("/request/body", report),
        decoded("/response/body/licenses/0", ce),
        decoded("/response/body/licenses/1", ee)
      ]
    )
  end

  defp report_revoked_license(keys) do
    report = report(keys, @second_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b04", @ee_jti, :full)
    ce = license(keys, "community", ce_claims(keys))

    example(
      "10-report-revoked-license",
      "Staff ended the EE license early, after a refund. The answer revokes it by its jti, with its exp, and the CE license is in force again.",
      @second_report,
      report_request(report.token),
      response(200, answer([ce.token], [%{"jti" => @ee_jti, "exp" => @ee_until}], [])),
      [decoded("/request/body", report), decoded("/response/body/licenses/0", ce)]
    )
  end

  defp report_revoked_key(keys) do
    report = report(keys, @second_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b05", @ee_jti, :full)
    ce = license(keys, "community_recovery", ce_claims(keys))
    ee = license(keys, "enterprise", ee_claims(keys))

    statement =
      sign(
        keys,
        "community_recovery",
        %{"typ" => "ehos-key-revocation+jwt", "kid" => keys["community_recovery"].kid},
        %{
          "iss" => @server,
          "iat" => @second_report - @day,
          "jti" => "e4a1c9b2-7d3f-4a6e-9c8b-1f2e3d4c5b01",
          "revoked_kid" => keys["community"].kid
        }
      )

    example(
      "11-report-revoked-key",
      "The Community key leaked, and the Community recovery key replaced it. The answer revokes the Community key's kid with a statement signed by the Community recovery key, and brings the CE license signed again by the Community recovery key, with the same claims. The EE license keeps its signature by the Enterprise key.",
      @second_report,
      report_request(report.token),
      response(200, answer([ce.token, ee.token], [], [statement.token])),
      [
        decoded("/request/body", report),
        decoded("/response/body/licenses/0", ce),
        decoded("/response/body/licenses/1", ee),
        decoded("/response/body/revoked_keys/0", statement)
      ]
    )
  end

  defp report_refused_audience(keys) do
    report =
      report(keys, @first_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b06", @ce_jti, :full,
        aud: "https://license.example"
      )

    example(
      "12-report-refused-audience",
      "A report whose aud is another address, so one sent elsewhere cannot be replayed here. The server refuses it and keeps nothing.",
      @first_report,
      report_request(report.token),
      response(400, %{
        "error" => "invalid_audience",
        "error_description" => "The report is addressed to another server."
      }),
      [decoded("/request/body", report)]
    )
  end

  defp report_refused_replay(keys) do
    # The same bytes as the report of 07-report-nothing-new, sent a second time.
    report = report(keys, @first_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b01", @ce_jti, :full)

    example(
      "13-report-refused-replay",
      "The report of 07-report-nothing-new, sent again. The server has seen its jti and refuses it.",
      @first_report + 30,
      report_request(report.token),
      response(400, %{
        "error" => "replayed_report",
        "error_description" => "The server has already received a report with this jti."
      }),
      [decoded("/request/body", report)]
    )
  end

  defp report_wrong_edition_key(keys) do
    report = report(keys, @first_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b09", @ce_jti, :full)
    ce = license(keys, "community", ce_claims(keys))

    # An EE license signed with the Community key, as one forged with a leaked Community key would be.
    forged = license(keys, "community", ee_claims(keys))

    example(
      "16-report-wrong-edition-key",
      "An answer that brings an EE license signed with the Community key. The installation keeps the CE license and refuses the EE one, because the Community key may sign only CE licenses.",
      @first_report,
      report_request(report.token),
      response(200, answer([ce.token, forged.token], [], [])),
      [
        decoded("/request/body", report),
        decoded("/response/body/licenses/0", ce),
        decoded("/response/body/licenses/1", forged)
      ]
    )
  end

  defp report_wrong_edition_revocation(keys) do
    report = report(keys, @second_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b10", @ee_jti, :full)
    ce = license(keys, "community", ce_claims(keys))
    ee = license(keys, "enterprise", ee_claims(keys))

    # A statement as one forged with a leaked Community recovery key would be: it names the
    # Enterprise key.
    statement =
      sign(
        keys,
        "community_recovery",
        %{"typ" => "ehos-key-revocation+jwt", "kid" => keys["community_recovery"].kid},
        %{
          "iss" => @server,
          "iat" => @second_report - @day,
          "jti" => "e4a1c9b2-7d3f-4a6e-9c8b-1f2e3d4c5b02",
          "revoked_kid" => keys["enterprise"].kid
        }
      )

    example(
      "17-report-wrong-edition-revocation",
      "An answer with a statement in which the Community recovery key revokes the Enterprise key. Only the Enterprise recovery key may revoke the Enterprise key, so the installation refuses the statement and keeps the EE license.",
      @second_report,
      report_request(report.token),
      response(200, answer([ce.token, ee.token], [], [statement.token])),
      [
        decoded("/request/body", report),
        decoded("/response/body/licenses/0", ce),
        decoded("/response/body/licenses/1", ee),
        decoded("/response/body/revoked_keys/0", statement)
      ]
    )
  end

  defp report_online_key_no_report(keys) do
    report = report(keys, @first_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b15", @ce_jti, :full)
    ce = license(keys, "community", ce_claims(keys))
    # An EE license with report none signed with the Enterprise key, as one signed with a copy of
    # the key would be: it would stop the call that brings a revocation.
    forged = license(keys, "enterprise", Map.put(ee_claims(keys), "report", "none"))

    example(
      "18-report-online-key-no-report",
      "An answer that brings an EE license with report none, signed with the Enterprise key. The installation keeps the CE license and refuses the EE one, because a key marked online may not sign a license with no reports. Only the closed-network key signs one.",
      @first_report,
      report_request(report.token),
      response(200, answer([ce.token, forged.token], [], [])),
      [
        decoded("/request/body", report),
        decoded("/response/body/licenses/0", ce),
        decoded("/response/body/licenses/1", forged)
      ]
    )
  end

  defp report_refused_stale(keys) do
    report =
      report(keys, @first_report - 600, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b07", @ce_jti, :full)

    example(
      "14-report-refused-stale",
      "A report signed 10 minutes before it arrives, more than the 300 seconds the server accepts. The server refuses it, so it keeps each jti only for that window.",
      @first_report,
      report_request(report.token),
      response(400, %{
        "error" => "stale_report",
        "error_description" => "The report was signed too long ago or too far ahead."
      }),
      [decoded("/request/body", report)]
    )
  end

  defp report_refused_signature(keys) do
    # Claims of the installation, signed with another key: the closed-network key stands in for
    # any key that is not the one the installation registered.
    report =
      report(keys, @first_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b08", @ce_jti, :full,
        signer: "closed_network"
      )

    example(
      "15-report-refused-signature",
      "A report that names the installation but is signed with another key. The server verifies it with the key it learned at registration, and refuses it.",
      @first_report,
      report_request(report.token),
      response(400, %{
        "error" => "invalid_signature",
        "error_description" => "The signature does not hold with the key of this installation."
      }),
      [decoded("/request/body", report)]
    )
  end

  # D-212, "The report": the installation, the license in force and the version, and D-249's
  # digest of the image index and commit of release 1.0.0; the counts and the features in use
  # unless an administrator turned the report off.
  defp report(keys, time, jti, license, kind, opts \\ []) do
    minimum = %{
      "iss" => keys["installation"].kid,
      "aud" => Keyword.get(opts, :aud, @server),
      "iat" => time,
      "jti" => jti,
      "license" => license,
      "version" => "1.0.0",
      "image" => @release_image,
      "commit" => @release_commit
    }

    claims =
      case kind do
        :minimal ->
          minimum

        :full ->
          Map.merge(minimum, %{
            "applications" => 3,
            "utility_services" => 1,
            "environments" => 2,
            "features_in_use" => []
          })
      end

    sign(
      keys,
      Keyword.get(opts, :signer, "installation"),
      %{"typ" => "ehos-report+jwt", "kid" => keys["installation"].kid},
      claims
    )
  end

  defp report_request(token) do
    %{
      "method" => "POST",
      "path" => "/api/v1/reports",
      "headers" => %{"content-type" => "application/jwt", "accept" => "application/json"},
      "body" => token
    }
  end

  defp answer(licenses, revoked_licenses, revoked_keys, enterprise_request \\ nil) do
    %{
      "licenses" => licenses,
      "revoked_licenses" => revoked_licenses,
      "revoked_keys" => revoked_keys,
      "enterprise_request" => enterprise_request
    }
  end

  ## Asking for Enterprise (D-251)

  defp report_enterprise_waiting(keys) do
    report = report(keys, @first_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b11", @ce_jti, :full)
    ce = license(keys, "community", ce_claims(keys))

    example(
      "20-report-enterprise-waiting",
      "The first report after the request. The answer carries the request, still waiting for a decision, beside the CE license.",
      @first_report,
      report_request(report.token),
      response(200, answer([ce.token], [], [], request_state(:waiting))),
      [decoded("/request/body", report), decoded("/response/body/licenses/0", ce)]
    )
  end

  defp report_enterprise_accepted(keys) do
    report = report(keys, @second_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b12", @ce_jti, :full)
    ce = license(keys, "community", ce_claims(keys))

    example(
      "21-report-enterprise-accepted",
      "An issuer accepted the request, and the terms are not agreed yet. The answer carries the request as accepted, with terms_agreed false.",
      @second_report,
      report_request(report.token),
      response(200, answer([ce.token], [], [], request_state(:accepted))),
      [decoded("/request/body", report), decoded("/response/body/licenses/0", ce)]
    )
  end

  defp report_enterprise_terms_agreed(keys) do
    report =
      report(keys, @agreed_at + 3_600, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b16", @ce_jti, :full)

    ce = license(keys, "community", ce_claims(keys))

    example(
      "24-report-enterprise-terms-agreed",
      "The company and EmpoweredHouse agreed the terms, and an issuer marked them agreed. The answer carries the request as accepted, with terms_agreed true; the license comes with a later answer.",
      @agreed_at + 3_600,
      report_request(report.token),
      response(200, answer([ce.token], [], [], request_state(:agreed))),
      [decoded("/request/body", report), decoded("/response/body/licenses/0", ce)]
    )
  end

  defp report_enterprise_licensed(keys) do
    report = report(keys, @third_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b13", @ce_jti, :full)
    ce = license(keys, "community", ce_claims(keys))
    ee = license(keys, "enterprise", requested_ee_claims(keys))

    example(
      "22-report-enterprise-licensed",
      "The terms were agreed, and an issuer issued the EE license, with the legal name the issuer checked as its org. The license server signed it with the Enterprise key. The answer brings it beside the CE license, and the request names its jti.",
      @third_report,
      report_request(report.token),
      response(200, answer([ce.token, ee.token], [], [], request_state(:licensed))),
      [
        decoded("/request/body", report),
        decoded("/response/body/licenses/0", ce),
        decoded("/response/body/licenses/1", ee)
      ]
    )
  end

  defp report_enterprise_closed(keys) do
    report = report(keys, @second_report, "2d7a4f10-0c9e-4e61-8b3a-7f5e1d2c3b14", @ce_jti, :full)
    ce = license(keys, "community", ce_claims(keys))

    example(
      "23-report-enterprise-closed",
      "The issuer closed the request with no license. The answer carries the request as closed, with the reason the issuer wrote; the installation may ask again.",
      @second_report,
      report_request(report.token),
      response(200, answer([ce.token], [], [], request_state(:closed))),
      [decoded("/request/body", report), decoded("/response/body/licenses/0", ce)]
    )
  end

  ## The page to ask for Enterprise (D-251, amended on 20 December 2026)

  # An administrator selects "Ask for Enterprise" 6 days after the registration. EHOS signs the
  # token, and the browser opens `<server>/enterprise#<token>`: the fragment never leaves the
  # browser, and the page's script posts the token to `/enterprise/open` with the CSRF token of the
  # page's session, which the examples leave out.
  @page_signed_at @asked_at - 120
  @page_jti "8e4c1b7a-2f6d-4a93-b0e5-7c1d3f9a2b01"

  defp enterprise_page_opened(keys) do
    token = page_token(keys, @page_signed_at, @page_jti)

    example(
      "26-enterprise-page-opened",
      "An administrator selected Ask for Enterprise. The browser opened the page with the token the installation signed, and posted the token from the address's fragment. The server opens the page for this installation in the browser's session and sends the browser to the page.",
      @page_signed_at + 5,
      page_open_request(token.token),
      page_response(302, %{"location" => "/enterprise"}),
      [decoded("/request/form/token", token)]
    )
  end

  defp enterprise_page_refused_expired(keys) do
    token = page_token(keys, @page_signed_at, "8e4c1b7a-2f6d-4a93-b0e5-7c1d3f9a2b02")

    example(
      "27-enterprise-page-refused-expired",
      "The administrator opened the address 11 minutes after EHOS signed it, after its exp. The server refuses it and shows no installation: the page tells the person to open it again from the License page of the console.",
      @page_signed_at + 660,
      page_open_request(token.token),
      page_response(403, %{"content-type" => "text/html; charset=utf-8"}),
      [decoded("/request/form/token", token)]
    )
  end

  defp enterprise_page_refused_used(keys) do
    token = page_token(keys, @page_signed_at, @page_jti)

    example(
      "28-enterprise-page-refused-used",
      "The same token posted again a minute later, within its exp, as from a copied address. The server keeps each jti until its exp, so it refuses the token and shows no installation, as for any token it does not take.",
      @page_signed_at + 65,
      page_open_request(token.token),
      page_response(403, %{"content-type" => "text/html; charset=utf-8"}),
      [decoded("/request/form/token", token)]
    )
  end

  # D-251: the installation's identifier, the page's address as audience, and an end at most
  # 600 seconds after it was signed, the most the protocol allows.
  defp page_token(keys, time, jti) do
    sign(
      keys,
      "installation",
      %{"typ" => "ehos-enterprise-page+jwt", "kid" => keys["installation"].kid},
      %{
        "iss" => keys["installation"].kid,
        "aud" => @server <> "/enterprise",
        "iat" => time,
        "exp" => time + 600,
        "jti" => jti
      }
    )
  end

  defp page_open_request(token) do
    %{
      "method" => "POST",
      "path" => "/enterprise/open",
      "headers" => %{"content-type" => @form, "accept" => "text/html"},
      "form" => %{"token" => token}
    }
  end

  # The page answers a browser: a redirect, or the page that opens nothing. Its HTML is the
  # server's own, so the examples hold no body.
  defp page_response(status, headers) do
    %{"status" => status, "headers" => headers, "body" => nil}
  end

  # The state of the request as the server tells it, with whether the terms are agreed (D-254).
  # The server still sends its internal targets, which an earlier release needs: the decision from
  # when the request arrived, the license from when the terms were agreed.
  defp request_state(state) do
    base = %{
      "id" => @request_id,
      "state" => Atom.to_string(state),
      "asked_at" => @asked_at,
      "terms_agreed" => state in [:agreed, :licensed],
      "decide_by" => @asked_at + 2 * @day
    }

    case state do
      :licensed ->
        Map.merge(base, %{"license_by" => @agreed_at + @day, "license" => @requested_ee_jti})

      :agreed ->
        Map.merge(base, %{"state" => "accepted", "license_by" => @agreed_at + @day})

      :closed ->
        Map.put(
          base,
          "reason",
          "We could not confirm the legal name. Write to us, or ask again with the name in the register of companies."
        )

      _open ->
        base
    end
  end

  ## Licenses

  defp ce_claims(keys) do
    %{
      "iss" => @server,
      "sub" => keys["installation"].kid,
      "org" => "Example Company",
      "edition" => "ce",
      "features" => [],
      "report" => 7,
      "jti" => @ce_jti,
      "iat" => @t0 + 60,
      "nbf" => @t0 + 60
    }
  end

  defp ee_claims(keys) do
    %{
      "iss" => @server,
      "sub" => keys["installation"].kid,
      "org" => "Example Company",
      "edition" => "ee",
      "features" => [],
      "report" => 7,
      "jti" => @ee_jti,
      "iat" => @ee_from,
      "nbf" => @ee_from,
      "exp" => @ee_until
    }
  end

  defp requested_ee_claims(keys) do
    %{
      "iss" => @server,
      "sub" => keys["installation"].kid,
      "org" => @legal_name,
      "edition" => "ee",
      "features" => [],
      "report" => 7,
      "jti" => @requested_ee_jti,
      "iat" => @requested_ee_from,
      "nbf" => @requested_ee_from,
      "exp" => @requested_ee_until
    }
  end

  defp license(keys, role, claims) do
    sign(keys, role, %{"typ" => "ehos-license+jwt", "kid" => keys[role].kid}, claims)
  end

  ## Building blocks

  defp sign(keys, role, header, claims) do
    header = Map.put(header, "alg", @alg)

    {_modules, token} =
      keys
      |> Map.fetch!(role)
      |> Map.fetch!(:jwk)
      |> JOSE.JWS.sign(Jason.encode!(claims), header)
      |> JOSE.JWS.compact()

    %{token: token, header: header, claims: claims}
  end

  defp decoded(pointer, %{header: header, claims: claims}) do
    %{"at" => pointer, "header" => header, "claims" => claims}
  end

  defp response(status, body, opts \\ []) do
    headers =
      if Keyword.get(opts, :no_store, false),
        do: %{"content-type" => "application/json", "cache-control" => "no-store"},
        else: %{"content-type" => "application/json"}

    %{"status" => status, "headers" => headers, "body" => body}
  end

  defp example(name, description, time, request, response, decoded) do
    %{
      "name" => name,
      "description" => description,
      "time" => time,
      "request" => request,
      "response" => response,
      "decoded" => decoded
    }
  end
end
