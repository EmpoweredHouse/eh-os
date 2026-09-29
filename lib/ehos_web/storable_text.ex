defmodule EhosWeb.StorableText do
  @moduledoc """
  Refuses, where a request enters, text PostgreSQL cannot hold: a NUL (U+0000), or bytes that are
  not UTF-8 (D-49).

  PostgreSQL refuses both in a column, in a `jsonb` document and in a query's parameter alike. The
  error ends the decision that sent it before its refusal is recorded, against FM-21. `Plug.Parsers`
  already answers 400 to a form or a query string that is not UTF-8, and JSON cannot carry such
  bytes. What still arrives is a NUL, which `%00` and `\\u0000` decode to, and bytes that are not
  UTF-8 in a path, whose segments are decoded without a check (`%FF`).

  So the check is made once, for everything a request sends, instead of field by field:

    * **As a plug**, in `EhosWeb.Endpoint` after `Plug.Parsers`: every decoded path segment and
      every parameter, keys included. Such a request is answered 400 (`Plug.BadRequestError`), as
      the parsers answer one they cannot decode.
    * **As the first `on_mount` hook of every `live_session` of the console**: a LiveView's
      parameters when it mounts, which a websocket sends without passing the plug, and, through
      hooks, every patch's parameters and every event. Such a mount or patch is redirected home,
      and such an event is not handled; each says why in a flash.

  Neither is recorded. Nothing has been decided yet, as with a request the parsers refuse (D-39).
  Over HTTP the request's log line says it was answered 400; over the websocket, a warning here
  names the page and, once the mount has looked them up, who is signed in. A LiveComponent's
  events do not pass the event hook, so there are none (the router's test says so). A manifest is
  not a parameter: it is read from its bytes (D-38). `Ehos.Applications.Manifest` refuses one that
  holds a NUL, and the submission records that refusal like any other.
  """

  @behaviour Plug

  use EhosWeb, :verified_routes

  import Phoenix.LiveView, only: [attach_hook: 4, put_flash: 3, redirect: 2]

  require Logger

  @refused "The request was refused: it held a NUL character, or bytes that are not UTF-8, " <>
             "which EHOS cannot store."

  @doc "The flash a refused mount, patch or event shows."
  @spec refused() :: String.t()
  def refused, do: @refused

  @doc """
  Whether every string in `value` is UTF-8 without a NUL: a map's keys and values, a list's
  elements and a struct's fields (a `Plug.Upload`), at any depth. Anything else is not text.
  """
  @spec storable?(term()) :: boolean()
  def storable?(value), do: all_storable?([value])

  # Tail-recursive over a list of what is left: a body of 8 MB can nest millions of levels deep,
  # and the walk must not cost a stack frame for each.
  defp all_storable?([]), do: true

  defp all_storable?([text | rest]) when is_binary(text),
    do: String.valid?(text) and not String.contains?(text, <<0>>) and all_storable?(rest)

  defp all_storable?([list | rest]) when is_list(list), do: all_storable?(list ++ rest)
  defp all_storable?([%_{} = struct | rest]), do: all_storable?([Map.from_struct(struct) | rest])

  defp all_storable?([map | rest]) when is_map(map),
    do: all_storable?(:maps.fold(fn key, value, left -> [key, value | left] end, rest, map))

  defp all_storable?([_other | rest]), do: all_storable?(rest)

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    if storable?(conn.params) and storable?(path(conn)),
      do: conn,
      else: raise(Plug.BadRequestError, message: @refused)
  end

  # Decoded as the router decodes them, which checks nothing: `%FF` is a byte that is not UTF-8.
  defp path(conn), do: Enum.map(conn.path_info, &URI.decode/1)

  @doc false
  @spec on_mount(:default, map() | :not_mounted_at_router, map(), Phoenix.LiveView.Socket.t()) ::
          {:cont | :halt, Phoenix.LiveView.Socket.t()}
  def on_mount(:default, params, _session, socket) do
    if storable?(params) do
      {:cont,
       socket
       |> attach_hook(:storable_params, :handle_params, &params/3)
       |> attach_hook(:storable_event, :handle_event, &event/3)}
    else
      {:halt, refuse_and_go_home(socket)}
    end
  end

  defp params(params, _uri, socket),
    do: if(storable?(params), do: {:cont, socket}, else: {:halt, refuse_and_go_home(socket)})

  defp event(event, params, socket) do
    if storable?(event) and storable?(params) do
      {:cont, socket}
    else
      logged(socket, "an event")
      {:halt, put_flash(socket, :error, @refused)}
    end
  end

  defp refuse_and_go_home(socket) do
    logged(socket, "a mount or a patch")
    socket |> put_flash(:error, @refused) |> redirect(to: ~p"/")
  end

  # Nothing is recorded, and LiveView logs its events at :debug, below production's level: this line
  # is the trace a refusal over the websocket leaves. It names where and, after the mount, who, and
  # nothing of what was sent. A mount is checked before anyone is looked up.
  defp logged(socket, what) do
    person =
      case socket.assigns do
        %{current_scope: %{person: %{id: id}}} -> "person #{id}"
        _not_known -> "nobody known"
      end

    Logger.warning(
      "Refused #{what} on #{inspect(socket.view)} from #{person}: " <>
        "it held text PostgreSQL cannot hold (D-49)"
    )
  end
end
