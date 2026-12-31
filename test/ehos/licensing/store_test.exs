defmodule Ehos.Licensing.StoreTest do
  # D-247 (#2907): when an Enterprise license ends, by its `exp`, a revocation of it or of its key,
  # or a drop, the installation keeps when each feature it named stopped, and when the last
  # Enterprise license ended: the earliest of its `exp`, the moment it was revoked and the moment
  # it went, and nothing for a license revoked before it started. A key or a license that the
  # release revokes ends what it covers when a node first finds it (#2925).
  use Ehos.DataCase, async: true, group: :licensing

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LicensingFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.ExampleFeature
  alias Ehos.Licensing
  alias Ehos.Licensing.{Node, ReleaseMock, Store, StoredLicense}

  @moduletag evidence: "D-247"

  @day 86_400
  @start 1_894_665_600

  setup :verify_on_exit!

  setup do
    key = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    stub(ReleaseMock, :features, fn -> [ExampleFeature.feature("sso")] end)
    at(@start)

    admin = person_fixture()
    bind_role(admin, "ehos.administrator")

    %{key: key, admin: Scope.for_person(admin), sub: Licensing.identifier()}
  end

  test "an installation that never held an Enterprise license knows no end" do
    assert Store.ends(@start) == %{enterprise: nil, features: %{}}
  end

  test "a license revoked by its jti ends when it is revoked", c do
    claims = install(c, ee_claims(c.sub, @start))

    at(@start + @day)
    :ok = Store.revoke(:jti, claims["jti"], claims["exp"])

    assert Store.ends(@start + 2 * @day) ==
             %{enterprise: @start + @day, features: %{"sso" => @start + @day}}
  end

  test "a license whose key is revoked ends when the key is revoked, and its row stays", c do
    claims = install(c, ee_claims(c.sub, @start))

    at(@start + 2 * @day)
    :ok = Store.revoke(:kid, kid(c.key, :ee))

    assert Store.ends(@start + 3 * @day) ==
             %{enterprise: @start + 2 * @day, features: %{"sso" => @start + 2 * @day}}

    assert [%StoredLicense{jti: jti}] = Repo.all(StoredLicense)
    assert jti == claims["jti"]
  end

  test "a license revoked before it starts gives no end", c do
    install(c, claims(c.sub, @start))

    claims =
      install(c, ee_claims(c.sub, @start, nbf: @start + 10 * @day, exp: @start + 20 * @day))

    at(@start + @day)
    :ok = Store.revoke(:jti, claims["jti"], claims["exp"])

    assert Store.ends(@start + 30 * @day) == %{enterprise: nil, features: %{}}
  end

  test "a license dropped after its exp ends at its exp, and its end stays once its row is gone",
       c do
    claims = install(c, ee_claims(c.sub, @start, exp: @start + 2 * @day))

    # Before the drop, the stored license gives its end.
    assert Store.ends(@start + 5 * @day) ==
             %{enterprise: @start + 2 * @day, features: %{"sso" => @start + 2 * @day}}

    at(@start + 5 * @day)
    locked(fn -> Store.drop([claims["jti"]]) end)

    assert Repo.all(StoredLicense) == []

    assert Store.ends(@start + 5 * @day) ==
             %{enterprise: @start + 2 * @day, features: %{"sso" => @start + 2 * @day}}
  end

  test "a feature this release does not know gets no end", c do
    claims = install(c, ee_claims(c.sub, @start, features: ["sso", "unknown"]))

    # Stored, ended by its exp, and not dropped yet.
    assert Store.ends(claims["exp"] + @day) ==
             %{enterprise: claims["exp"], features: %{"sso" => claims["exp"]}}

    at(@start + @day)
    :ok = Store.revoke(:jti, claims["jti"], claims["exp"])

    assert Store.ends(@start + 2 * @day) ==
             %{enterprise: @start + @day, features: %{"sso" => @start + @day}}
  end

  test "a license signed again by another key keeps that key, so a revocation of the old key does not end it",
       c do
    claims = install(c, ee_claims(c.sub, @start))
    [license] = Node.held(Node.context(trusted([c.key]), c.sub, Store.revocations(), @start))

    locked(fn -> Store.put(%{license | kid: "another-key"}, [], c.admin.person.id, true) end)
    assert Repo.get!(StoredLicense, claims["jti"]).kid == "another-key"

    at(@start + @day)
    :ok = Store.revoke(:kid, kid(c.key, :ee))

    assert Store.ends(@start + 2 * @day) == %{enterprise: nil, features: %{}}
  end

  # D-269: the license server signs a license again at each answer; the row the store reads and
  # the database traces follows the token the node enforces.
  test "a license signed again with other claims replaces every claim its row keeps", c do
    claims = install(c, ee_claims(c.sub, @start))
    [license] = Node.held(Node.context(trusted([c.key]), c.sub, Store.revocations(), @start))
    signed_again = %{license | exp: license.exp + @day, features: ["sso", "audit"]}

    locked(fn -> Store.put(signed_again, [], c.admin.person.id, true) end)

    assert %StoredLicense{exp: exp, features: ["sso", "audit"]} =
             Repo.get!(StoredLicense, claims["jti"])

    assert exp == license.exp + @day
  end

  test "a license whose key the release revokes ends when a node first finds it, and its row stays",
       c do
    claims = install(c, ee_claims(c.sub, @start))
    release = revoking(c.key, kids: [kid(c.key, :ee)])

    at(@start + 2 * @day)
    :ok = Store.release_revocations(release)

    assert Store.ends(@start + 3 * @day) ==
             %{enterprise: @start + 2 * @day, features: %{"sso" => @start + 2 * @day}}

    assert [%StoredLicense{jti: jti}] = Repo.all(StoredLicense)
    assert jti == claims["jti"]

    # D-266: no person decided it, so the governance plane records it as its own decision.
    assert governance_decisions("license.release_revocation") ==
             [%{"kids" => [kid(c.key, :ee)], "jtis" => []}]
  end

  test "a license the release revokes by its jti ends when a node first finds it, and its row goes",
       c do
    claims = install(c, ee_claims(c.sub, @start))
    release = revoking(c.key, jtis: %{claims["jti"] => claims["exp"]})

    at(@start + 2 * @day)
    :ok = Store.release_revocations(release)

    assert Store.ends(@start + 3 * @day) ==
             %{enterprise: @start + 2 * @day, features: %{"sso" => @start + 2 * @day}}

    assert Repo.all(StoredLicense) == []
  end

  test "a node that finds the release's revocation again writes nothing more", c do
    install(c, ee_claims(c.sub, @start))
    release = revoking(c.key, kids: [kid(c.key, :ee)])

    at(@start + 2 * @day)
    :ok = Store.release_revocations(release)
    version = Store.version()

    at(@start + 4 * @day)
    :ok = Store.release_revocations(release)

    assert {Store.version(), Store.ends(@start + 5 * @day)} ==
             {version, %{enterprise: @start + 2 * @day, features: %{"sso" => @start + 2 * @day}}}

    assert length(governance_decisions("license.release_revocation")) == 1
  end

  test "a release whose revocations cover no stored license writes nothing", c do
    install(c, ee_claims(c.sub, @start))
    version = Store.version()

    at(@start + @day)
    :ok = Store.release_revocations(revoking(c.key, kids: ["another-key"], jtis: %{"gone" => 1}))

    assert {Store.version(), Store.revocations(), Store.ends(@start + 2 * @day)} ==
             {version, %{kids: MapSet.new(), jtis: MapSet.new()},
              %{enterprise: nil, features: %{}}}

    assert governance_decisions("license.release_revocation") == []
  end

  test "a release that revokes a license before it starts gives it no end", c do
    install(c, claims(c.sub, @start))

    claims =
      install(c, ee_claims(c.sub, @start, nbf: @start + 10 * @day, exp: @start + 20 * @day))

    at(@start + @day)
    :ok = Store.release_revocations(revoking(c.key, jtis: %{claims["jti"] => claims["exp"]}))

    assert Store.ends(@start + 30 * @day) == %{enterprise: nil, features: %{}}
  end

  defp revoking(key, revoked) do
    %{
      trusted([key])
      | revoked_kids: MapSet.new(Keyword.get(revoked, :kids, [])),
        revoked_jtis: Keyword.get(revoked, :jtis, %{})
    }
  end

  defp install(c, claims) do
    assert {:ok, _reading} = Licensing.install(c.admin, sign(c.key, claims))
    claims
  end

  defp locked(write) do
    {:ok, :ok} =
      Repo.transact(fn ->
        :ok = Store.lock()
        {:ok, write.()}
      end)
  end

  defp at(unix), do: stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(unix) end)
end
