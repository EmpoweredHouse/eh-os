defmodule Ehos.DNS do
  @moduledoc """
  Asks DNS what a name holds, as a way out, so a test says what a name resolves to and resolves
  nothing (`Ehos.DNSMock`, D-160). The implementation is `Ehos.DNSImpl`, chosen at compile time
  with `config :ehos, Ehos.DNS, impl: …`.
  """

  use Boundary

  @typedoc "What an answer holds: an address, or the name an alias on the way leads to."
  @type answer :: :inet.ip_address() | String.t()

  @typedoc """
  One record of a server's reply: its owner, lowercase and without the trailing dot, its type, and
  its data. The data is an IP address as text for `:a` and `:aaaa`, a name for `:ns`, `:cname` and
  `:soa` (the zone's primary name server), and `{flags, tag, value}` for `:caa`.
  """
  @type resource_record :: %{
          name: String.t(),
          type: atom(),
          data: String.t() | {non_neg_integer(), String.t(), String.t()}
        }

  @typedoc """
  A server's reply: its response code (`:noerror`, `:nxdomain`, or another), the records of its
  answer section, and those of its authority section, where a referral and a zone's `SOA` are.
  """
  @type reply :: %{rcode: atom(), answers: [resource_record()], authority: [resource_record()]}

  @doc """
  What the answer for `name`'s records of `type` holds: its addresses, and the names of the aliases
  (CNAME) on the way, each as DNS writes it. Nothing when the name resolves to nothing, or is not
  answered within `timeout_ms`, its retries included.
  """
  @callback answers(name :: String.t(), type :: :a | :aaaa, timeout_ms :: pos_integer()) ::
              [answer()]

  @doc """
  Asks `server` for the records of `type` at `name` (D-162): at an IPv4 address, with no recursion,
  as an authoritative name server is asked; or `:recursive`, through the node's own resolver.
  `{:error, reason}` when no reply came, as a sentence. A reply that says the name is not there, or
  that refuses, is a reply, with its response code.
  """
  @callback query(name :: String.t(), type :: atom(), server :: :inet.ip4_address() | :recursive) ::
              {:ok, reply()} | {:error, String.t()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.DNSImpl do
  @moduledoc """
  Resolves with `:inet_res`, through the resolvers the node is configured with, and asks a name
  server by its address, over UDP and then TCP.
  """

  @behaviour Ehos.DNS

  @impl true
  def answers(name, type, timeout_ms) do
    case :inet_res.resolve(String.to_charlist(name), :in, type, [], timeout_ms) do
      {:ok, message} ->
        for record <- :inet_dns.msg(message, :anlist),
            :inet_dns.rr(record, :type) in [type, :cname],
            do: answer(:inet_dns.rr(record, :data))

      {:error, _reason} ->
        []
    end
  end

  defp answer(address) when is_tuple(address), do: address
  defp answer(alias_name), do: to_string(alias_name)

  # D-162: a question gets at most 5 seconds in all, its retries and a fall back to TCP included,
  # which `:inet_res` otherwise lets run for minutes; each try at most 2.
  @query_timeout 5_000
  @try_timeout 2_000

  # What a server's answer may hold, in characters, so that what it gives is shown and kept, never
  # an unbounded value.
  @max_data 255

  @impl true
  def query(name, type, server) do
    options =
      case server do
        :recursive -> [timeout: @try_timeout]
        address -> [nameservers: [{address, 53}], recurse: false, retry: 2, timeout: @try_timeout]
      end

    name
    |> String.to_charlist()
    |> :inet_res.resolve(:in, type, options, @query_timeout)
    |> replied()
  end

  defp replied({:ok, message}), do: {:ok, reply(message)}

  # An answer without records, `NXDOMAIN`, `REFUSED` and `SERVFAIL` among them, is an answer: its
  # message is kept, with its response code, for the caller to read.
  defp replied({:error, {_code, message}}) when is_tuple(message), do: {:ok, reply(message)}
  defp replied({:error, :nxdomain}), do: {:ok, %{rcode: :nxdomain, answers: [], authority: []}}
  defp replied({:error, reason}), do: {:error, "no answer (#{inspect(reason)})"}

  defp reply(message) do
    header = :inet_dns.msg(message, :header)

    %{
      rcode: rcode(:inet_dns.header(header, :rcode)),
      answers: records(:inet_dns.msg(message, :anlist)),
      authority: records(:inet_dns.msg(message, :nslist))
    }
  end

  defp rcode(0), do: :noerror
  defp rcode(2), do: :servfail
  defp rcode(3), do: :nxdomain
  defp rcode(5), do: :refused
  defp rcode(code), do: code

  # At most so many records of a section: a reply over TCP can hold thousands, and each is shown.
  @max_records 16

  defp records(list) do
    for rr <- Enum.take(list, @max_records),
        type = :inet_dns.rr(rr, :type),
        data = data(type, :inet_dns.rr(rr, :data)),
        data != nil,
        do: %{name: name(:inet_dns.rr(rr, :domain)), type: type, data: data}
  end

  defp data(type, address) when type in [:a, :aaaa], do: address |> :inet.ntoa() |> to_string()
  defp data(type, target) when type in [:ns, :cname], do: name(target)
  defp data(:soa, soa) when is_tuple(soa), do: soa |> elem(0) |> name()
  defp data(:caa, {flags, tag, value}), do: {flags, shown(tag), shown(value)}
  defp data(_type, _data), do: nil

  defp name(name), do: name |> shown() |> String.trim_trailing(".") |> String.downcase()

  # A server's text as EHOS shows and keeps it: at most so many characters, valid UTF-8, each
  # invalid byte and each control or format character, NUL among them, as `?`.
  defp shown(text) do
    text
    |> IO.iodata_to_binary()
    |> at_most(@max_data * 4)
    |> String.replace_invalid("?")
    |> String.replace(~r/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u, "?")
    |> String.slice(0, @max_data)
  end

  defp at_most(text, most) when byte_size(text) > most, do: binary_part(text, 0, most)
  defp at_most(text, _most), do: text
end
