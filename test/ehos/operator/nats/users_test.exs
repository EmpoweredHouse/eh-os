defmodule Ehos.Operator.Nats.UsersTest do
  # D-206 (#1969): a bus proxy's NATS user, with its rights and its 30 days, and when the operator
  # keeps it, or issues another and names the one it replaces to be revoked.
  use ExUnit.Case, async: true

  alias Ehos.NatsJwt
  alias Ehos.Operator.Nats.{Nkey, Users}

  @moduletag evidence: "D-206"

  @now ~U[2026-11-29 12:00:00Z]
  @rights ["$JS.API.CONSUMER.MSG.NEXT.office.d1", "billing.invoice_issued.v1"]

  setup do
    account = Nkey.new(:account)
    %{account: account, public: Nkey.public_key(account)}
  end

  test "a user is signed by its account, publishes its rights, receives on its own inbox, and expires in 30 days",
       c do
    user = Users.issue(c.account, "ehos-bus-proxy:production/billing", @rights, @now)
    public = Nkey.public_key(user.seed)

    assert {:ok, claims} = NatsJwt.verify(user.jwt)
    assert claims["iss"] == c.public
    assert claims["sub"] == public
    assert claims["name"] == "ehos-bus-proxy:production/billing"
    assert claims["iat"] == DateTime.to_unix(@now)
    assert claims["exp"] == DateTime.to_unix(@now) + 30 * 24 * 3600
    assert claims["nats"]["pub"] == %{"allow" => @rights}
    assert claims["nats"]["sub"] == %{"allow" => ["_INBOX.#{public}.>"]}

    assert Users.claims(user.jwt) ==
             {:ok,
              %{
                public_key: public,
                account: c.public,
                issued_at: DateTime.to_unix(@now),
                publish: @rights
              }}
  end

  test "each user has a key of its own", c do
    first = Users.issue(c.account, "p", @rights, @now)
    second = Users.issue(c.account, "p", @rights, @now)

    refute first.seed == second.seed
  end

  test "a user with no rights publishes on nothing", c do
    user = Users.issue(c.account, "p", [], @now)

    assert {:ok, %{publish: []}} = Users.claims(user.jwt)
    assert {:ok, %{"nats" => %{"pub" => %{"deny" => [">"]}}}} = NatsJwt.verify(user.jwt)
  end

  test "a JWT it did not write is no user" do
    assert Users.claims("not.a.jwt") == :error
    assert Users.claims(nil) == :error
  end

  describe "the user a proxy holds" do
    setup c do
      {:ok, claims} = Users.claims(Users.issue(c.account, "p", @rights, @now).jwt)
      %{claims: claims}
    end

    test "is kept with the same rights for 20 days", c do
      assert Users.next(
               c.claims,
               c.public,
               Enum.reverse(@rights),
               {[], DateTime.add(@now, 19, :day)}
             ) ==
               :keep
    end

    test "is replaced, and is to be revoked, after 20 days, before it expires", c do
      assert Users.next(c.claims, c.public, @rights, {[], DateTime.add(@now, 20, :day)}) ==
               {:replace, c.claims.public_key}
    end

    # An earlier user left valid at a widening would keep, after a later narrowing, the rights
    # that narrowing takes away.
    test "is replaced, and is to be revoked, when its rights widen too", c do
      assert Users.next(c.claims, c.public, ["billing.invoice_voided.v1" | @rights], {[], @now}) ==
               {:replace, c.claims.public_key}
    end

    test "is issued again with nothing revoked once it has expired, revoked or narrowed", c do
      expired = DateTime.add(@now, 30, :day)

      for {publish, revoked} <- [
            {@rights, []},
            {tl(@rights), []},
            {@rights, [c.claims.public_key]}
          ] do
        assert Users.next(c.claims, c.public, publish, {revoked, expired}) == :issue
      end
    end

    test "is replaced, and is to be revoked, when its rights narrow", c do
      assert Users.next(c.claims, c.public, tl(@rights), {[], @now}) ==
               {:replace, c.claims.public_key}
    end

    test "is replaced, and revoked again, once the account revokes it, so NATS gets the revocation",
         c do
      assert Users.next(c.claims, c.public, @rights, {[c.claims.public_key], @now}) ==
               {:replace, c.claims.public_key}
    end

    test "is issued again when it is of another account", c do
      assert Users.next(c.claims, Nkey.public_key(Nkey.new(:account)), [], {[], @now}) ==
               :issue
    end

    test "is issued when there is none" do
      assert Users.next(nil, "A", @rights, {[], @now}) == :issue
    end
  end
end
