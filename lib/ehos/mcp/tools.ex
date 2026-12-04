defmodule Ehos.Mcp.Tools do
  # Out of the reference: phantom_mcp's router writes docs into this module whose examples ExDoc
  # cannot read, and the module answers MCP clients, not callers in eh-os.
  @moduledoc false

  # The tools the `mcp` role shows an assistant (D-214): `find`, `describe`, `query` and `explain`
  # under the read scope, and `command` under the write scope too, each in the one environment the
  # assistant connected to (D-215), with no argument that names another. `Ehos.Mcp.Router` adds the
  # person's featured tools, each run as `query` or `command`.
  #
  # `Ehos.Mcp.Endpoint` has checked the assistant token before a request reaches here, and puts the
  # token, its claims and the role's options in the session's assigns (`connect/2`). `find`,
  # `describe` and `explain` read the person's view from the cache; `query` and `command` read it
  # from EHOS again, so they refuse a capability that a deployment hid a moment ago, even while the
  # role holds a credential that carries it. The application's engine decides every call the role
  # sends.
  #
  # A command or a recording the application marks for confirmation first answers `input_required`
  # (MCP 2026-07-28's multi round-trip requests): the assistant asks the person, and calls again with
  # the answer and the `requestState` this sent, which carries the call itself, encrypted, bound to
  # the person, the client and the address. Only an accepted answer sends it.

  use Phantom.Router,
    name: "EHOS",
    vsn: "1",
    # Read only when a call carries something over to the next: a command the person confirms.
    secret_key_base: {Ehos.Mcp, :request_state_key, []},
    request_state_salt: "ehos mcp request_state v1",
    instructions: """
    These tools reach the company's applications in one environment, as the person who signed in.
    Use find to search what the applications open to you, describe before you call a capability,
    and query to run a query. explain gives a process's or a contract's description. With the
    person's consent to write, command issues a command or enters a recording.
    """

  require Phantom.Tool, as: Tool

  alias Ehos.Mcp.{Access, Applications, Catalogue, Rate}
  alias Phantom.Session

  # What the model reads of one answer.
  @max_answer 65_536
  @cut " … (cut: the answer is larger than the role shows)"
  @write "ehos.mcp.write"
  @read_tools ["describe", "explain", "find", "query"]
  # How long the person has to confirm a command before the call must be made again.
  @confirm_within :timer.minutes(10)
  # What the person reads of a command's arguments when asked to confirm it.
  @max_shown 2_000

  @impl true
  def connect(session, %Plug.Conn{private: %{ehos_mcp: %{claims: claims} = assigns}}) do
    # A confirmation's state is good only for the person, the client and the address it was made for.
    principal = {claims["sub"], claims["client_id"], assigns.address}

    {:ok,
     session
     |> Session.assign(Map.put(assigns, :request_state_principal, principal))
     |> Session.allow_tools(allowed(claims))}
  end

  def connect(_session, _conn), do: {:error, "not reached through the role's endpoint"}

  defp allowed(%{"scope" => scope}) when is_binary(scope) do
    if @write in String.split(scope, " ", trim: true),
      do: ["command" | @read_tools],
      else: @read_tools
  end

  defp allowed(_claims), do: @read_tools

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

  @description """
  Issue a command or enter a recording of an application, with its arguments as describe gives its
  input schema. A command that creates something takes an idempotency_key: send the same key again
  when you send the same command again. Some ask the person to confirm them first.
  """
  tool(:command,
    input_schema: %{
      type: "object",
      required: ["application", "capability"],
      properties: %{
        application: %{type: "string", description: "The application, as find names it."},
        capability: %{type: "string", description: "The command or recording, as find names it."},
        arguments: %{type: "object", description: "The command's or the recording's input."},
        idempotency_key: %{
          type: "string",
          description: "A key of your own for this command, the same in each retry.",
          minLength: 1,
          maxLength: 255
        }
      },
      additionalProperties: false
    },
    read_only: false,
    destructive: true
  )

  @typedoc "What a tool answers phantom_mcp: its result, and the session unchanged."
  @type reply :: {:reply, map(), Session.t()}

  @doc false
  @spec find(map(), Session.t()) :: reply()
  def find(arguments, session) do
    answer(session, fn view -> {:ok, Catalogue.find(view, arguments["text"])} end)
  end

  @doc false
  @spec describe(map(), Session.t()) :: reply()
  def describe(%{"application" => application, "capability" => capability}, session) do
    answer(session, &Catalogue.describe(&1, application, capability))
  end

  @doc false
  @spec explain(map(), Session.t()) :: reply()
  def explain(%{"application" => application, "id" => id}, session) do
    answer(session, &Catalogue.explain(&1, application, id))
  end

  @doc false
  @spec query(map(), Session.t()) :: reply()
  def query(%{"application" => application, "capability" => capability} = arguments, session) do
    %{token: token, opts: opts} = session.assigns
    given = Map.get(arguments, "arguments") || %{}

    reply =
      with {:ok, view} <- read(token, opts, fresh: true),
           {:ok, call} <- Catalogue.query(view, application, capability, given),
           {:ok, credential} <- credential(token, call.address, opts) do
        sent(
          "query",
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

  @doc false
  @spec command(map(), Session.t()) :: reply() | {:noreply, Session.t()}
  def command(answer, %Session{state: %{call: call, asked_at: asked_at}} = session) do
    %{token: token, opts: opts} = session.assigns

    reply =
      with :ok <- confirmed(answer, call, asked_at),
           {:ok, view} <- read(token, opts, fresh: true),
           {:ok, checked} <-
             Catalogue.command(view, call.application, call.capability, call.input, call.key),
           do: issued(checked, session)

    {:reply, tool_reply(reply), session}
  end

  def command(%{"application" => application, "capability" => capability} = arguments, session) do
    %{token: token, opts: opts} = session.assigns
    given = Map.get(arguments, "arguments") || %{}

    checked =
      with {:ok, view} <- read(token, opts, fresh: true),
           {:ok, call} <-
             Catalogue.command(view, application, capability, given, arguments["idempotency_key"]),
           do: {:ok, view, call}

    proceed(checked, session)
  end

  defp proceed({:error, message}, session), do: {:reply, Tool.error(message), session}

  defp proceed({:ok, _view, %{confirm: false} = call}, session),
    do: {:reply, tool_reply(issued(call, session)), session}

  defp proceed({:ok, view, %{confirm: true} = call}, session) do
    question = question(view["environment"], call)

    if Session.elicitation_supported?(session, question) do
      state = %{
        call: Map.take(call, [:application, :capability, :kind, :input, :key, :label]),
        asked_at: System.os_time(:millisecond)
      }

      {:noreply, Session.elicit(session, question, state: state)}
    else
      {:reply,
       Tool.error(
         ~s("#{call.label}" needs a confirmation from the person, and this client cannot ask for one. ) <>
           "EHOS sent nothing."
       ), session}
    end
  end

  defp question(environment, call) do
    Phantom.Elicit.build(%{
      message:
        ~s(Send the #{noun(call.kind)} "#{call.label}" \(#{call.capability}\) ) <>
          "to #{call.application} in #{environment}?\n" <>
          shown(call.input),
      requested_schema: [
        %{
          type: :boolean,
          name: "confirmed",
          required: true,
          title: "Send it",
          description: "Select it to send the call. The application gets nothing before you do.",
          default: false
        }
      ]
    })
  end

  defp shown(input) do
    text = Jason.encode!(input, pretty: true)

    if byte_size(text) > @max_shown,
      do: whole_characters(binary_part(text, 0, @max_shown)) <> " …",
      else: text
  end

  # phantom_mcp merges the person's answer into the call's arguments: the form's content when they
  # accepted, the answer itself when they declined or cancelled.
  defp confirmed(answer, call, asked_at) do
    cond do
      System.os_time(:millisecond) - asked_at > @confirm_within ->
        {:error,
         ~s(The person confirmed "#{call.label}" more than 10 minutes after the question. ) <>
           "EHOS sent nothing. Call the command again."}

      answer["confirmed"] == true and answer["action"] in [nil, "accept"] ->
        :ok

      true ->
        {:error, ~s(The person did not confirm "#{call.label}". EHOS sent nothing.)}
    end
  end

  # D-214: a command or a recording counts against the rate's second limit only when it is sent,
  # not when it only asks the person, and before the exchange.
  defp issued(call, session) do
    %{token: token, opts: opts, claims: claims, rate: rate} = session.assigns

    with :ok <- Rate.command(rate, claims),
         {:ok, credential} <- credential(token, call.address, opts) do
      sent(
        noun(call.kind),
        Applications.current().command(
          opts[:settings],
          call.address,
          call.kind,
          call.capability,
          call.input,
          call.key,
          credential
        )
      )
    end
  end

  defp noun(:command), do: "command"
  defp noun(:record), do: "recording"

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

  defp sent(_noun, {:ok, status, answer}) when status in 200..299, do: {:ok, answer}

  defp sent(noun, {:ok, status, answer}),
    do: {:error, "The application refused the #{noun} (#{status}): " <> encoded(answer)}

  defp sent(_noun, {:error, :unavailable}),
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
