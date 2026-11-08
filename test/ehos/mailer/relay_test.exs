defmodule Ehos.Mailer.RelayTest do
  # D-141: a host an application names is marked when it is the installation's mail relay, by name
  # or by an address it resolves to; nothing is refused.
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Mailer.Relay

  setup :verify_on_exit!

  @relay "smtp-relay.example.com"

  test "marks the relay by its name, whatever its case or a final dot, on any port" do
    mock_answers()

    assert [%{mail_relay: true}, %{mail_relay: true}] =
             mark([
               %{host: "smtp-relay.example.com", port: 465},
               %{host: "SMTP-Relay.Example.com.", port: 443}
             ])
  end

  test "marks a name that resolves to one of the relay's addresses" do
    mock_answers()

    assert [%{host: "alias.example.org", mail_relay: true}] =
             mark([%{host: "alias.example.org", port: 465}])
  end

  test "marks a name whose aliases lead to the relay, whatever address it is answered from" do
    mock_answers()

    assert [%{mail_relay: true}] = mark([%{host: "chain.example.org", port: 465}])
  end

  # The relay may itself be an alias of a provider's pool, which the application names directly.
  test "marks a host that is a name the relay's aliases lead through" do
    mock_answers_through_pool()

    assert [%{mail_relay: true}] =
             Relay.mark([%{host: "pool.provider.example", port: 465}],
               relay: "smtp.company.example"
             )
  end

  # The names are an application author's: forty that answer slowly take about one's time.
  test "looks every name up at once" do
    hosts = for n <- 1..40, do: %{host: "slow#{n}.example.org", port: 443}

    mock_slow_answers()

    {micros, marked} = :timer.tc(fn -> Relay.mark(hosts, relay: @relay) end)
    assert Enum.all?(marked, &(&1.mail_relay == false))
    assert micros < 1_500_000
  end

  test "takes a relay given as an address as that address" do
    mock_answers()

    assert [%{host: "alias.example.org", mail_relay: true}] =
             mark([%{host: "alias.example.org", port: 465}], relay: "192.0.2.10")
  end

  test "leaves another host unmarked, and a name that resolves to nothing" do
    mock_answers()

    assert [%{mail_relay: false}, %{mail_relay: false}] =
             mark([
               %{host: "registry.example.org", port: 443},
               %{host: "nowhere.example.org", port: 443}
             ])
  end

  test "marks nothing where EHOS sends no mail, and resolves nothing then" do
    mock_no_answers()

    assert Relay.mark([%{host: @relay, port: 465}], relay: nil) ==
             [%{host: @relay, port: 465, mail_relay: false}]
  end

  test "keeps what each host has" do
    mock_answers()

    assert mark([%{host: "registry.example.org", port: 8443}]) ==
             [%{host: "registry.example.org", port: 8443, mail_relay: false}]
  end

  defp mark(hosts, opts \\ []), do: Relay.mark(hosts, Keyword.merge([relay: @relay], opts))

  defp mock_no_answers,
    do: expect(Ehos.DNSMock, :answers, 0, fn _name, _type, _timeout_ms -> [] end)

  # The relay at 192.0.2.10; `alias.example.org` a name of the application's own pointing there;
  # `chain.example.org` an alias whose chain names the relay, answered from another address of the
  # relay's pool. Each name is resolved within the relay's bound of a second and a half.
  defp mock_answers do
    stub(Ehos.DNSMock, :answers, fn
      "smtp-relay.example.com", :a, 1_500 -> [{192, 0, 2, 10}]
      "alias.example.org", :a, 1_500 -> [{192, 0, 2, 10}]
      "registry.example.org", :a, 1_500 -> [{198, 51, 100, 7}]
      "chain.example.org", :a, 1_500 -> ["smtp-relay.example.com.", {192, 0, 2, 99}]
      _name, _type, 1_500 -> []
    end)
  end

  # The relay is an alias of a provider's pool.
  defp mock_answers_through_pool do
    stub(Ehos.DNSMock, :answers, fn
      "smtp.company.example", :a, _timeout_ms -> ["pool.provider.example.", {203, 0, 113, 1}]
      "pool.provider.example", :a, _timeout_ms -> [{203, 0, 113, 2}]
      _name, _type, _timeout_ms -> []
    end)
  end

  # Each name answered after 300 ms, with nothing.
  defp mock_slow_answers do
    stub(Ehos.DNSMock, :answers, fn _name, _type, _timeout_ms ->
      Process.sleep(300)
      []
    end)
  end
end
