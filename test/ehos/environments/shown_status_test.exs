defmodule Ehos.Environments.ShownStatusTest do
  use ExUnit.Case, async: true

  alias Ehos.Environments.ShownStatusImpl

  test "pages that ask within 20 seconds share one read of the cluster" do
    name = name()
    test = self()

    read = fn ->
      send(test, :read)
      {:ok, %{deleting: false}}
    end

    assert ShownStatusImpl.read(name, read) == {:ok, %{deleting: false}}
    assert ShownStatusImpl.read(name, read) == {:ok, %{deleting: false}}
    assert_received :read
    refute_received :read
  end

  test "pages that ask during a read wait for its answer" do
    name = name()
    test = self()

    read = fn ->
      send(test, {:reading, self()})

      receive do
        :go -> {:ok, %{deleting: false}}
      end
    end

    asks = for _page <- 1..3, do: Task.async(fn -> ShownStatusImpl.read(name, read) end)
    assert_receive {:reading, reader}
    refute_receive {:reading, _another}, 100
    send(reader, :go)

    assert Task.await_many(asks) == List.duplicate({:ok, %{deleting: false}}, 3)
  end

  test "an error is not kept, and a forgotten answer is read again" do
    name = name()
    test = self()

    answers = fn answer ->
      fn ->
        send(test, {:read, answer})
        answer
      end
    end

    assert ShownStatusImpl.read(name, answers.({:error, :timeout})) == {:error, :timeout}

    assert ShownStatusImpl.read(name, answers.({:ok, %{deleting: false}})) ==
             {:ok, %{deleting: false}}

    assert ShownStatusImpl.forget(name) == :ok

    assert ShownStatusImpl.read(name, answers.({:ok, %{deleting: true}})) ==
             {:ok, %{deleting: true}}

    assert_received {:read, {:error, :timeout}}
    assert_received {:read, {:ok, %{deleting: false}}}
    assert_received {:read, {:ok, %{deleting: true}}}
  end

  defp name, do: "shown-#{System.unique_integer([:positive])}"
end
