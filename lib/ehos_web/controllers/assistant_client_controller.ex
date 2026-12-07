defmodule EhosWeb.AssistantClientController do
  @moduledoc """
  The AI assistants' clients the installation lists, through EHOS's API (D-214): the list, a new
  URL and a removal, from the functions the console's page calls (`Ehos.SignIn.AssistantClients`).
  A refusal answers `{"error", "message"}`, with the console's sentence
  (`EhosWeb.AssistantClientsLive.refusal/1`).

  A listed client is `id`; `url`, the URL of its Client ID Metadata Document, which is its
  `client_id`; `on_computer`, whether it is a program on the person's computer; `listed_by` and
  `listed_at`, ISO 8601.

  A known assistant (D-219) is `name`, which `POST` takes as `known`; `title`; `url`; `on_computer`;
  `host_named`, whether the chart names its host; and `listed`.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.SignIn.AssistantClients
  alias EhosWeb.AssistantClientsLive

  @doc "`GET /api/v1/assistant-clients`: the listed clients, by URL, and the known assistants."
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    case AssistantClients.list(conn.assigns.current_scope) do
      {:ok, clients} ->
        json(conn, %{
          assistant_clients: Enum.map(clients, &client/1),
          known_assistants: Enum.map(AssistantClients.known(clients), &known/1)
        })

      {:error, reason} ->
        refused(conn, reason)
    end
  end

  @doc """
  `POST /api/v1/assistant-clients`: lists a URL, `{"url", "on_computer"}`, or a known assistant,
  `{"known"}`; `201` with the client.
  """
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    case AssistantClients.add(conn.assigns.current_scope, asked(params)) do
      {:ok, client} -> conn |> put_status(:created) |> json(client(client))
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc """
  `DELETE /api/v1/assistant-clients/:id`: removes a listed client and ends its sign-ins; the
  client as it was.
  """
  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"id" => id}) do
    case AssistantClients.remove(conn.assigns.current_scope, id) do
      {:ok, client} -> json(conn, client(client))
      {:error, reason} -> refused(conn, reason)
    end
  end

  defp refused(conn, reason),
    do: refuse(conn, status(reason), reason, AssistantClientsLive.refusal(reason))

  defp status(:forbidden), do: :forbidden
  defp status(:not_found), do: :not_found

  defp status(reason) when reason in [:taken, :listed_as_web_client, :listed_on_computer],
    do: :conflict

  defp status(_reason), do: :unprocessable_entity

  defp asked(%{"known" => name}), do: %{"known" => name}
  defp asked(params), do: Map.take(params, ["url", "on_computer"])

  defp known(assistant),
    do: Map.take(assistant, [:name, :title, :url, :on_computer, :host_named, :listed])

  defp client(client) do
    %{
      id: client.id,
      url: client.url,
      on_computer: client.on_computer,
      listed_by: client.listed_by,
      listed_at: client.listed_at
    }
  end
end
