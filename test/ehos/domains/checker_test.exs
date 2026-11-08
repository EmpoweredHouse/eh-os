defmodule Ehos.Domains.CheckerTest do
  # D-155 (#1371): the DNS check of the mapped domains whose check is due, on each pass.
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.DomainsFixtures
  import Hammox

  alias Ecto.Adapters.SQL.Sandbox
  alias Ehos.Accounts.Scope
  alias Ehos.DNSZone
  alias Ehos.Domains
  alias Ehos.Domains.Checker
  alias Ehos.Domains.Mapping

  @moduletag :capture_log

  setup :verify_on_exit!

  test "moves a mapping whose record is made to Issuing on its pass" do
    public_installation()
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    production = production_fixture()
    application = deployed!(administrator, production)
    domain = "#{application.name}.client.example"
    DNSZone.stub(%{}, host: "ehos.test", zones: ["client.example"])

    {:ok, _mapping} =
      Domains.map(Scope.for_person(administrator), %{
        "domain" => domain,
        "application" => application.name,
        "environment" => production.name
      })

    DNSZone.stub(
      %{{domain, :cname} => ["edge.ehos.test"], {"edge.ehos.test", :a} => ["203.0.113.10"]},
      host: "ehos.test",
      zones: ["client.example"]
    )

    {1, _rows} =
      Repo.update_all(from(m in Mapping),
        set: [next_check_at: DateTime.add(DateTime.utc_now(), -1)]
      )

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

    wait_for(fn -> Repo.get_by!(Mapping, name: domain).state == :issuing end)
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

  defp mock_domain_records_raising,
    do:
      stub(Ehos.Installation.SettingsMock, :domain_records, fn ->
        raise "the settings are gone"
      end)
end
