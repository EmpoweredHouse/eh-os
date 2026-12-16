defmodule Ehos.Repo.URLTest do
  # #1457: Ecto's refusal of a URL it cannot read holds the URL, the password with it, and the
  # start log keeps what config/runtime.exs raises.
  use ExUnit.Case, async: true

  alias Ehos.Repo.URL

  doctest URL

  @refused "DATABASE_URL is not a URL that Ecto can read. Set it as " <>
             "ecto://USER:PASSWORD@HOST/DATABASE, and percent-encode each character of the " <>
             "password that is not a letter or a digit."

  test "a URL Ecto reads is the repository's, a percent-encoded password included" do
    url = "ecto://ehos:pa%2Fss%23word@db.example:5432/ehos?pool_size=5"
    assert URL.from_env!(%{"DATABASE_URL" => url}) == url
  end

  test "a URL Ecto cannot read is refused by the variable's name, without the password" do
    for url <- [
          "ecto://ehos:pass/word-1457@db.example/ehos",
          "ecto://ehos:pass#word-1457@db.example/ehos",
          "ecto://ehos:pass?word-1457@db.example/ehos",
          "ecto://ehos:password-1457@db.example",
          "ecto://ehos:password-1457@db.example/ehos?pool_size=many"
        ] do
      error = assert_raise ArgumentError, fn -> URL.from_env!(%{"DATABASE_URL" => url}) end

      assert Exception.message(error) == @refused
      refute Exception.format(:error, error, []) =~ "1457"
    end
  end

  # D-240: Ecto merges the query over the Repo's configuration, so the URL would decide TLS and
  # channel binding instead of DATABASE_TLS and DATABASE_CHANNEL_BINDING.
  test "a URL that sets TLS or channel binding in its query is refused by the parameter's name" do
    for {query, name} <- [
          {"ssl=false", "ssl"},
          {"sslmode=disable", "sslmode"},
          {"channel_binding=disable", "channel_binding"},
          {"pool_size=5&channel_binding=prefer", "channel_binding"}
        ] do
      url = "ecto://ehos:password-1457@db.example/ehos?" <> query

      assert_raise ArgumentError,
                   "DATABASE_URL sets #{name} in its query, which would override " <>
                     "DATABASE_TLS and DATABASE_CHANNEL_BINDING. Remove it from the URL.",
                   fn -> URL.from_env!(%{"DATABASE_URL" => url}) end
    end
  end

  test "an unset or empty URL is missing" do
    for env <- [%{}, %{"DATABASE_URL" => ""}] do
      assert_raise ArgumentError,
                   "DATABASE_URL is missing. Set it as ecto://USER:PASSWORD@HOST/DATABASE.",
                   fn -> URL.from_env!(env) end
    end
  end

  # As config/runtime.exs reads it: the refusal is EHOS's own, so the guard keeps its message.
  test "the refusal is kept whole when config/runtime.exs reads the URL" do
    env = %{"DATABASE_URL" => "ecto://ehos:pass/word-1457@db.example/ehos"}

    error =
      assert_raise ArgumentError, @refused, fn ->
        Ehos.ProcessEnvironment.read!(fn -> URL.from_env!(env) end)
      end

    refute Exception.message(error) =~ "1457"
  end
end
