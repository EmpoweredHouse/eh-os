defmodule Ehos.Licensing.EnterprisePageTest do
  # D-251, amended on 20 December 2026 (#2710): an administrator gets the address of the license
  # server's page to ask for Enterprise, with a token the installation signs, as a decision in the
  # audit record; nothing is sent to the license server.
  use Ehos.DataCase, async: true, group: :licensing

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Licensing
  alias Ehos.Licensing.{Answer, ReleaseMock, ServerMock, Store}
  alias Ehos.LicensingFakeServer, as: FakeServer
  alias Ehos.LicensingProtocolExamples, as: Examples

  @moduletag evidence: "D-251"

  @server Examples.server()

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

    test "gives the page's address with a token of exactly the protocol's header and claims", c do
      assert {:ok, %{url: url, expires_at: expires_at}} = Licensing.enterprise_page(c.admin)
      assert [@server <> "/enterprise", token] = String.split(url, "#")

      # The protocol's examples hold the same header and claims, which the license server checks.
      example = FakeServer.example("26-enterprise-page-opened")
      [%{"header" => header, "claims" => claims}] = example["decoded"]

      assert {true, payload, _jws} =
               JOSE.JWS.verify_strict(
                 JOSE.JWK.from_map(Examples.public("installation")),
                 ["Ed25519"],
                 token
               )

      assert token |> JOSE.JWS.peek_protected() |> Jason.decode!() == header
      signed = Jason.decode!(payload)

      assert Map.drop(signed, ~w(iat exp jti)) == Map.drop(claims, ~w(iat exp jti))
      assert signed["exp"] - signed["iat"] == claims["exp"] - claims["iat"]
      assert DateTime.to_unix(expires_at) == signed["exp"]

      # The record names the token's jti, never the token.
      assert [{:allowed, nil, %{"jti" => jti, "exp" => exp}}] = events()
      assert {jti, exp} == {signed["jti"], signed["exp"]}
    end

    test "is refused to a person without ehos.license.manage, and recorded" do
      person = Scope.for_person(person_fixture())

      assert Licensing.enterprise_page(person) == {:error, :forbidden}
      assert Licensing.enterprise_page(nil) == {:error, :forbidden}
      assert [{:refused, "missing_capability", _details} | _] = events()
    end

    test "is refused when no address of the license server is set", c do
      stub(ServerMock, :address, fn -> nil end)

      assert Licensing.enterprise_page(c.admin) == {:error, :off}
    end
  end

  test "an installation that holds no license is refused", c do
    assert Licensing.enterprise_page(c.admin) == {:error, :unregistered}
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
        where: e.action == "license.open_enterprise_page",
        order_by: e.occurred_at,
        select: {e.outcome, e.reason, e.details}
    )
  end
end
