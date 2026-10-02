defmodule Ehos.SignIn.PrunerTest do
  # #129, #138: the pruner forgets ended sessions, expired codes and expired refresh tokens on its
  # own, every interval; a store the database does not answer is logged, the others are still
  # pruned, and it is pruned again on the next pass. The governance plane starts it when it is
  # enabled.
  #
  # Not async: the pruner is its own process, which the sandbox is shared with, and one test sets
  # the application's environment.
  use Ehos.DataCase, async: false

  import ExUnit.CaptureLog

  alias Attesto.{AuthorizationCode, RefreshToken, Secret}
  alias Ehos.SignIn
  alias Ehos.SignIn.{Code, CodeStore, EndedSession, Pruner, RefreshStore}

  @moduletag evidence: "D-64"

  test "prunes every interval, and goes on when a pass fails" do
    test = self()
    {:ok, passes} = Agent.start_link(fn -> 0 end)

    old =
      Repo.insert!(%EndedSession{
        sid: "sid-#{System.unique_integer([:positive])}",
        ended_at: System.os_time(:second) - SignIn.absolute_limit_seconds() - 60
      })

    prune = fn ->
      pass = Agent.get_and_update(passes, &{&1 + 1, &1 + 1})

      if pass == 1,
        do: raise(DBConnection.ConnectionError, "the database did not answer"),
        else: :ok = SignIn.prune_ended_sessions()

      send(test, {:pruned, pass})
      :ok
    end

    log =
      capture_log(fn ->
        start_supervised!(
          {Pruner,
           name: :pruner_under_test, interval: 10, prunes: [{"ended sign-in sessions", prune}]}
        )

        assert_receive {:pruned, 2}, 1_000
        assert_receive {:pruned, 3}, 1_000
        stop_supervised!(Pruner)
      end)

    assert log =~ "ended sign-in sessions could not be pruned: the database did not answer"
    refute Repo.get(EndedSession, old.sid)
  end

  test "makes its first pass soon after it starts, not an interval later" do
    test = self()

    prune = fn ->
      send(test, :pruned)
      :ok
    end

    start_supervised!(
      {Pruner,
       name: :pruner_under_test,
       interval: :timer.hours(1),
       first_within: 10,
       prunes: [{"ended sign-in sessions", prune}]}
    )

    assert_receive :pruned, 1_000
    refute_receive :pruned, 100
  end

  test "a pass prunes ended sessions, expired codes and expired refresh tokens" do
    now = System.os_time(:second)

    ended =
      Repo.insert!(%EndedSession{
        sid: "sid-#{System.unique_integer([:positive])}",
        ended_at: now - SignIn.absolute_limit_seconds() - 60
      })

    {:ok, code} =
      AuthorizationCode.issue(
        CodeStore,
        %{
          client_id: "ledger/production",
          redirect_uri: "https://ledger.production.ehos.test/auth/ehos/callback",
          code_challenge: Base.url_encode64(:crypto.hash(:sha256, "v"), padding: false),
          code_challenge_method: "S256",
          subject: Ecto.UUID.generate(),
          scope: ["openid"],
          claims: %{"nonce" => "n"}
        },
        ttl: 1,
        now: now - 3600
      )

    {:ok, refresh} =
      RefreshToken.issue(
        RefreshStore,
        %{
          subject: Ecto.UUID.generate(),
          client_id: "ledger/production",
          scope: ["openid"],
          auth_time: now,
          claims: %{"granted" => ["ledger/production"]}
        },
        ttl: 1,
        now: now - SignIn.absolute_limit_seconds() - 3600
      )

    start_supervised!(
      {Pruner, name: :pruner_under_test, interval: :timer.hours(1), first_within: 1}
    )

    assert eventually(fn ->
             is_nil(Repo.get(EndedSession, ended.sid)) and
               is_nil(Repo.get(Code, Secret.hash(code))) and
               RefreshStore.get(Secret.hash(refresh.token)) == :error
           end)
  end

  test "a store the database does not answer leaves the others pruned" do
    test = self()

    log =
      capture_log(fn ->
        start_supervised!(
          {Pruner,
           name: :pruner_under_test,
           interval: :timer.hours(1),
           first_within: 1,
           prunes: [
             {"sign-in codes",
              fn -> raise DBConnection.ConnectionError, "the database did not answer" end},
             {"refresh tokens",
              fn ->
                send(test, :pruned)
                :ok
              end}
           ]}
        )

        assert_receive :pruned, 1_000
        stop_supervised!(Pruner)
      end)

    assert log =~ "sign-in codes could not be pruned: the database did not answer"
  end

  test "is started on a governance node when enabled, and not otherwise" do
    previous = Application.get_env(:ehos, Pruner)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:ehos, Pruner, previous),
        else: Application.delete_env(:ehos, Pruner)
    end)

    Application.put_env(:ehos, Pruner, enabled: true)
    assert Pruner in Ehos.Application.children(:governance)

    Application.put_env(:ehos, Pruner, enabled: false)
    refute Pruner in Ehos.Application.children(:governance)
    refute Pruner in Ehos.Application.children(:operator)
  end

  # Whether `done?` holds within a second, asked every 10 ms.
  defp eventually(done?, tries \\ 100) do
    cond do
      done?.() -> true
      tries == 0 -> false
      true -> receive(after: (10 -> eventually(done?, tries - 1)))
    end
  end
end
