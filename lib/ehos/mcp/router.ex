defmodule Ehos.Mcp.Router do
  # Out of the reference, as Ehos.Mcp.Tools: it answers MCP clients, not callers in eh-os.
  @moduledoc false

  # The router phantom_mcp serves (`Ehos.Mcp.Endpoint`): `Ehos.Mcp.Tools`, with two things phantom_mcp
  # does not do for one person at a time.
  #
  #   * The rate limit (`Ehos.Mcp.Rate`), counted for each tool call before a tool reads the
  #     person's view again or exchanges a credential.
  #   * The person's featured tools (D-214): phantom_mcp keeps a router's tools in one table for
  #     the whole node, and these are each person's own, from their view of the environment. They
  #     are added to `tools/list`, and a call to one runs as `query` or `command` would with the
  #     application and the capability its name gives, so every check of those tools applies.
  #
  # Every other function phantom_mcp calls on a router is Ehos.Mcp.Tools's own.

  alias Ehos.Mcp.{Access, Catalogue, Rate, Tools}
  alias Phantom.Tool

  # The most a featured tool's description holds of the capability's.
  @max_description 1_000

  # Where a capability's input keeps the schemas a `$ref` within it names.
  @hoisted ["$defs", "definitions"]

  defdelegate __phantom__(key), to: Tools
  defdelegate disconnect(session), to: Tools
  defdelegate terminate(session), to: Tools
  defdelegate server_info(session), to: Tools
  defdelegate instructions(session), to: Tools

  @typedoc "What phantom_mcp passes a router: the method, its params, the request and the session."
  @type dispatched :: [term()]

  @doc false
  @spec connect(Phantom.Session.t(), term()) :: {:ok, Phantom.Session.t()} | {:error, term()}
  def connect(session, conn) do
    # Tools.dispatch_method/1 reads Tools's own table, which phantom_mcp fills only for the router
    # it serves.
    :ok = Phantom.Cache.register(Tools)
    Tools.connect(session, conn)
  end

  @doc false
  @spec dispatch_method(dispatched()) :: term()
  def dispatch_method(["tools/list", _params, _request, session] = args),
    do: args |> Tools.dispatch_method() |> with_featured(session)

  def dispatch_method(["tools/call", params, request, session]) do
    %{claims: claims, rate: rate} = session.assigns

    case Rate.call(rate, claims) do
      :ok -> called(params, request, session)
      {:error, message} -> {:reply, Tool.error(message), session}
    end
  end

  def dispatch_method(args), do: Tools.dispatch_method(args)

  defp with_featured({:reply, %{tools: tools} = result, session}, session_in) do
    {:reply, %{result | tools: tools ++ Enum.map(featured(session_in), &tool/1)}, session}
  end

  defp with_featured(other, _session), do: other

  # Read from the cache: the token was checked against the same view for this request.
  defp featured(session) do
    %{token: token, opts: opts} = session.assigns

    case Access.view(token, opts) do
      {:ok, view} -> featured_allowed(Catalogue.featured(view), session)
      {:error, _reason} -> []
    end
  end

  # The featured tool `name`, or why the view that would carry it cannot be read.
  defp featured(session, name) do
    %{token: token, opts: opts} = session.assigns

    case Access.view(token, opts) do
      {:ok, view} ->
        view |> Catalogue.featured() |> featured_allowed(session) |> Enum.find(&(&1.name == name))

      {:error, :view_too_large} ->
        {:error, Tools.view_too_large()}

      {:error, _reason} ->
        nil
    end
  end

  # A featured command under the read scope alone is not in the view; one the session may not
  # call, should it be, is not listed.
  defp featured_allowed(featured, session) do
    allowed = session.allowed_tools

    Enum.filter(featured, &(allowed == nil or runs_as(&1.entry) in allowed))
  end

  defp runs_as(%{"kind" => "query"}), do: "query"
  defp runs_as(_command_or_record), do: "command"

  defp tool(%{name: name, entry: entry}) do
    %{
      name: name,
      title: entry["label"],
      description: description(entry),
      inputSchema: schema(entry),
      annotations: %{
        readOnlyHint: entry["kind"] == "query",
        destructiveHint: entry["kind"] != "query"
      }
    }
  end

  defp description(entry) do
    text = String.slice(entry["description"] || "", 0, @max_description)

    if entry["confirm"] == true,
      do: "#{entry["label"]}. #{text} The person confirms it before it is sent.",
      else: "#{entry["label"]}. #{text}"
  end

  # The capability's own input under `arguments`, with its `$defs` and `definitions` at the root,
  # where a `$ref` within it points. A command or a recording takes an idempotency key, which one
  # that creates something requires.
  defp schema(entry) do
    input = entry["input"] || %{"type" => "object"}

    key =
      if entry["kind"] == "query",
        do: %{},
        else: %{
          "idempotency_key" => %{
            "type" => "string",
            "description" =>
              "A key of your own for this command, the same in each retry. A new key sends the same input again.",
            "minLength" => 1,
            "maxLength" => 255
          }
        }

    %{
      "type" => "object",
      "properties" => Map.put(key, "arguments", Map.drop(input, @hoisted ++ ["$id", "$schema"])),
      "required" => if(entry["creates"] == true, do: ["idempotency_key"], else: []),
      "additionalProperties" => false
    }
    |> Map.merge(Map.take(input, @hoisted))
  end

  # A featured tool's name holds "__"; the read and write tools' names do not.
  defp called(%{"name" => name} = params, request, session) when is_binary(name) do
    if String.contains?(name, "__"),
      do: featured_call(featured(session, name), params, request, session),
      else: Tools.dispatch_method(["tools/call", params, request, session])
  end

  defp called(params, request, session),
    do: Tools.dispatch_method(["tools/call", params, request, session])

  # The call as `query` or `command` takes it. phantom_mcp binds a confirmation's state to the tool
  # that runs, `command`, and the state carries the call itself, so the call that answers a
  # confirmation maps the same way and sends what the person confirmed.
  defp featured_call({:error, message}, _params, _request, session),
    do: {:reply, Tool.error(message), session}

  defp featured_call(nil, %{"name" => name}, _request, session) do
    {:reply,
     Tool.error("#{name} is not a tool open to you here. Use find to see what is open to you."),
     session}
  end

  defp featured_call(featured, %{"arguments" => given}, _request, session)
       when not is_map(given) and given != nil do
    {:reply, Tool.error("The arguments of #{featured.name} must be an object."), session}
  end

  defp featured_call(featured, params, request, session) do
    given = params["arguments"] || %{}
    tool = runs_as(featured.entry)
    taken = if tool == "query", do: ["arguments"], else: ["arguments", "idempotency_key"]

    case Tools.only_taken(featured.name, given, taken) do
      :ok ->
        arguments =
          %{"application" => featured.application, "capability" => featured.capability}
          |> Map.merge(Map.take(given, taken))

        params = %{params | "name" => tool} |> Map.put("arguments", arguments)
        Tools.dispatch_method(["tools/call", params, %{request | params: params}, session])

      {:error, message} ->
        {:reply, Tool.error(message), session}
    end
  end
end
