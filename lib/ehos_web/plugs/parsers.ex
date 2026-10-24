defmodule EhosWeb.Plugs.Parsers do
  @moduledoc """
  The endpoint's `Plug.Parsers`, with one exception (D-140): `POST /api/v1/mail` with a credential
  an application's workload holds reads a JSON body up to `Ehos.Mail.max_body_bytes/0`, which
  holds the attachments of one message in base64. Every other request, that route's without a
  workload's credential included, is parsed under `Plug.Parsers`' own limit of 8 MB, as before.

  The credential is verified here, before the body is read, so a caller without one does not make
  a node read the larger body; `EhosWeb.Plugs.APIAuth` verifies it again, and decides, in the
  router. The larger limit is asked of `Ehos.Mail` at each such request, so an installation's
  setting holds whenever the endpoint was built.
  """

  @behaviour Plug

  import Plug.Conn, only: [get_req_header: 2]

  alias Ehos.Credentials
  alias Ehos.Workloads
  alias Ehos.Workloads.Workload

  @mail ["api", "v1", "mail"]

  @impl true
  def init(opts), do: %{opts: opts, default: Plug.Parsers.init(opts)}

  @impl true
  def call(%Plug.Conn{method: "POST", path_info: @mail} = conn, %{opts: opts, default: default}) do
    if workload?(conn) do
      mail =
        opts
        |> Keyword.put(:parsers, [:json])
        |> Keyword.put(:length, Ehos.Mail.max_body_bytes())
        |> Plug.Parsers.init()

      Plug.Parsers.call(conn, mail)
    else
      Plug.Parsers.call(conn, default)
    end
  end

  def call(conn, %{default: default}), do: Plug.Parsers.call(conn, default)

  defp workload?(conn) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, %{"sub" => id} = claims} when not is_map_key(claims, "act") <-
           Credentials.verify(token, "ehos"),
         %Workload{} <- Workloads.fetch(id) do
      true
    else
      _none -> false
    end
  end
end
