defmodule Ehos.Licensing.EnterpriseTest do
  # D-251: an administrator asks for Enterprise; the installation signs the request with exactly
  # the protocol's claims, sends it to a server that answers from the protocol's examples, and
  # shows the request's state, also when the server refuses it for an open one.
  use Ehos.DataCase, async: true, group: :licensing

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Licensing
  alias Ehos.Licensing.{Answer, ClientImpl, ClientMock, ReleaseMock, ServerMock, Store}
  alias Ehos.LicensingFakeServer, as: FakeServer
  alias Ehos.LicensingProtocolExamples, as: Examples

  @moduletag evidence: "D-251"

  @server Examples.server()
  @request_id "c7f3e9a1-4b2d-4e8f-a6c5-9d1e0f2b3a01"
  @ask %{"legal_name" => "Example Company Ltd", "country" => "pl", "contact" => "it@example.com"}

  @waiting %{
    id: @request_id,
    state: :waiting,
    asked_at: ~U[2026-12-22 10:00:00Z],
    decide_by: ~U[2026-12-24 10:00:00Z],
    license_by: nil,
    license: nil,
    reason: nil
  }

  setup :verify_on_exit!

  setup do
    :ok = FakeServer.install_identity!()
    stub(ReleaseMock, :keys, &FakeServer.keys/0)
    stub(ReleaseMock, :features, fn -> [] end)
    stub(ServerMock, :address, fn -> @server end)

    admin = person_fixture()
    bind_role(admin, "ehos.administrator")
    %{admin: Scope.for_person(admin)}
  end

  describe "a registered installation" do
    setup do
      registered = FakeServer.example("06-token-success")
      hold([registered["response"]["body"]["access_token"]], registered["time"])
      :ok
    end

    test "asks with a request signed with exactly the protocol's claims, and shows its state",
         c do
      stub_with(ClientMock, ClientImpl)
      server = FakeServer.start(["18-enterprise-request"])
      before = DateTime.to_unix(DateTime.utc_now())

      assert Licensing.request_enterprise(c.admin, @ask, plug: FakeServer.plug(server)) ==
               {:ok, @waiting}

      [{"/api/v1/enterprise_requests", body}] = FakeServer.requests(server)
      claims = body |> JOSE.JWS.peek_payload() |> Jason.decode!()

      assert Map.drop(claims, ["iat", "jti"]) == %{
               "iss" => Examples.kid("installation"),
               "aud" => @server,
               "legal_name" => "Example Company Ltd",
               "country" => "PL",
               "contact" => "it@example.com"
             }

      assert claims["iat"] >= before
      assert {:ok, _uuid} = Ecto.UUID.cast(claims["jti"])

      assert {:ok, %{enterprise_request: @waiting, enterprise_request_sent: sent}} =
               Licensing.show(c.admin)

      assert Map.delete(sent, :sent_at) == %{
               legal_name: "Example Company Ltd",
               country: "PL",
               contact: "it@example.com",
               result: "ok",
               request_id: @request_id
             }

      assert events() == [
               {:allowed, nil,
                %{"legal_name" => "Example Company Ltd", "country" => "PL", "contact" => true}}
             ]
    end

    test "is refused while a request is open, and shows the open one", c do
      stub_with(ClientMock, ClientImpl)
      server = FakeServer.start(["19-enterprise-request-refused-open"])
      ask = Map.delete(@ask, "contact")

      assert Licensing.request_enterprise(c.admin, ask, plug: FakeServer.plug(server)) ==
               {:error, :request_open}

      [{"/api/v1/enterprise_requests", body}] = FakeServer.requests(server)
      refute body |> JOSE.JWS.peek_payload() |> Jason.decode!() |> Map.has_key?("contact")

      assert {:ok,
              %{
                enterprise_request: @waiting,
                enterprise_request_sent: %{contact: nil, result: "request_open"}
              }} = Licensing.show(c.admin)
    end

    test "sends a request the server saw before again once, with a new jti", c do
      jtis = :ets.new(:jtis, [:public, :bag])

      expect(ClientMock, :enterprise_request, 2, fn @server, request, _opts ->
        jti = request |> JOSE.JWS.peek_payload() |> Jason.decode!() |> Map.fetch!("jti")
        :ets.insert(jtis, {:jti, jti})

        if :ets.info(jtis, :size) == 1,
          do: {:error, {:refused, "replayed_request"}},
          else: {:ok, state()}
      end)

      assert Licensing.request_enterprise(c.admin, @ask) == {:ok, @waiting}
      assert [{:jti, first}, {:jti, second}] = :ets.lookup(jtis, :jti)
      assert first != second
    end

    test "leaves a state known from later than its call ended, as a report's answer kept first",
         c do
      later = DateTime.to_unix(DateTime.utc_now()) + 3_600
      :ok = Store.enterprise_state_changed(%{state() | state: :accepted}, later)

      expect(ClientMock, :enterprise_request, fn @server, _request, _opts -> {:ok, state()} end)
      assert {:ok, @waiting} = Licensing.request_enterprise(c.admin, @ask)

      expect(ClientMock, :enterprise_request, fn @server, _request, _opts ->
        {:error, :timeout}
      end)

      assert {:error, {:license_server, :timeout}} = Licensing.request_enterprise(c.admin, @ask)

      assert %{state: :accepted, state_known_at: ^later, result: "timeout"} =
               Store.enterprise_request()
    end

    test "says a failed call, keeps the state it held, and leaves the license in force", c do
      before = DateTime.to_unix(DateTime.utc_now())
      expect(ClientMock, :enterprise_request, fn @server, _request, _opts -> {:ok, state()} end)
      assert {:ok, @waiting} = Licensing.request_enterprise(c.admin, @ask)
      # The state is known from when the call ended.
      assert Store.enterprise_request().state_known_at >= before

      for {error, result} <- [
            {:timeout, "timeout"},
            {{:refused, "invalid_request"}, "invalid_request"},
            {{:status, 503}, "status_503"}
          ] do
        expect(ClientMock, :enterprise_request, fn @server, _request, _opts -> {:error, error} end)

        assert Licensing.request_enterprise(c.admin, @ask) ==
                 {:error, {:license_server, error}}

        assert {:ok,
                %{
                  state: :ce,
                  enterprise_request: @waiting,
                  enterprise_request_sent: %{result: ^result}
                }} = Licensing.show(c.admin)
      end

      # A failed call moves the time the state is known from: the server may have read a report
      # before it.
      :ok = Store.enterprise_state_known(1)

      expect(ClientMock, :enterprise_request, fn @server, _request, _opts ->
        {:error, :timeout}
      end)

      assert {:error, {:license_server, :timeout}} = Licensing.request_enterprise(c.admin, @ask)
      assert Store.enterprise_request().state_known_at >= before
    end

    test "is refused for a field out of its bounds before anything is signed, and recorded", c do
      for {changed, refusal} <- [
            {%{"legal_name" => ""}, :invalid_legal_name},
            {%{"country" => "Poland"}, :invalid_country},
            {%{"contact" => "not an address"}, :invalid_contact}
          ] do
        assert Licensing.request_enterprise(c.admin, Map.merge(@ask, changed)) ==
                 {:error, refusal}
      end

      assert Licensing.request_enterprise(c.admin, "not a map") == {:error, :invalid_legal_name}

      assert {:ok, %{enterprise_request: nil, enterprise_request_sent: nil}} =
               Licensing.show(c.admin)

      assert Enum.map(events(), &elem(&1, 1)) |> Enum.sort() ==
               ~w(invalid_contact invalid_country invalid_legal_name invalid_legal_name)
    end

    test "is refused to a person without ehos.license.manage, and recorded" do
      person = Scope.for_person(person_fixture())

      assert Licensing.request_enterprise(person, @ask) == {:error, :forbidden}
      assert Licensing.request_enterprise(nil, @ask) == {:error, :forbidden}
      assert [{:refused, "missing_capability", _details} | _] = events()
    end
  end

  test "an installation that holds no license is refused, and nothing is sent", c do
    assert Licensing.request_enterprise(c.admin, @ask) == {:error, :unregistered}
  end

  test "an installation with no address of the license server is refused", c do
    stub(ServerMock, :address, fn -> nil end)

    assert Licensing.request_enterprise(c.admin, @ask) == {:error, :off}
  end

  defp state do
    %{
      id: @request_id,
      state: :waiting,
      asked_at: 1_797_933_600,
      decide_by: 1_798_106_400,
      license_by: nil,
      license: nil,
      reason: nil
    }
  end

  defp hold(tokens, now) do
    {:ok, _summary} =
      Repo.transact(fn ->
        :ok = Store.lock()
        {:ok, Answer.licenses(tokens, nil, now)}
      end)
  end

  defp events do
    Repo.all(
      from e in Event,
        where: e.action == "license.request_enterprise",
        order_by: e.occurred_at,
        select: {e.outcome, e.reason, e.details}
    )
  end
end
