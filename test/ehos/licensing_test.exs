defmodule Ehos.LicensingTest do
  # D-212 (#2589): an installation's identity and licenses, installed by an administrator from a
  # file and read back, each decision recorded.
  use Ehos.DataCase, async: true, group: :licensing

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.ExampleFeature
  alias Ehos.Licensing
  alias Ehos.Licensing.{ClientMock, ReleaseMock, ServerMock, Store, StoredLicense}

  @moduletag evidence: "D-212"

  @day 86_400

  setup :verify_on_exit!

  setup do
    key = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    stub(ReleaseMock, :features, fn -> [ExampleFeature.feature("sso")] end)

    admin = person_fixture()
    bind_role(admin, "ehos.administrator")

    %{key: key, admin: Scope.for_person(admin), sub: Licensing.identifier(), now: now()}
  end

  test "the installation's identifier is the thumbprint of a key pair kept in the database" do
    identity = Store.identity()

    assert Licensing.identifier() == identity.kid
    assert JOSE.JWK.thumbprint(identity.jwk) == identity.kid
    assert Store.identity() == identity
  end

  test "a new installation is unregistered, and every Enterprise feature is off", c do
    assert {:ok, reading} = Licensing.show(c.admin)

    assert reading == %{
             identifier: c.sub,
             state: :unregistered,
             in_force: nil,
             licenses: [],
             known_features: ["sso"],
             features: [%{name: "sso", label: "The example feature sso", on: false}],
             server: nil,
             registration: nil,
             report: %{full: true, next_at: nil, last: nil},
             enterprise_request: nil,
             enterprise: nil,
             warning: nil,
             lapses: []
           }

    refute Licensing.enabled?(ExampleFeature.feature("sso"))
  end

  test "an administrator installs a CE license, then an EE license, each recorded", c do
    ce = claims(c.sub, c.now)
    assert {:ok, %{edition: :ce, in_force: true}} = Licensing.install(c.admin, sign(c.key, ce))

    ee = ee_claims(c.sub, c.now, features: ["sso", "unknown-feature"])
    assert {:ok, installed} = Licensing.install(c.admin, sign(c.key, ee))

    assert installed == %{
             jti: ee["jti"],
             edition: :ee,
             org: "Kestrow",
             features: ["sso", "unknown-feature"],
             report: 7,
             issued_at: DateTime.from_unix!(c.now),
             not_before: DateTime.from_unix!(c.now),
             expires_at: DateTime.from_unix!(c.now + 30 * @day),
             in_force: true
           }

    assert {:ok, %{state: :ee, in_force: ^installed, licenses: licenses}} =
             Licensing.show(c.admin)

    assert licenses |> Enum.map(&{&1.jti, &1.in_force}) |> Enum.sort() ==
             Enum.sort([{ce["jti"], false}, {ee["jti"], true}])

    assert Repo.all(
             from e in Event,
               where: e.action == "license.install",
               select: {e.outcome, e.details}
           )
           |> Enum.sort() ==
             Enum.sort([
               {:allowed, %{"jti" => ce["jti"], "edition" => "ce"}},
               {:allowed, %{"jti" => ee["jti"], "edition" => "ee"}}
             ])
  end

  test "a license installed again is kept once", c do
    token = sign(c.key, claims(c.sub, c.now))

    assert {:ok, reading} = Licensing.install(c.admin, token)
    version = Store.version()
    assert Licensing.install(c.admin, token) == {:ok, reading}
    assert [%StoredLicense{}] = Store.licenses()
    assert Store.version() == version + 1
  end

  test "every write raises the version", c do
    version = Store.version()
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims(c.sub, c.now)))
    assert Store.version() == version + 1

    :ok = Store.revoke(:kid, "some-kid")
    assert Store.version() == version + 2
  end

  test "a license that fails the check is not installed, and the refusal is recorded", c do
    token = sign(c.key, claims("another-installation", c.now))

    assert Licensing.install(c.admin, token) == {:error, :sub}
    assert Licensing.install(c.admin, "not a license") == {:error, :malformed}

    assert Licensing.install(c.admin, sign(signing_key(), claims(c.sub, c.now))) ==
             {:error, :kid_unknown}

    assert Store.licenses() == []

    assert Repo.all(
             from e in Event,
               where: e.action == "license.install",
               select: e.reason
           )
           |> Enum.sort() == ["kid_unknown", "malformed", "sub"]
  end

  # D-254: an EE license of a key marked online comes only with a report's answer; the
  # closed-network key's still installs from a file.
  test "an EE license of the Enterprise key is refused as a file, and the closed-network key's installs",
       c do
    enterprise = new_key()
    stub(ReleaseMock, :keys, fn -> trusted([Map.put(c.key, :enterprise, enterprise)]) end)

    assert Licensing.install(c.admin, sign(enterprise, ee_claims(c.sub, c.now))) ==
             {:error, :online_not_from_report}

    closed_network = Map.put(ee_claims(c.sub, c.now), "report", "none")

    assert {:ok, %{edition: :ee, report: :none}} =
             Licensing.install(c.admin, sign(c.key, closed_network))

    assert [%StoredLicense{from_report: false}] = Store.licenses()
  end

  test "a revoked jti stays refused, and its license is dropped", c do
    claims = ee_claims(c.sub, c.now)
    token = sign(c.key, claims)
    assert {:ok, _reading} = Licensing.install(c.admin, token)

    :ok = Store.revoke(:jti, claims["jti"], claims["exp"])

    assert {:ok, %{state: :unregistered, licenses: []}} = Licensing.show(c.admin)
    assert Licensing.install(c.admin, token) == {:error, :jti_revoked}
  end

  test "a license signed with a revoked key is no longer held", c do
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims(c.sub, c.now)))

    :ok = Store.revoke(:kid, kid(c.key, :ce))

    assert {:ok, %{state: :unregistered, licenses: []}} = Licensing.show(c.admin)
  end

  test "a license signed again with the standby key replaces the one its revoked key signed", c do
    standby = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([c.key, standby]) end)
    claims = claims(c.sub, c.now)
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims))

    :ok = Store.revoke(:kid, kid(c.key, :ce))
    resigned = sign(standby, claims)
    assert {:ok, %{in_force: true}} = Licensing.install(c.admin, resigned)

    assert [%StoredLicense{token: ^resigned}] = Store.licenses()
  end

  test "an EE license that lapsed is said to have lapsed after its row is dropped", c do
    ee = ee_claims(c.sub, c.now - 30 * @day, exp: c.now - 2 * @day)
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(c.now - 3 * @day) end)
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ee))

    assert {:ok, _reading} =
             Licensing.install(c.admin, sign(c.key, claims(c.sub, c.now - 30 * @day)))

    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(c.now) end)
    assert {:ok, %{state: :ee_lapsed, licenses: [%{edition: :ce}]}} = Licensing.show(c.admin)
  end

  test "a license a held one replaces is refused, and nothing is written", c do
    later = claims(c.sub, c.now)
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, later))
    version = Store.version()

    older = claims(c.sub, c.now - @day)
    assert Licensing.install(c.admin, sign(c.key, older)) == {:error, :superseded}

    assert Enum.map(Store.licenses(), & &1.jti) == [later["jti"]]
    assert Store.version() == version
  end

  test "a stored license this node cannot check stays stored when another is installed", c do
    unknown = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([c.key, unknown]) end)
    newer_release = ee_claims(c.sub, c.now)
    assert {:ok, _reading} = Licensing.install(c.admin, sign(unknown, newer_release))

    stub(ReleaseMock, :keys, fn -> trusted([c.key]) end)
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims(c.sub, c.now)))

    assert newer_release["jti"] in Enum.map(Store.licenses(), & &1.jti)
  end

  test "a stored license the release revokes goes at the next install", c do
    revoked = ee_claims(c.sub, c.now)
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, revoked))

    keys = trusted([c.key])

    stub(ReleaseMock, :keys, fn -> %{keys | revoked_jtis: %{revoked["jti"] => revoked["exp"]}} end)

    ce = claims(c.sub, c.now)
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ce))

    assert Enum.map(Store.licenses(), & &1.jti) == [ce["jti"]]
  end

  test "a release that revokes a key or a license refuses it", c do
    claims = claims(c.sub, c.now)
    keys = trusted([c.key])
    stub(ReleaseMock, :keys, fn -> %{keys | revoked_jtis: %{claims["jti"] => c.now}} end)

    assert Licensing.install(c.admin, sign(c.key, claims)) == {:error, :jti_revoked}

    stub(ReleaseMock, :keys, fn ->
      %{keys | revoked_kids: MapSet.new([kid(c.key, :ce)])}
    end)

    assert Licensing.install(c.admin, sign(c.key, claims)) == {:error, :kid_revoked}
  end

  test "an EE license covered by a later one is dropped as the later one is installed", c do
    covered = ee_claims(c.sub, c.now, iat: c.now - 10)
    cover = ee_claims(c.sub, c.now, exp: c.now + 60 * @day)

    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, covered))
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, cover))

    assert Enum.map(Store.licenses(), & &1.jti) == [cover["jti"]]
  end

  test "an EE license whose exp passed less than a day ago, by a clock that jumped, is still held",
       c do
    claims = ee_claims(c.sub, c.now - 30 * @day, exp: c.now + 60)
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims))
    ce = claims(c.sub, c.now - 30 * @day)
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, ce))

    later = c.now + @day - 60
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(later) end)

    assert {:ok, %{state: :ee_lapsed, in_force: %{edition: :ce}, licenses: licenses}} =
             Licensing.show(c.admin)

    assert claims["jti"] in Enum.map(licenses, & &1.jti)
  end

  test "a person without ehos.license.manage may neither read nor install, recorded", c do
    scope = Scope.for_person(person_fixture())

    assert Licensing.show(scope) == {:error, :forbidden}
    assert Licensing.install(scope, sign(c.key, claims(c.sub, c.now))) == {:error, :forbidden}
    refute Licensing.manages?(scope)
    assert Licensing.manages?(c.admin)
    assert Store.licenses() == []

    assert Repo.all(
             from e in Event,
               where: like(e.action, "license.%") and e.outcome == :refused,
               select: {e.action, e.reason},
               order_by: e.action
           ) == [
             {"license.install", "missing_capability"},
             {"license.read", "missing_capability"}
           ]
  end

  describe "the license server" do
    @server "https://get-license.empowered.house"

    test "with no address, registration and a report now are refused and nothing is called", c do
      assert Licensing.register(c.admin) == {:error, :off}
      assert Licensing.refresh(c.admin) == {:error, :off}

      assert outcomes(["license.register", "license.refresh"]) == [
               {:refused, :off},
               {:refused, :off}
             ]
    end

    test "registration asks for a code, keeps it, and shows it in the reading", c do
      stub(ServerMock, :address, fn -> @server end)
      mock_device_authorization()

      assert {:ok, registration} = Licensing.register(c.admin)
      assert registration.user_code == "KQTR-WMZB"
      assert registration.state == :pending

      assert {:ok, %{server: @server, registration: ^registration}} = Licensing.show(c.admin)
      assert outcomes(["license.register"]) == [{:allowed, nil}]
    end

    test "a registration the server does not answer says so, and keeps nothing", c do
      stub(ServerMock, :address, fn -> @server end)

      mock_device_authorization({:error, :timeout})

      assert Licensing.register(c.admin) == {:error, {:license_server, :timeout}}
      assert {:ok, %{registration: nil}} = Licensing.show(c.admin)
    end

    test "a report now is refused while the installation holds no license", c do
      stub(ServerMock, :address, fn -> @server end)

      assert Licensing.refresh(c.admin) == {:error, :unregistered}
    end

    # #2749: Check now, on the page or as `ehosctl license refresh`, while a registration waits.
    test "a report now while a registration waits asks for its license, and sends no report", c do
      stub(ServerMock, :address, fn -> @server end)
      mock_device_authorization()
      assert {:ok, _registration} = Licensing.register(c.admin)
      :ok = Store.registration_changed("device-code", next_poll_at: c.now - 1)
      mock_token({:error, {:refused, "authorization_pending"}})

      assert {:ok, %{state: :unregistered, registration: %{state: :pending}},
              %{registration: :pending, report: :none}} = Licensing.refresh(c.admin)

      assert outcomes(["license.refresh"]) == [{:allowed, nil}]
    end

    test "a report now whose poll fails after the code ends shows the code as ended", c do
      stub(ServerMock, :address, fn -> @server end)
      mock_device_authorization()
      assert {:ok, _registration} = Licensing.register(c.admin)
      :ok = Store.registration_changed("device-code", next_poll_at: c.now - 1)

      expect(ClientMock, :token, fn @server, _form, _opts ->
        stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(c.now + 901) end)
        {:error, :unreachable}
      end)

      assert {:ok, %{registration: %{state: :expired}}, %{registration: :expired}} =
               Licensing.refresh(c.admin)
    end

    test "a report now while a registration waits answers the reading under a license with no report",
         c do
      stub(ServerMock, :address, fn -> @server end)
      claims = claims(c.sub, c.now, %{"report" => "none"})
      assert {:ok, _license} = Licensing.install(c.admin, sign(c.key, claims))
      mock_device_authorization()
      assert {:ok, _registration} = Licensing.register(c.admin)

      assert {:ok, %{in_force: %{report: :none}, registration: %{state: :pending}},
              %{registration: :pending, report: :none}} = Licensing.refresh(c.admin)
    end

    test "a report now that finds the registration's license keeps it, then reports", c do
      stub(ServerMock, :address, fn -> @server end)
      mock_device_authorization()
      assert {:ok, _registration} = Licensing.register(c.admin)
      :ok = Store.registration_changed("device-code", next_poll_at: c.now - 1)
      mock_token({:ok, sign(c.key, claims(c.sub, c.now))})

      mock_report(
        {:ok, %{licenses: [], revoked_licenses: [], revoked_keys: [], enterprise_request: nil}}
      )

      assert {:ok,
              %{
                state: :ce,
                registration: %{state: :registered},
                report: %{last: %{result: "ok"}}
              }, %{registration: :registered, report: :answered}} = Licensing.refresh(c.admin)
    end

    test "a new code from a page that saw another code waiting is refused, and that code stays",
         c do
      stub(ServerMock, :address, fn -> @server end)
      mock_device_authorization()
      assert {:ok, %{user_code: "KQTR-WMZB"}} = Licensing.register(c.admin)
      mock_device_authorization()

      assert Licensing.register(c.admin, replaces: nil) == {:error, :replaced}

      assert {:ok, %{registration: %{user_code: "KQTR-WMZB", state: :pending}}} =
               Licensing.show(c.admin)
    end

    test "a failed report now says so, records it, and leaves the license in force", c do
      stub(ServerMock, :address, fn -> @server end)
      assert {:ok, _license} = Licensing.install(c.admin, sign(c.key, claims(c.sub, c.now)))

      mock_report({:error, :unreachable})

      assert Licensing.refresh(c.admin) == {:error, {:license_server, :unreachable}}

      assert {:ok, %{state: :ce, report: %{last: %{result: "unreachable"}}}} =
               Licensing.show(c.admin)

      assert outcomes(["license.refresh"]) == [{:allowed, nil}]
    end

    # #2744: after the license server erases the installation, its answer revokes the licenses
    # that the registration and the Enterprise request brought.
    test "a registration and an Enterprise request whose licenses are revoked read as ended", c do
      stub(ServerMock, :address, fn -> @server end)
      ce = claims(c.sub, c.now)
      ee = ee_claims(c.sub, c.now)
      assert {:ok, _license} = Licensing.install(c.admin, sign(c.key, ce))
      assert {:ok, _license} = Licensing.install(c.admin, sign(c.key, ee))
      registered(c.now)
      :ok = Store.enterprise_state_changed(licensed_request(ee["jti"], c.now), c.now)

      assert {:ok,
              %{registration: %{state: :registered}, enterprise_request: %{state: :licensed}}} =
               Licensing.show(c.admin)

      :ok = Store.revoke(:jti, ce["jti"])
      :ok = Store.revoke(:jti, ee["jti"], ee["exp"])

      assert {:ok, reading} = Licensing.show(c.admin)

      assert {reading.state, reading.registration, reading.enterprise_request} ==
               {:unregistered, nil, nil}
    end

    test "a licensed request whose Enterprise license is gone reads as ended under a new license",
         c do
      stub(ServerMock, :address, fn -> @server end)
      assert {:ok, _license} = Licensing.install(c.admin, sign(c.key, claims(c.sub, c.now)))
      registered(c.now)
      :ok = Store.enterprise_state_changed(licensed_request("revoked-ee", c.now), c.now)

      assert {:ok, %{state: :ce, registration: %{state: :registered}, enterprise_request: nil}} =
               Licensing.show(c.admin)
    end

    # The EE license is held for a day past its end, but the request it brought no longer reads
    # as licensed: the installation is Community again.
    test "a licensed request whose Enterprise license ended reads as ended within the day after",
         c do
      stub(ServerMock, :address, fn -> @server end)
      ee = ee_claims(c.sub, c.now - 10 * @day, exp: c.now + 60)
      assert {:ok, _license} = Licensing.install(c.admin, sign(c.key, claims(c.sub, c.now)))
      assert {:ok, _license} = Licensing.install(c.admin, sign(c.key, ee))
      :ok = Store.enterprise_state_changed(licensed_request(ee["jti"], c.now), c.now)

      stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(c.now + 3600) end)

      assert {:ok, %{state: :ee_lapsed, enterprise_request: nil} = reading} =
               Licensing.show(c.admin)

      assert ee["jti"] in Enum.map(reading.licenses, & &1.jti)
    end

    test "an open request stays shown while a license is in force", c do
      stub(ServerMock, :address, fn -> @server end)
      assert {:ok, _license} = Licensing.install(c.admin, sign(c.key, claims(c.sub, c.now)))

      :ok =
        Store.enterprise_state_changed(
          %{licensed_request(nil, c.now) | state: :waiting, terms_agreed: false},
          c.now
        )

      assert {:ok, %{enterprise_request: %{state: :waiting}}} = Licensing.show(c.admin)
    end

    test "an administrator turns the full report off and on, each recorded", c do
      assert {:ok, %{full: false}} = Licensing.set_report(c.admin, false)
      assert {:ok, %{report: %{full: false}}} = Licensing.show(c.admin)
      assert {:ok, %{full: true}} = Licensing.set_report(c.admin, true)

      assert outcomes(["license.report"]) == [{:allowed, nil}, {:allowed, nil}]
    end

    test "a person without ehos.license.manage can neither register, report now, nor change the report",
         c do
      person = Scope.for_person(person_fixture())

      assert Licensing.register(person) == {:error, :forbidden}
      assert Licensing.refresh(person) == {:error, :forbidden}
      assert Licensing.set_report(person, false) == {:error, :forbidden}
      assert {:ok, %{report: %{full: true}}} = Licensing.show(c.admin)
    end
  end

  defp outcomes(actions) do
    Repo.all(
      from e in Event,
        where: e.action in ^actions,
        select: {e.outcome, e.reason}
    )
    |> Enum.map(fn {outcome, reason} -> {outcome, reason && String.to_existing_atom(reason)} end)
    |> Enum.sort()
  end

  defp mock_report(result),
    do: expect(ClientMock, :report, fn @server, _report, _opts -> result end)

  defp mock_token(result),
    do: expect(ClientMock, :token, fn @server, _form, _opts -> result end)

  defp mock_device_authorization(result) do
    expect(ClientMock, :device_authorization, fn @server, _form, _opts -> result end)
  end

  defp mock_device_authorization do
    expect(ClientMock, :device_authorization, fn @server, form, _opts ->
      assert form["scope"] == "license"

      {:ok,
       %{
         device_code: "device-code",
         user_code: "KQTR-WMZB",
         verification_uri: "#{@server}/register",
         verification_uri_complete: "#{@server}/register?code=KQTR-WMZB",
         expires_in: 900,
         interval: 5
       }}
    end)
  end

  defp registered(now) do
    _registration =
      Store.start_registration(%{
        device_code: "device-code",
        user_code: "KQTR-WMZB",
        verification_uri: "#{@server}/register",
        interval: 5,
        next_poll_at: now + 5,
        expires_at: now + 900,
        started_at: now
      })

    :ok = Store.registration_changed("device-code", state: :registered)
  end

  defp licensed_request(license, now) do
    %{
      id: "request-1",
      state: :licensed,
      asked_at: now,
      terms_agreed: true,
      decide_by: nil,
      license_by: nil,
      license: license,
      reason: nil
    }
  end

  defp now, do: DateTime.to_unix(DateTime.utc_now())
end
