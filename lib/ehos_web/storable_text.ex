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
    * **As the first `on_mount` hook of every `live_session`**: a LiveView's parameters when it
      mounts, which a websocket sends without passing the plug, and, through hooks, every patch's
      parameters and every event. Such a mount or patch is redirected home, and such an event is
      not handled; each says why in a flash.

  Neither is recorded. Nothing has been decided yet, as with a request the parsers refuse (D-39).
  A LiveComponent's events do not pass the event hook, so there are none (the router's test says
  so). A manifest is not a parameter: it is read from its bytes (D-38) and kept as JSON, which
  escapes a NUL.
  """

  @behaviour Plug

  use EhosWeb, :verified_routes

  import Phoenix.LiveView, only: [attach_hook: 4, put_flash: 3, redirect: 2]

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
  def storable?(text) when is_binary(text),
    do: String.valid?(text) and not String.contains?(text, <<0>>)

  def storable?(list) when is_list(list), do: Enum.all?(list, &storable?/1)
  def storable?(%_{} = struct), do: struct |> Map.from_struct() |> storable?()

  def storable?(map) when is_map(map),
    do: Enum.all?(map, fn {key, value} -> storable?(key) and storable?(value) end)

  def storable?(_other), do: true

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
    if storable?(event) and storable?(params),
      do: {:cont, socket},
      else: {:halt, put_flash(socket, :error, @refused)}
  end

  defp refuse_and_go_home(socket),
    do: socket |> put_flash(:error, @refused) |> redirect(to: ~p"/")
end
