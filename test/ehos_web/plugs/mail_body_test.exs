defmodule EhosWeb.Plugs.MailBodyTest do
  # D-140: how a workload's message is read past the first 8 MB, with a body reader that sends
  # what each test gives. Not async: the node's place for a large body is one registry.
  use ExUnit.Case, async: false

  import Plug.Test

  alias EhosWeb.LargeBodies
  alias EhosWeb.Plugs.MailBody

  @first String.duplicate(" ", 8_000_000)

  test "decodes a body past 8 MB in the larger heap, in the node's place" do
    conn = parse([{:more, @first}, {:ok, ~s({"subject": "Hello"})}], 1_000)

    assert conn.body_params == %{"subject" => "Hello"}

    assert fn -> LargeBodies.hold(conn(:post, "/"), :mail, "another") end
           |> Task.async()
           |> Task.await() ==
             {:busy, ["a-workload"]}

    LargeBodies.release(:mail)
  end

  test "refuses a body past 8 MB that does not say its length, without the place" do
    # A chunked body could keep a read waiting past the deadline, a byte at a time.
    assert_raise Plug.Parsers.RequestTooLargeError, fn ->
      parse([{:more, @first}], 1_000, nil)
    end

    assert {:ok, _conn} = LargeBodies.hold(conn(:post, "/"), :mail, "another")
    LargeBodies.release(:mail)
  end

  test "stops reading a body that comes slowly once the time for the rest is up" do
    chunks = [{:more, @first} | List.duplicate({:more, " ", 30}, 20)]

    assert_raise Plug.TimeoutError, fn -> parse(chunks, 50) end
    # The place is given back when the request's process ends, after the answer.
    LargeBodies.release(:mail)
  end

  test "refuses a first read that stopped short of 8 MB as too large, without the place" do
    # As an HTTP/2 stream's read answers when it waits past its timeout.
    assert_raise Plug.Parsers.RequestTooLargeError, fn -> parse([{:more, "{"}], 1_000) end
    assert {:ok, _conn} = LargeBodies.hold(conn(:post, "/"), :mail, "another")
    LargeBodies.release(:mail)
  end

  @doc false
  # The body reader: the next of the chunks this process was given, after its wait.
  def read_given(conn, _opts) do
    [next | rest] = Process.get(:chunks)
    Process.put(:chunks, rest)

    case next do
      {status, chunk, wait} ->
        Process.sleep(wait)
        {status, chunk, conn}

      {status, chunk} ->
        {status, chunk, conn}
    end
  end

  defp parse(chunks, rest_within, length \\ "12000000") do
    Process.put(:chunks, chunks)

    opts =
      Plug.Parsers.init(
        parsers: [MailBody],
        json_decoder: Jason,
        body_reader: {__MODULE__, :read_given, []},
        length: Ehos.Mail.max_body_bytes(),
        max_parse_heap_size: Ehos.Mail.max_parse_heap_words(),
        rest_within: rest_within
      )

    conn =
      :post
      |> conn("/api/v1/mail")
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Plug.Conn.put_private(:ehos_mail_workload, "a-workload")

    conn
    |> then(&if(length, do: Plug.Conn.put_req_header(&1, "content-length", length), else: &1))
    |> Plug.Parsers.call(opts)
  end
end
