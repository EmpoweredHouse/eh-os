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
  # the person, the client and the address. Only an accepted answer sends it, and only once on each
  # pod.
  #
  # The key a command reaches the engine with is made from the model's idempotency key, the person,
  # the application's address, the capability and the input: the engine compares a key with the
  # contract and the command type only, so the model's own key sent again with another input would
  # answer the first command's receipt for a command never applied (#2147).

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

  alias Ehos.Mcp.{Access, Applications, Catalogue, Checks, Rate}
  alias Phantom.Session

  # What the model reads of one answer.
  @max_answer 65_536
  @cut " … (cut: the answer is larger than the role shows)"
  @write "ehos.mcp.write"
  @read_tools ["describe", "explain", "find", "query"]
  # How long the person has to confirm a command before the call must be made again.
  @confirm_within :timer.minutes(10)
  # The most of a command's input the person reads when asked to confirm it: a larger one is not
  # asked, so the person never confirms what they were not shown.
  @max_shown 8_000

  # What a refused answer to a confirmation says: this answer reached no application, though an
  # earlier answer to the same question may have.
  @not_sent "EHOS did not send this answer. If it sent an earlier answer to the same question, " <>
              "check that the application did not take it before you call the command again."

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
  when you retry the command. To send the same input again on purpose, send a new key.
  Some ask the person to confirm them first.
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
          description:
            "A key of your own for this command, the same in each retry. A new key sends the same input again.",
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
    answer("find", arguments, session, fn view ->
      {:ok, Catalogue.find(view, arguments["text"])}
    end)
  end

  @doc false
  @spec describe(map(), Session.t()) :: reply()
  def describe(%{"application" => application, "capability" => capability} = arguments, session) do
    answer("describe", arguments, session, &Catalogue.describe(&1, application, capability))
  end

  @doc false
  @spec explain(map(), Session.t()) :: reply()
  def explain(%{"application" => application, "id" => id} = arguments, session) do
    answer("explain", arguments, session, &Catalogue.explain(&1, application, id))
  end

  @doc false
  @spec query(map(), Session.t()) :: reply()
  def query(%{"application" => application, "capability" => capability} = arguments, session) do
    %{token: token, opts: opts} = session.assigns
    given = Map.get(arguments, "arguments") || %{}

    reply =
      with :ok <- known("query", arguments),
           {:ok, view} <- read(token, opts, fresh: true),
           {:ok, call} <-
             Catalogue.query(view, application, capability, given, counted(session)),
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
  # phantom_mcp merges the person's answer into the arguments, so an answer's are not checked.
  def command(_arguments, %Session{state: %{call: call, asked_at: asked_at, id: id}} = session) do
    %{token: token, opts: opts} = session.assigns

    reply =
      with :ok <- confirmed(session.request, call, asked_at),
           {:ok, view} <- read(token, opts, fresh: true),
           {:ok, checked} <-
             view
             |> Catalogue.command(
               call.application,
               call.capability,
               call.input,
               call.key,
               counted(session)
             )
             |> unsent_when_busy(),
           :ok <- same_kind(checked, call),
           do: issued(checked, session, id)

    {:reply, tool_reply(reply), session}
  end

  def command(
        %{"application" => application, "capability" => capability} = arguments,
        session
      ) do
    %{token: token, opts: opts} = session.assigns
    given = Map.get(arguments, "arguments") || %{}

    checked =
      with :ok <- known("command", arguments),
           {:ok, view} <- read(token, opts, fresh: true),
           {:ok, call} <-
             Catalogue.command(
               view,
               application,
               capability,
               given,
               arguments["idempotency_key"],
               counted(session)
             ),
           do: {:ok, view, %{call | key: bound_key(call, call.key, session)}}

    proceed(checked, session)
  end

  defp known(tool, arguments), do: only_taken(tool, arguments, taken(tool))

  # The checks of the arguments against an application's schema are counted for the person, in
  # every client (#2392).
  defp counted(session) do
    %{opts: opts, claims: %{"sub" => person}} = session.assigns
    [counted: {Keyword.fetch!(opts, :checks), person}]
  end

  # A confirmed command refused for the person's checks running is not sent, and the model can
  # send the same answer again.
  defp unsent_when_busy({:error, message}) do
    if message == Checks.refusal(),
      do: {:error, message <> " " <> @not_sent},
      else: {:error, message}
  end

  defp unsent_when_busy(checked), do: checked

  @doc """
  `:ok` when every name in `arguments` is in `taken`, else the message the model reads, which names
  `tool`, the names it takes and the others, in order. A tool's input schema says
  `additionalProperties: false`, which phantom_mcp does not check: each tool of the role, built-in
  or featured (`Ehos.Mcp.Router`), checks it here.
  """
  @spec only_taken(String.t(), map(), [String.t()]) :: :ok | {:error, String.t()}
  def only_taken(tool, arguments, taken) do
    case Map.keys(arguments) -- taken do
      [] ->
        :ok

      unknown ->
        {:error,
         "#{tool} takes only #{listed(Enum.sort(taken))}, not #{Enum.join(Enum.sort(unknown), ", ")}."}
    end
  end

  defp taken(tool) do
    %{input_schema: schema} = Enum.find(__phantom__(:info).tools, &(&1.name == tool))
    schema.properties |> Map.keys() |> Enum.map(&to_string/1)
  end

  defp listed([one]), do: one
  defp listed(names), do: Enum.join(Enum.drop(names, -1), ", ") <> " and " <> List.last(names)

  # The key the engine gets: the model's, or none, bound to the person, the application, the
  # capability and the input, so that a key is never the same for two inputs or two people. A call
  # with neither a key of the model's nor a confirmation sends none.
  defp bound_key(%{confirm: false}, nil, _session), do: nil

  defp bound_key(call, key, session) do
    %{claims: %{"sub" => person}} = session.assigns

    bound =
      [
        "ehos mcp idempotency key v1",
        person,
        call.address,
        call.capability,
        key,
        canonical(call.input)
      ]
      |> Jason.encode!()

    "mcp-" <> Base.url_encode64(:crypto.hash(:sha256, bound), padding: false)
  end

  # The input with each object's members in order of name, so that one input is always encoded the
  # same way. An object stays apart from any array: it is the only object left.
  defp canonical(map) when is_map(map),
    do: %{"o" => map |> Enum.sort() |> Enum.map(fn {name, value} -> [name, canonical(value)] end)}

  defp canonical(list) when is_list(list), do: Enum.map(list, &canonical/1)
  defp canonical(value), do: value

  # The person confirmed a command or a recording: an application that changed the capability's
  # kind since then gets neither.
  defp same_kind(%{kind: kind}, %{kind: kind}), do: :ok

  defp same_kind(checked, call) do
    {:error,
     ~s(#{call.capability} is a #{noun(checked.kind)} now, and the person confirmed a #{noun(call.kind)}. ) <>
       @not_sent}
  end

  defp proceed({:error, message}, session), do: {:reply, Tool.error(message), session}

  defp proceed({:ok, _view, %{confirm: false} = call}, session),
    do: {:reply, tool_reply(issued(call, session, nil)), session}

  defp proceed({:ok, view, %{confirm: true} = call}, session) do
    # Escaping only lengthens the text, so input already too large to show is not escaped.
    encoded = Jason.encode!(call.input, pretty: true)
    shown = if byte_size(encoded) > @max_shown, do: encoded, else: visible(encoded)
    question = question(view["environment"], call, shown)

    cond do
      byte_size(shown) > @max_shown ->
        {:reply,
         Tool.error(
           ~s(The input of "#{call.label}" is too large to show the person for a confirmation. ) <>
             "EHOS sent nothing."
         ), session}

      Session.elicitation_supported?(session, question) ->
        {:noreply, Session.elicit(session, question, state: asked(call))}

      true ->
        {:reply,
         Tool.error(
           ~s("#{call.label}" needs a confirmation from the person, and this client cannot ask for one. ) <>
             "EHOS sent nothing."
         ), session}
    end
  end

  # The call the person confirms, as the state the client sends back with their answer, with an
  # id that marks the answer sent. Its key is already bound: one without the model's key is made
  # from the call alone, so that the engine takes it once however often the person is asked (#2146).
  defp asked(call) do
    %{
      call: Map.take(call, [:application, :capability, :kind, :input, :label, :key]),
      asked_at: now(),
      id: Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)
    }
  end

  defp now, do: DateTime.to_unix(Ehos.Clock.current().utc_now(), :millisecond)

  defp question(environment, call, shown) do
    Phantom.Elicit.build(%{
      message:
        ~s(Send the #{noun(call.kind)} "#{call.label}" \(#{call.capability}\) ) <>
          "to #{call.application} in #{environment}?\n" <> shown,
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

  # A character the person may not see (D-220: a direction override, a variation selector, a
  # Hangul filler) shown as its code, so that the person confirms the value the application gets,
  # not one that only looks like it. One past U+FFFF is a surrogate pair, as JSON writes it: five
  # digits after \u would read as four and a character.
  # It reads the JSON, not the values, so U+FE0F after a quote or an escape, which starts a value
  # or follows a line feed there, is shown too: an emoji drawn with it follows a character past
  # ASCII, as JSON's own characters never are.
  defp visible(text) do
    text
    |> Ehos.Text.show_hidden(&json_escape/1)
    |> then(&Regex.replace(~r/(?<=[\x00-\x7F])\x{FE0F}/u, &1, fn _ -> json_escape(0xFE0F) end))
  end

  defp json_escape(code) when code > 0xFFFF do
    above = code - 0x10000
    json_escape(0xD800 + div(above, 0x400)) <> json_escape(0xDC00 + rem(above, 0x400))
  end

  defp json_escape(code), do: "\\u" <> String.pad_leading(Integer.to_string(code, 16), 4, "0")

  # The person's answer as the request carries it. phantom_mcp also merges it into the call's
  # arguments, which the model writes and where a declined answer's content looks accepted. Only
  # the stateless protocol carries it so: a client of an earlier one, which phantom_mcp answers
  # within a session, is refused, as is any answer that is not an acceptance.
  defp confirmed(request, call, asked_at) do
    answer = get_in(request.params, ["inputResponses", "elicitation"])

    cond do
      not match?(%{"action" => "accept", "content" => %{"confirmed" => true}}, answer) ->
        {:error, ~s(The person did not confirm "#{call.label}". EHOS did not send this answer.)}

      now() - asked_at > @confirm_within ->
        {:error,
         ~s(The person confirmed "#{call.label}" more than 10 minutes after the question. ) <>
           @not_sent}

      true ->
        :ok
    end
  end

  # D-214: a command or a recording counts against the rate's second limit only when it is sent,
  # not when it only asks the person, and before the exchange.
  defp issued(call, session, answer) do
    %{token: token, opts: opts, claims: claims, rate: rate} = session.assigns

    with :ok <- Rate.command(rate, claims),
         {:ok, credential} <- credential(token, call.address, opts),
         :ok <- first_answer(answer, call) do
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

  # The engine remembers only a key it accepted, so an answer it refused, sent again, could be
  # taken once the application's state allows it (#2146). The role has no store the pods
  # share: each pod marks the answers it sent, in its rate limiter's memory, for as long as
  # the answer could be taken.
  defp first_answer(nil, _call), do: :ok

  defp first_answer(id, call) do
    case Ehos.RateLimit.current().hit("mcp answer #{id}", @confirm_within, 1, 1) do
      {:allow, _count} ->
        :ok

      {:deny, _retry_after} ->
        {:error,
         ~s(EHOS sent an answer to this question about "#{call.label}" already. ) <>
           "To send the #{noun(call.kind)} again, call it again, and the person confirms it again."}
    end
  end

  defp noun(:command), do: "command"
  defp noun(:record), do: "recording"

  defp answer(tool, arguments, session, fun) do
    %{token: token, opts: opts} = session.assigns

    reply =
      with :ok <- known(tool, arguments),
           {:ok, view} <- read(token, opts, []),
           do: fun.(view)

    {:reply, tool_reply(reply), session}
  end

  @doc "What a call answers when EHOS refuses the person's view as too large."
  @spec view_too_large() :: String.t()
  def view_too_large,
    do:
      "Your view of this environment is larger than the MCP server reads: " <>
        "the applications you hold roles in open too much to an assistant together. " <>
        "Ask the owner of the installation to reduce the roles you hold here."

  defp read(token, opts, read) do
    case Access.view(token, opts, read) do
      {:ok, view} ->
        {:ok, view}

      {:error, :unavailable} ->
        {:error, "EHOS does not answer. Try again in a minute."}

      {:error, :view_too_large} ->
        {:error, view_too_large()}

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
    do: {:error, "The application does not answer."}

  defp sent("query", {:error, :too_large}),
    do:
      {:error,
       "The application answered with more than 256 KiB, which the MCP server does not read. " <>
         "Ask for less, with narrower arguments."}

  defp sent(noun, {:error, :too_large}),
    do:
      {:error,
       "The application took the #{noun}, and answered with more than 256 KiB, " <>
         "which the MCP server does not read. Do not send it again."}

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
