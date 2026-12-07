defmodule Ehos.SignIn.AssistantConnections do
  @moduledoc """
  What a person needs to connect an AI assistant to EHOS (D-214, D-215): whether the installation
  runs the MCP server, the MCP server's address of each environment they reach, and the AI
  assistants an administrator listed, which they may sign in from. Their **AI assistants** page and
  EHOS's API show it; it needs no capability, since it is about the person themselves (D-82).

  The addresses are production's, at the MCP server's root, always; every environment for a person
  who may read them all (`Ehos.Environments.readable/2`: a platform capability at any scope, as
  the Environments page asks); and otherwise each environment one of the person's own role bindings
  in force reaches: one in that environment, or one for a whole application, in each environment of
  that application (`Ehos.Environments.of_application?/2`). So a person who holds only
  `ehos.member` learns no environment's name that no role binding of theirs names. An agent's role
  bindings do not count: an assistant signs in as the person.
  """

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding
  alias Ehos.Credentials
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.RoleBindings
  alias Ehos.SignIn.{AssistantClients, KnownAssistants, Settings}

  @production "production"

  @typedoc "The MCP server's address of one environment."
  @type address :: %{environment: String.t(), address: String.t()}

  @typedoc """
  A listed AI assistant: `name` is its name in `Ehos.SignIn.KnownAssistants`, or `nil` for one EHOS
  does not know, whose `title` is then the host of its URL.
  """
  @type assistant :: %{
          name: String.t() | nil,
          title: String.t(),
          url: String.t(),
          on_computer: boolean()
        }

  @type t :: %{mcp_server: boolean(), addresses: [address()], assistants: [assistant()]}

  @doc """
  What `scope`'s person needs to connect an AI assistant: production's address first, then the
  other environments they reach by name, and the listed assistants by URL.
  """
  @spec for_person(Scope.t()) :: t()
  def for_person(%Scope{person: %Person{}} = scope) do
    %{
      mcp_server: Settings.current().mcp_server?(),
      addresses: addresses(scope),
      assistants: Enum.map(AssistantClients.listed_clients(), &assistant/1)
    }
  end

  defp addresses(%Scope{person: person} = scope) do
    # D-203: a role binding past its end gives nothing, though the expirer has not removed it yet.
    bindings =
      for %{binding: %RoleBinding{principal_id: principal_id} = binding, gone?: false} <-
            RoleBindings.list_own_bindings(scope),
          principal_id == person.id,
          not Authority.ended?(binding.expires_at),
          do: binding

    readable = MapSet.new(Environments.list_readable(scope), & &1.id)

    reached =
      for environment <- Environments.list_environments(),
          environment.id in readable or Enum.any?(bindings, &reaches?(&1, environment)),
          do: %{
            environment: environment.name,
            address: Credentials.assistant_address(environment)
          }

    root = %{environment: @production, address: Credentials.assistant_root()}
    Enum.uniq_by([root | reached], & &1.address)
  end

  # One at the platform reaches what `readable/2` gives, or nothing.
  defp reaches?(%RoleBinding{environment_id: nil, application_id: nil}, _environment), do: false

  defp reaches?(%RoleBinding{environment_id: nil, application_id: application_id}, environment),
    do: Environments.of_application?(environment, application_id)

  defp reaches?(%RoleBinding{environment_id: environment_id}, %Environment{id: id}),
    do: environment_id == id

  defp assistant(%{url: url, on_computer: on_computer}) do
    case KnownAssistants.by_url(url) do
      nil -> %{name: nil, title: URI.parse(url).host, url: url, on_computer: on_computer}
      known -> %{name: known.name, title: known.title, url: url, on_computer: on_computer}
    end
  end
end
