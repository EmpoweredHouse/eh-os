defmodule Ehos.Mcp.Tools do
  # Out of the reference: phantom_mcp's router writes docs into this module whose examples ExDoc
  # cannot read, and the module answers MCP clients, not callers in eh-os.
  @moduledoc false

  # The tools the `mcp` role shows an assistant under the read scope (D-214): `find`, `describe`,
  # `query` and `explain`, each in the one environment the assistant connected to (D-215), with no
  # argument that names another.
  #
  # `Ehos.Mcp.Endpoint` has checked the assistant token before a request reaches here, and puts the
  # token, with the role's options, in the session's assigns (`connect/2`). `find`, `describe` and
  # `explain` read the person's view from the cache; `query` reads it from EHOS again, so it refuses a
  # capability that a deployment hid a moment ago, even while the role holds a credential that
  # carries it. The application's engine decides every call the role sends.

  use Phantom.Router,
    name: "EHOS",
    vsn: "1",
    # Read only when a call carries something over to the next, which no read tool does.
    secret_key_base: {Ehos.Mcp, :request_state_key, []},
    request_state_salt: "ehos mcp request_state v1",
    instructions: """
    These tools reach the company's applications in one environment, as the person who signed in.
    Use find to search what the applications open to you, describe before you call a capability,
    and query to run a query. explain gives a process's or a contract's description.
    """

  require Phantom.Tool, as: Tool

  alias Ehos.Mcp.{Access, Applications, Catalogue}

  # What the model reads of one answer.
  @max_answer 65_536
  @cut " … (cut: the answer is larger than the role shows)"

  @impl true
  def connect(session, %Plug.Conn{private: %{ehos_mcp: assigns}}),
    do: {:ok, Phantom.Session.assign(session, assigns)}

  def connect(_session, _conn), do: {:error, "not reached through the role's endpoint"}

  @description """
  Search the capabilities and processes the applications here open to you, by words in their names,
  labels and descriptions. Without words, it lists them all, up to 50.
  """
  tool(:find,
    input_schema: %{
      type: "object",
      properties: %{text: %{type: "string", description: "Words to search for."}},
      additionalProperties: false
    },
    read_only: true
  )

  @description """
  Describe one capability: what it does, its input schema, guidance for you, and whether the person
  confirms it before it is sent.
  """
  tool(:describe,
    input_schema: %{
      type: "object",
      required: ["application", "capability"],
      properties: %{
        application: %{type: "string", description: "The application, as find names it."},
        capability: %{type: "string", description: "The capability, as find names it."}
      },
      additionalProperties: false
    },
    read_only: true
  )

  @description """
  Run a query of an application with its arguments, as describe gives its input schema.
  """
  tool(:query,
    input_schema: %{
      type: "object",
      required: ["application", "capability"],
      properties: %{
        application: %{type: "string", description: "The application, as find names it."},
        capability: %{type: "string", description: "The query, as find names it."},
        arguments: %{type: "object", description: "The query's input."}
      },
      additionalProperties: false
    },
    read_only: true
  )

  @description """
  Explain a process or a contract of an application: its description for its process owner.
  """
  tool(:explain,
    input_schema: %{
      type: "object",
      required: ["application", "id"],
      properties: %{
        application: %{type: "string", description: "The application, as find names it."},
        id: %{type: "string", description: "The process or the contract, as find names it."}
      },
      additionalProperties: false
    },
    read_only: true
  )

  @typedoc "What a tool answers phantom_mcp: its result, and the session unchanged."
  @type reply :: {:reply, map(), Phantom.Session.t()}

  @doc false
  @spec find(map(), Phantom.Session.t()) :: reply()
  def find(arguments, session) do
    answer(session, fn view -> {:ok, Catalogue.find(view, arguments["text"])} end)
  end

  @doc false
  @spec describe(map(), Phantom.Session.t()) :: reply()
  def describe(%{"application" => application, "capability" => capability}, session) do
    answer(session, &Catalogue.describe(&1, application, capability))
  end

  @doc false
  @spec explain(map(), Phantom.Session.t()) :: reply()
  def explain(%{"application" => application, "id" => id}, session) do
    answer(session, &Catalogue.explain(&1, application, id))
  end

  @doc false
  @spec query(map(), Phantom.Session.t()) :: reply()
  def query(%{"application" => application, "capability" => capability} = arguments, session) do
    %{token: token, opts: opts} = session.assigns
    given = Map.get(arguments, "arguments") || %{}

    reply =
      with {:ok, view} <- read(token, opts, fresh: true),
           {:ok, call} <- Catalogue.query(view, application, capability, given),
           {:ok, credential} <- credential(token, call.address, opts) do
        sent(
          Applications.current().query(
            opts[:settings],
            call.address,
            call.capability,
            call.pairs,
            credential
          )
        )
      end

    {:reply, tool_reply(reply), session}
  end

  defp answer(session, fun) do
    %{token: token, opts: opts} = session.assigns
    {:reply, tool_reply(with({:ok, view} <- read(token, opts, []), do: fun.(view))), session}
  end

  defp read(token, opts, read) do
    case Access.view(token, opts, read) do
      {:ok, view} ->
        {:ok, view}

      {:error, :unavailable} ->
        {:error, "EHOS does not answer. Try again in a minute."}

      {:error, _refused} ->
        {:error, "Your sign-in no longer reaches this environment. Sign in again."}
    end
  end

  defp credential(token, address, opts) do
    case Access.credential(token, address, opts) do
      {:ok, credential} -> {:ok, credential}
      {:error, :unavailable} -> {:error, "EHOS does not answer. Try again in a minute."}
      {:error, _refused} -> {:error, "EHOS gives you no credential to this application now."}
    end
  end

  defp sent({:ok, status, answer}) when status in 200..299, do: {:ok, answer}

  defp sent({:ok, status, answer}),
    do: {:error, "The application refused the query (#{status}): " <> encoded(answer)}

  defp sent({:error, :unavailable}),
    do: {:error, "The application does not answer, or its answer is too large."}

  defp tool_reply({:ok, answer}), do: Tool.text(encoded(answer))
  defp tool_reply({:error, message}), do: Tool.error(message)

  defp encoded(answer) do
    text = Jason.encode!(answer)

    if byte_size(text) > @max_answer,
      do: whole_characters(binary_part(text, 0, @max_answer)) <> @cut,
      else: text
  end

  # A cut by bytes can end inside a character of up to 4 bytes: drop what is left of it.
  defp whole_characters(text) do
    if String.valid?(text),
      do: text,
      else: whole_characters(binary_part(text, 0, byte_size(text) - 1))
  end
end
