defmodule Ehos.Mail.RelayTest do
  # D-141: a host an application names is marked when it is the installation's mail relay, by name
  # or by an address it resolves to; nothing is refused.
  use ExUnit.Case, async: true

  alias Ehos.Mail.Relay

  @relay "smtp-relay.example.com"

  # The relay at 192.0.2.10; `alias.example.org` a name of the application's own pointing there.
  defp lookup(~c"smtp-relay.example.com", :a), do: [{192, 0, 2, 10}]
  defp lookup(~c"alias.example.org", :a), do: [{192, 0, 2, 10}]
  defp lookup(~c"registry.example.org", :a), do: [{198, 51, 100, 7}]
  # An alias whose chain names the relay, answered from another address of the relay's pool.
  defp lookup(~c"chain.example.org", :a), do: [~c"smtp-relay.example.com.", {192, 0, 2, 99}]
  defp lookup(_name, _type), do: []

  defp mark(hosts, opts \\ []),
    do: Relay.mark(hosts, Keyword.merge([relay: @relay, lookup: &lookup/2], opts))

  test "marks the relay by its name, whatever its case or a final dot, on any port" do
    assert [%{mail_relay: true}, %{mail_relay: true}] =
             mark([
               %{host: "smtp-relay.example.com", port: 465},
               %{host: "SMTP-Relay.Example.com.", port: 443}
             ])
  end

  test "marks a name that resolves to one of the relay's addresses" do
    assert [%{host: "alias.example.org", mail_relay: true}] =
             mark([%{host: "alias.example.org", port: 465}])
  end

  test "marks a name whose aliases lead to the relay, whatever address it is answered from" do
    assert [%{mail_relay: true}] = mark([%{host: "chain.example.org", port: 465}])
  end

  # The relay may itself be an alias of a provider's pool, which the application names directly.
  test "marks a host that is a name the relay's aliases lead through" do
    lookup = fn
      ~c"smtp.company.example", :a -> [~c"pool.provider.example.", {203, 0, 113, 1}]
      ~c"pool.provider.example", :a -> [{203, 0, 113, 2}]
      _name, _type -> []
    end

    assert [%{mail_relay: true}] =
             Relay.mark([%{host: "pool.provider.example", port: 465}],
               relay: "smtp.company.example",
               lookup: lookup
             )
  end

  # The names are an application author's: forty that answer slowly take about one's time.
  test "looks every name up at once" do
    hosts = for n <- 1..40, do: %{host: "slow#{n}.example.org", port: 443}

    slow = fn _name, _type ->
      Process.sleep(300)
      []
    end

    {micros, marked} = :timer.tc(fn -> Relay.mark(hosts, relay: @relay, lookup: slow) end)
    assert Enum.all?(marked, &(&1.mail_relay == false))
    assert micros < 1_500_000
  end

  test "takes a relay given as an address as that address" do
    assert [%{host: "alias.example.org", mail_relay: true}] =
             mark([%{host: "alias.example.org", port: 465}], relay: "192.0.2.10")
  end

  test "leaves another host unmarked, and a name that resolves to nothing" do
    assert [%{mail_relay: false}, %{mail_relay: false}] =
             mark([
               %{host: "registry.example.org", port: 443},
               %{host: "nowhere.example.org", port: 443}
             ])
  end

  test "marks nothing where EHOS sends no mail, and resolves nothing then" do
    assert [%{mail_relay: false}] =
             Relay.mark([%{host: @relay, port: 465}],
               relay: nil,
               lookup: fn _name, _type -> flunk("nothing is resolved without a relay") end
             )
  end

  test "keeps what each host has" do
    assert [%{host: "registry.example.org", port: 8443, mail_relay: false}] =
             mark([%{host: "registry.example.org", port: 8443}])
  end
end
