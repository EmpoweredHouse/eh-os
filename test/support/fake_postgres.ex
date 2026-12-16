defmodule Ehos.FakePostgres do
  @moduledoc """
  A false PostgreSQL server for the tests of channel binding (D-240): an impostor who holds a
  certificate that the client trusts, as a holder of the data CA's key would, and who asks for the
  password instead of binding the login to the TLS channel.

  It speaks only the start of PostgreSQL's protocol: it accepts the SSL request, completes the TLS
  handshake with a certificate for `localhost` from a test CA, reads the startup message, and then,
  by its mode:

    * `:cleartext` asks for the password in clear;
    * `:scram` offers SCRAM-SHA-256 without SCRAM-SHA-256-PLUS;
    * `:close` closes the connection.

  After that it reads one message, closes, and sends the test process that started it
  `{Ehos.FakePostgres, :connection, received}`, where `received` lists what the client sent, in
  order. It never completes a login: what the test needs to see is whether the client sent a
  password, and how it chose to sign in.

  No Elixir library plays a PostgreSQL server; this one is written for these tests.
  """

  @ssl_request 80_877_103
  @protocol_3 196_608

  @typedoc "What the impostor does once it has the startup message."
  @type mode() :: :cleartext | :scram | :close

  @typedoc "One message of the client, as the impostor read it."
  @type message() ::
          {:startup, %{optional(String.t()) => String.t()}}
          | {:password, String.t()}
          | {:sasl_initial_response, mechanism :: String.t(), data :: binary()}
          | :terminate
          | {:message, type :: byte(), body :: binary()}

  @typedoc "Where the impostor listens, and the CA certificates a client trusts it with."
  @type t() :: %{port: :inet.port_number(), cacerts: [:public_key.der_encoded()]}

  @doc """
  Starts the impostor in `mode` for the current test, stopped with it, on a free port of the
  loopback address. Each connection it serves ends in a message to the caller.
  """
  @spec start!(mode()) :: t()
  def start!(mode) when mode in [:cleartext, :scram, :close] do
    %{server_config: server, client_config: client} = certificates()
    owner = self()

    {:ok, listen} =
      :gen_tcp.listen(0, [
        :binary,
        active: false,
        packet: :raw,
        ip: {127, 0, 0, 1},
        reuseaddr: true
      ])

    {:ok, port} = :inet.port(listen)
    tls = Keyword.take(server, [:cert, :key, :cacerts])

    ExUnit.Callbacks.start_supervised!(
      {Task, fn -> accept(listen, tls, mode, owner) end},
      id: {__MODULE__, port}
    )

    %{port: port, cacerts: Keyword.fetch!(client, :cacerts)}
  end

  defp certificates do
    localhost = {:Extension, {2, 5, 29, 17}, false, [dNSName: ~c"localhost"]}
    # RSA, which the TLS defaults of Postgrex take; the test data's default EC curve they do not.
    rsa = [key: {:rsa, 2048, 65_537}]

    :public_key.pkix_test_data(%{
      server_chain: %{root: rsa, intermediates: [], peer: [{:extensions, [localhost]} | rsa]},
      client_chain: %{root: rsa, intermediates: [], peer: rsa}
    })
  end

  # The listening socket closes with the test process that opened it, which ends the task.
  defp accept(listen, tls, mode, owner) do
    case :gen_tcp.accept(listen) do
      {:ok, socket} ->
        send(owner, {__MODULE__, :connection, serve(socket, tls, mode)})
        accept(listen, tls, mode, owner)

      {:error, :closed} ->
        :ok
    end
  end

  defp serve(socket, tls, mode) do
    with {:ok, <<8::32, @ssl_request::32>>} <- :gen_tcp.recv(socket, 8, 5_000),
         :ok <- :gen_tcp.send(socket, "S"),
         {:ok, ssl} <- :ssl.handshake(socket, tls, 5_000) do
      received = ssl |> startup() |> answer(ssl, mode)
      :ssl.close(ssl)
      received
    else
      _refused ->
        :gen_tcp.close(socket)
        []
    end
  end

  defp startup(ssl) do
    {:ok, <<length::32>>} = :ssl.recv(ssl, 4, 5_000)
    {:ok, <<@protocol_3::32, parameters::binary>>} = :ssl.recv(ssl, length - 4, 5_000)
    {:startup, parameters(parameters)}
  end

  defp parameters(binary) do
    binary
    |> String.split(<<0>>, trim: true)
    |> Enum.chunk_every(2)
    |> Map.new(fn [name, value] -> {name, value} end)
  end

  defp answer(startup, _ssl, :close), do: [startup]

  defp answer(startup, ssl, :cleartext) do
    :ok = :ssl.send(ssl, <<?R, 8::32, 3::32>>)
    [startup | next(ssl, :cleartext)]
  end

  defp answer(startup, ssl, :scram) do
    mechanisms = <<"SCRAM-SHA-256", 0, 0>>
    :ok = :ssl.send(ssl, <<?R, byte_size(mechanisms) + 8::32, 10::32, mechanisms::binary>>)
    [startup | next(ssl, :scram)]
  end

  # One message, or none when the client closes. A client that refuses the server ends the
  # session with a Terminate message, or closes. A client that neither answers nor closes fails the test: the task crashes, and the
  # test waits for its message in vain.
  defp next(ssl, mode) do
    with {:ok, <<type, length::32>>} <- :ssl.recv(ssl, 5, 5_000),
         {:ok, body} <- body(ssl, length - 4) do
      [message(type, body, mode)]
    else
      {:error, :closed} -> []
    end
  end

  defp body(_ssl, 0), do: {:ok, <<>>}
  defp body(ssl, length), do: :ssl.recv(ssl, length, 5_000)

  defp message(?p, body, :cleartext), do: {:password, String.trim_trailing(body, <<0>>)}

  defp message(?p, body, :scram) do
    [mechanism, <<_length::32, data::binary>>] = :binary.split(body, <<0>>)
    {:sasl_initial_response, mechanism, data}
  end

  defp message(?X, <<>>, _mode), do: :terminate
  defp message(type, body, _mode), do: {:message, type, body}
end
