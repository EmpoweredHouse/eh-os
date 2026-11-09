defmodule Ehos.Installation.Domain.CheckerTest do
  # D-158, D-162 (#1282): the check of the company's DNS records each day.
  use Ehos.DataCase, async: true

  import Hammox

  alias Ecto.Adapters.SQL.Sandbox
  alias Ehos.DNSZone
  alias Ehos.Installation.Domain.Checked
  alias Ehos.Installation.Domain.Checker

  @moduletag :capture_log

  setup :verify_on_exit!

  test "checks the records on its pass" do
    mock_domain_records(DNSZone.values("ehos.test"))
    DNSZone.stub(DNSZone.made("ehos.test"), host: "ehos.test")
    mock_now_told(self())

    checker =
      start_supervised!(
        {Checker, name: nil, first_within: :timer.hours(1), interval: :timer.hours(1)}
      )

    # The checker is started by the test's supervisor, not by this test: it is allowed what the test
    # holds, then given the pass its timer would give it.
    Sandbox.allow(Repo, self(), checker)

    for mock <- [Ehos.Installation.SettingsMock, Ehos.DNSMock, Ehos.ClockMock],
        do: allow(mock, self(), checker)

    send(checker, :pass)

    assert_receive :asked

    wait_for(fn ->
      Repo.get(Checked, "ehos.test") && Repo.get(Checked, "ehos.test").checked_at
    end)
  end

  test "a pass that raises says so and leaves the next pass to check" do
    mock_domain_records_raising()

    assert Checker.pass() == :failed
  end

  defp wait_for(fun, attempts \\ 50) do
    cond do
      fun.() -> :ok
      attempts == 0 -> flunk("the check did not end")
      true -> Process.sleep(20) && wait_for(fun, attempts - 1)
    end
  end

  defp mock_domain_records(said),
    do: stub(Ehos.Installation.SettingsMock, :domain_records, fn -> said end)

  defp mock_domain_records_raising,
    do:
      stub(Ehos.Installation.SettingsMock, :domain_records, fn ->
        raise "the settings are gone"
      end)

  defp mock_now_told(test) do
    stub(Ehos.ClockMock, :utc_now, fn ->
      send(test, :asked)
      Ehos.ClockImpl.utc_now()
    end)
  end
end
