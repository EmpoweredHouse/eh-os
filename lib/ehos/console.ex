defmodule Ehos.Console do
  @moduledoc """
  What this installation of EHOS is called, and where its console answers: EHOS's public URL,
  which every credential names as its issuer (D-33, D-44), and what the installer said the
  installation is (D-90). Read by the parts of EHOS that tell a person about it, the console, the
  installation's page and every mail to a person, whatever their place in the order of the
  contexts: this context depends on none.
  """

  use Boundary, deps: []

  alias Ehos.Console.Settings

  @fields %{"name" => :name, "provider" => :provider, "region" => :region, "size" => :size}

  # What the chart may say of the installation, in code points: a name is a DNS label, the rest a
  # provider's own words, such as `eu-frankfurt-1` or `VM.Standard.A1.Flex, 4 OCPUs, 24 GB`.
  @max_field_length 100

  # What an installation made by hand says: nothing.
  @nothing_said %{name: nil, provider: nil, region: nil, size: nil}

  @typedoc "What the installer said the installation is, and the console's address."
  @type description :: %{
          name: String.t() | nil,
          provider: String.t() | nil,
          region: String.t() | nil,
          size: String.t() | nil,
          console: String.t()
        }

  @doc "EHOS's public URL: the console's address, and the issuer every credential names (D-33)."
  @spec url() :: String.t()
  def url, do: Settings.current().url()

  @doc """
  What the chart said the installation is (`EHOS_INSTALLATION`), with the console's address.
  Every field but the address may be missing: an installation made by hand says nothing.
  """
  @spec description() :: description()
  def description,
    do: Map.put(Settings.current().description(), :console, url())

  @doc """
  The name a person knows the installation by: the name the installer gave it, or its console's
  host when it was given none. The console, its tab and EHOS's messages show it, so a person with
  several installations can tell them apart.
  """
  @spec display_name() :: String.t()
  def display_name do
    case description() do
      %{name: name} when is_binary(name) -> name
      %{console: console} -> host(URI.parse(console), console)
    end
  end

  defp host(%URI{host: host}, _console) when is_binary(host), do: host
  defp host(_uri, console), do: console

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map): `description:` from `EHOS_INSTALLATION`, each field it leaves out
  `nil`, and nothing said when it is unset. Raises `ArgumentError` on a description `settings/1`
  refuses.

      iex> Ehos.Console.from_env!(%{})
      [description: %{name: nil, provider: nil, region: nil, size: nil}]
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: [description: Settings.said()]
  def from_env!(env), do: [description: description!(env)]

  defp description!(env) do
    case settings(env["EHOS_INSTALLATION"] || "{}") do
      {:ok, said} -> Map.merge(@nothing_said, said)
      {:error, message} -> raise ArgumentError, "EHOS_INSTALLATION: #{message}"
    end
  end

  @doc """
  The description the chart gives, `EHOS_INSTALLATION`: a JSON object whose fields `name`,
  `provider`, `region` and `size` are each missing or a line of text of at most
  #{@max_field_length} characters. Read when the governance plane starts, which refuses to start
  on anything else, as it does on a list of data resources it cannot read.
  """
  @spec settings(String.t()) :: {:ok, map()} | {:error, String.t()}
  def settings(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, object} when is_map(object) -> fields(object)
      _not_an_object -> {:error, "the installation's description is not a JSON object"}
    end
  end

  defp fields(object) do
    case Map.keys(object) -- Map.keys(@fields) do
      [] ->
        Enum.reduce_while(object, {:ok, %{}}, &field/2)

      unknown ->
        {:error,
         "the installation's description has fields EHOS does not know: " <>
           Enum.join(Enum.sort(unknown), ", ")}
    end
  end

  defp field({key, value}, {:ok, fields}) do
    if text?(value),
      do: {:cont, {:ok, Map.put(fields, Map.fetch!(@fields, key), value)}},
      else:
        {:halt,
         {:error,
          "the installation's #{key} is not a line of text of at most " <>
            "#{@max_field_length} characters"}}
  end

  defp text?(value) do
    is_binary(value) and value != "" and String.valid?(value) and
      String.length(value) <= @max_field_length and not String.match?(value, ~r/[\x00-\x1f\x7f]/)
  end
end
