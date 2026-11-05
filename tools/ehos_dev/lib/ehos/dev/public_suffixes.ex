defmodule Ehos.Dev.PublicSuffixes do
  @moduledoc """
  The chart's copy of the Public Suffix List (D-155, #1250): its rules, each as an A-label, one per
  line, in `deploy/charts/ehos/files/public-suffixes.txt`, which the chart reads to refuse a value
  of `environments.domains.allowed` that is a public suffix. Helm has no such list of its own, and
  the chart must refuse one whoever installs it.

  The rules of both the list's sections are kept: a private one, such as `github.io`, is as much a
  name no company owns as `co.uk` is. `mix ehos.chart.public_suffixes` writes the file again from
  the list published at `url/0`.
  """

  @url "https://publicsuffix.org/list/public_suffix_list.dat"
  @file_path "deploy/charts/ehos/files/public-suffixes.txt"

  @doc "Where the list is published."
  @spec url() :: String.t()
  def url, do: @url

  @doc "Where the chart's copy is, from eh-os's root."
  @spec file_path() :: String.t()
  def file_path, do: @file_path

  @doc """
  Writes the chart's copy again from the list: `{:ok, path}` with the path written, or `{:error,
  message}` when the list cannot be read.

  ## Options

    * `:from` — a file holding the list, read in place of the published one.
    * `:root` — the directory the file's path is under. Defaults to eh-os's root.
    * `:today` — the date the header names. Defaults to today's, in UTC.
    * `:req_options` — `Req.Test`'s `plug:`, the one option taken from it.
  """
  @spec update(keyword()) :: {:ok, Path.t()} | {:error, String.t()}
  def update(opts \\ []) do
    with {:ok, text} <- list(opts[:from], opts) do
      root = Keyword.get_lazy(opts, :root, &Ehos.Dev.root/0)
      {:ok, written(root, file(text, Keyword.get_lazy(opts, :today, &Date.utc_today/0)))}
    end
  end

  # The file is written at a fixed path under eh-os's root, or a test's directory, never a path
  # from input; this runs only in `mix ehos.chart.public_suffixes`.
  # sobelow_skip ["Traversal.FileModule"]
  defp written(root, contents) do
    path = Path.join(root, @file_path)
    File.write!(path, contents)
    path
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp list(from, _opts) when is_binary(from) do
    case File.read(from) do
      {:ok, text} -> {:ok, text}
      {:error, reason} -> {:error, "#{from} could not be read: #{:file.format_error(reason)}"}
    end
  end

  defp list(nil, opts) do
    {:ok, _apps} = Application.ensure_all_started(:req)
    request = [url: @url, retry: :transient, receive_timeout: 60_000]

    # A test's plug alone: no caller lifts the request's bounds.
    plug = opts |> Keyword.get(:req_options, []) |> Keyword.take([:plug])

    case Req.get(request ++ plug) do
      {:ok, %Req.Response{status: 200, body: text}} when is_binary(text) ->
        {:ok, text}

      {:ok, %Req.Response{status: status}} ->
        {:error, "#{@url} answered #{status}"}

      {:error, exception} ->
        {:error, "#{@url} could not be reached: #{Exception.message(exception)}"}
    end
  end

  @doc """
  The chart's file from the list's text, as published on `date`: a header, then each rule, its
  labels in their A-label form, in the list's order. A wildcard's `*` and an exception's `!` stay.

      iex> Ehos.Dev.PublicSuffixes.file("// a comment\\nco.uk\\n\\n*.ck\\n!www.ck\\n公司.cn\\n", ~D[2026-11-05])
      ...> |> String.split("\\n") |> Enum.drop(4)
      ["co.uk", "*.ck", "!www.ck", "xn--55qx5d.cn", ""]
  """
  @spec file(String.t(), Date.t()) :: String.t()
  def file(text, date) do
    header = """
    # The Public Suffix List's rules, each as an A-label (D-155, #1250). Written by
    # `mix ehos.chart.public_suffixes` from #{@url}
    # on #{Date.to_iso8601(date)}; not edited by hand. The chart refuses a value of
    # environments.domains.allowed that is one of these names.
    """

    header <> Enum.map_join(rules(text), &(&1 <> "\n"))
  end

  @doc """
  The rules of the list's text, each as an A-label: comments and blank lines left out, and only
  each line's first word read, as the list's format says.
  """
  @spec rules(String.t()) :: [String.t()]
  def rules(text) do
    for line <- String.split(text, "\n"),
        rule = line |> String.split(~r/\s/, parts: 2) |> hd(),
        rule != "" and not String.starts_with?(rule, "//"),
        do: a_label(rule)
  end

  defp a_label("!" <> rule), do: "!" <> a_label(rule)

  defp a_label(rule) do
    rule
    |> String.split(".")
    |> Enum.map_join(".", &label/1)
  end

  defp label("*"), do: "*"

  defp label(label) do
    if label =~ ~r/\A[a-z0-9-]+\z/,
      do: label,
      else: label |> String.to_charlist() |> :idna.encode() |> List.to_string()
  end
end
