defmodule Ehos.SignIn.KnownAssistants do
  @moduledoc """
  The AI assistants EHOS knows (D-219): for each, the name an administrator lists it by, the name a
  person knows it by, the URL of its Client ID Metadata Document, that URL's host, and whether it
  is a program on the person's computer.

  An installation still lists each one it allows (D-214); knowing one only spares the
  administrator its URL. The chart's default `governance.assistants.clientHosts` is `hosts/0`, which
  a test holds to the chart. An entry is added only after its document was fetched and checked:
  ChatGPT's names `private_key_jwt`, which `Ehos.SignIn.AssistantClients.check/3` accepts only once
  a listed client may prove itself with a key (D-219, its next step); until then, a sign-in from it
  is refused.
  """

  @typedoc "A known assistant."
  @type t :: %{
          name: String.t(),
          title: String.t(),
          url: String.t(),
          host: String.t(),
          on_computer: boolean()
        }

  # Each document was fetched on 7 December 2026: claude.ai's and Claude Code's passed the check
  # (Claude Code's keeping only `http://127.0.0.1/callback`, D-217); ChatGPT's names
  # `private_key_jwt`, which D-219's next step lets a listed client use.
  @assistants [
    %{
      name: "claude",
      title: "claude.ai",
      url: "https://claude.ai/oauth/mcp-oauth-client-metadata",
      host: "claude.ai",
      on_computer: false
    },
    %{
      name: "claude-code",
      title: "Claude Code",
      url: "https://claude.ai/oauth/claude-code-client-metadata",
      host: "claude.ai",
      on_computer: true
    },
    %{
      name: "chatgpt",
      title: "ChatGPT",
      url: "https://chatgpt.com/oauth/client.json",
      host: "chatgpt.com",
      on_computer: false
    }
  ]

  @doc """
  Every known assistant, in the order the console shows them.

      iex> Enum.map(Ehos.SignIn.KnownAssistants.all(), & &1.name)
      ["claude", "claude-code", "chatgpt"]
  """
  @spec all() :: [t()]
  def all, do: @assistants

  @doc """
  The known assistant named `name`, or `:error`.

      iex> {:ok, assistant} = Ehos.SignIn.KnownAssistants.fetch("claude-code")
      iex> {assistant.url, assistant.on_computer}
      {"https://claude.ai/oauth/claude-code-client-metadata", true}
      iex> Ehos.SignIn.KnownAssistants.fetch("Claude")
      :error
  """
  @spec fetch(term()) :: {:ok, t()} | :error
  def fetch(name) do
    case Enum.find(@assistants, &(&1.name == name)) do
      nil -> :error
      assistant -> {:ok, assistant}
    end
  end

  @doc """
  The known assistant whose document is at `url`, or `nil`.

      iex> Ehos.SignIn.KnownAssistants.by_url("https://chatgpt.com/oauth/client.json").name
      "chatgpt"
      iex> Ehos.SignIn.KnownAssistants.by_url("https://assistant.example/client.json")
      nil
  """
  @spec by_url(String.t()) :: t() | nil
  def by_url(url), do: Enum.find(@assistants, &(&1.url == url))

  @doc """
  The hosts of the known assistants, each once: the chart's default
  `governance.assistants.clientHosts`.

      iex> Ehos.SignIn.KnownAssistants.hosts()
      ["claude.ai", "chatgpt.com"]
  """
  @spec hosts() :: [String.t()]
  def hosts, do: @assistants |> Enum.map(& &1.host) |> Enum.uniq()
end
