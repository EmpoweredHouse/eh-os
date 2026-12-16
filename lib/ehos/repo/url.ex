defmodule Ehos.Repo.URL do
  @moduledoc """
  The governance plane's database URL, `DATABASE_URL`, read in `config/runtime.exs` and checked at
  start, so that a URL Ecto cannot read is refused without its password.

  Ecto parses the URL when `Ehos.Repo` starts, and refuses one it cannot read with an
  `Ecto.InvalidURLError` whose message holds the whole URL. A password with an unencoded `/`, `?`
  or `#`, a URL without a database, or a query parameter that is not a number all do that, and the
  password then goes to the start log. This module asks Ecto's own parser first, and refuses with
  the variable's name alone.

  Ecto also merges the URL's query over the Repo's configuration. So a URL that sets `ssl`,
  `sslmode` or `channel_binding` is refused, and `DATABASE_TLS` and `DATABASE_CHANNEL_BINDING`
  decide how the governance plane signs in (D-240).
  """

  @example "ecto://USER:PASSWORD@HOST/DATABASE"

  # What the query must not set: Ecto would let it win over DATABASE_TLS and
  # DATABASE_CHANNEL_BINDING. `sslmode` is libpq's, which Postgrex ignores, so a URL with it would
  # look safer than it is.
  @refused_parameters ["ssl", "sslmode", "channel_binding"]

  @doc """
  The URL that `DATABASE_URL` in `env` (`System.get_env/0`'s map) gives, once Ecto can read it.
  Raises `ArgumentError`, naming the variable and not its value, when it is unset, empty, a URL
  Ecto cannot read, or a URL whose query sets TLS or channel binding.

      iex> Ehos.Repo.URL.from_env!(%{"DATABASE_URL" => "ecto://ehos:secret@db.example/ehos"})
      "ecto://ehos:secret@db.example/ehos"
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: String.t()
  def from_env!(env), do: url!(env["DATABASE_URL"])

  defp url!(url) when url in [nil, ""],
    do: raise(ArgumentError, "DATABASE_URL is missing. Set it as #{@example}.")

  defp url!(url) when is_binary(url) do
    if not readable?(url),
      do:
        raise(
          ArgumentError,
          "DATABASE_URL is not a URL that Ecto can read. Set it as #{@example}, and " <>
            "percent-encode each character of the password that is not a letter or a digit."
        )

    if parameter = refused_parameter(url),
      do:
        raise(
          ArgumentError,
          "DATABASE_URL sets #{parameter} in its query, which would override DATABASE_TLS and " <>
            "DATABASE_CHANNEL_BINDING. Remove it from the URL."
        )

    url
  end

  # Ecto read the URL, so its query decodes; the name is one of ours, never the URL's text.
  defp refused_parameter(url) do
    query = URI.parse(url).query || ""
    names = query |> URI.query_decoder() |> Enum.map(&elem(&1, 0))
    Enum.find(@refused_parameters, &(&1 in names))
  end

  # Ecto's refusal holds the URL, so it is answered by whether there was one, never raised again.
  # parse_url/1 is what Ecto.Repo.Supervisor.init_config/4 calls at the Repo's start; its module
  # is private to Ecto, and Ecto has no public parser, so check it again on each Ecto upgrade.
  defp readable?(url) do
    is_list(Ecto.Repo.Supervisor.parse_url(url))
  rescue
    Ecto.InvalidURLError -> false
  end
end
