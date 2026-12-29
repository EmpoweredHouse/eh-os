defmodule Ehos.Ei.ChildrenTest do
  use ExUnit.Case, async: true

  alias Ehos.Ei.{Bounded, KeysImpl, Settings}

  @settings %Settings{
    governance: "https://ehos-governance.ehos-system.svc:4444",
    governance_ca: "/etc/ehos/governance-ca/ca.crt",
    token_file: "/var/run/ehos/governance/token",
    issuer: "https://ehos.test",
    pseudonym_key_file: "/etc/ehos/ei-pseudonym/key",
    cursor_key_file: "/etc/ehos/ei-cursor/key"
  }

  test "starts its pools to EHOS and to the applications, the registry of open requests, its rate limit's counter, its probes and its listener" do
    assert [pool, applications, in_flight, counter, {Bandit, probes}, {Bandit, listener}] =
             Ehos.Ei.children(settings: @settings)

    assert pool.id == Ehos.Ei.GovernancePool
    assert applications.id == Ehos.Ei.ApplicationsPool
    assert in_flight.id == Ehos.Ei.InFlight
    assert counter == {Ehos.RateLimit.Counter, clean_period: :timer.minutes(1)}
    assert probes[:plug] == Ehos.Ei.Health
    assert probes[:port] == 4001
    assert listener[:port] == 8080

    assert listener[:plug] ==
             {Ehos.Ei.Endpoint,
              settings: @settings,
              rate: [requests: 600],
              in_flight: Ehos.Ei.InFlight,
              limits: Bounded.limits()}
  end

  test "the pool to EHOS holds 8 connections and uses none again after 1 second unused" do
    [pool | _] = Ehos.Ei.children(settings: @settings)
    {Finch, :start_link, [options]} = pool.start

    assert options[:pools].default[:size] == 8
    assert options[:pools].default[:count] == 1
    assert options[:pools].default[:conn_max_idle_time] == 1_000
  end

  test "the pool to the applications holds 8 connections, and trusts the applications' CA where the settings name one" do
    [_pool, applications | _] = Ehos.Ei.children(settings: @settings)
    {Finch, :start_link, [options]} = applications.start

    assert options[:name] == Ehos.Ei.ApplicationsPool
    assert options[:pools].default[:size] == 8
    assert options[:pools].default[:conn_opts] == [transport_opts: [timeout: 15_000]]

    settings = %{@settings | applications_ca: "/etc/ehos/applications-ca/ca.crt"}
    [_pool, applications | _] = Ehos.Ei.children(settings: settings)
    {Finch, :start_link, [options]} = applications.start

    assert options[:pools].default[:conn_opts] ==
             [
               transport_opts: [
                 timeout: 15_000,
                 cacertfile: "/etc/ehos/applications-ca/ca.crt"
               ]
             ]
  end

  test "the listener takes the rate limit, the registry of open requests and the limits of the work on one answer as start options" do
    [_pool, _applications, in_flight, _counter, _probes, {Bandit, listener}] =
      Ehos.Ei.children(
        settings: @settings,
        rate: [requests: 5],
        in_flight: :ei_open_requests,
        limits: [milliseconds: 100, reductions: 1_000, heap_words: 100_000]
      )

    assert in_flight.id == :ei_open_requests

    assert listener[:plug] ==
             {Ehos.Ei.Endpoint,
              settings: @settings,
              rate: [requests: 5],
              in_flight: :ei_open_requests,
              limits: [milliseconds: 100, reductions: 1_000, heap_words: 100_000]}
  end

  test "the listener holds at most 8 connections at once, each over HTTP/1.1, closes one after 2 seconds without a request, and keeps the next in line for 5 seconds" do
    [_pool, _applications, _in_flight, _counter, _probes, {Bandit, listener}] =
      Ehos.Ei.children(settings: @settings)

    assert listener[:thousand_island_options] ==
             [
               num_acceptors: 1,
               num_connections: 8,
               max_connections_retry_wait: 100,
               max_connections_retry_count: 50,
               read_timeout: 2_000
             ]

    assert listener[:http_2_options] == [enabled: false]
  end

  test "does not start on settings it could not read, and says why" do
    assert_raise RuntimeError, "cannot start the ei role: EHOS_EI is not set", fn ->
      Ehos.Ei.children(settings_error: "EHOS_EI is not set")
    end
  end

  describe "preflight/1" do
    @describetag :tmp_dir

    test "keeps both keys of 32 bytes or more, without the space around them", %{tmp_dir: dir} do
      pseudonym = String.duplicate("p", 32)
      cursor = String.duplicate("c", 44)

      settings = %{
        @settings
        | pseudonym_key_file: write(dir, "pseudonym", pseudonym <> "\n"),
          cursor_key_file: write(dir, "cursor", "  " <> cursor <> "\n")
      }

      assert Ehos.Ei.preflight(settings: settings) == :ok
      assert {KeysImpl.pseudonym(), KeysImpl.cursor()} == {pseudonym, cursor}
    end

    test "refuses to start without a key, with a short one or with one key twice, and says why",
         %{tmp_dir: dir} do
      key = write(dir, "key", String.duplicate("k", 32))
      other = write(dir, "other", String.duplicate("o", 32))
      short = write(dir, "short", String.duplicate("s", 31))
      missing = Path.join(dir, "missing")

      assert preflight(missing, other) ==
               {:error, "the pseudonym key #{missing} does not read: no such file or directory"}

      assert preflight(key, missing) ==
               {:error, "the cursor key #{missing} does not read: no such file or directory"}

      assert preflight(short, other) ==
               {:error, "the pseudonym key #{short} is shorter than 32 bytes"}

      assert preflight(key, short) == {:error, "the cursor key #{short} is shorter than 32 bytes"}

      assert preflight(key, write(dir, "same", String.duplicate("k", 32) <> "\n")) ==
               {:error,
                "the pseudonym key and the cursor key are the same: give each a key of its own"}
    end

    test "refuses to start on settings it could not read" do
      assert Ehos.Ei.preflight(settings_error: "EHOS_EI is not set") ==
               {:error, "cannot start the ei role: EHOS_EI is not set"}

      assert Ehos.Ei.preflight([]) == {:error, "cannot start the ei role: no settings"}
    end
  end

  defp preflight(pseudonym, cursor) do
    Ehos.Ei.preflight(
      settings: %{@settings | pseudonym_key_file: pseudonym, cursor_key_file: cursor}
    )
  end

  defp write(dir, name, content) do
    file = Path.join(dir, name)
    File.write!(file, content)
    file
  end
end
