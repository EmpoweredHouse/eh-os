defmodule EhosWeb.InstallationController do
  @moduledoc """
  Answers where the installation runs and what it uses, through EHOS's API: the reading the
  console's Installation page shows, from the same function, `Ehos.Installation.read/1` (D-90). A
  refusal answers `{"error", "message"}`, naming the capabilities, as the environments'
  and resources' do.

  `database_channel_binding` is how the governance plane's login to its own database is bound to
  TLS: `require`, or `prefer` or `disable` where the chart lowered it (D-240).

  `ehos` is the EHOS that runs: its version, its commit and when it was installed, in ISO 8601, each
  `null` when not known. CPU is in millicores and memory in bytes, whole numbers, so a client
  formats them as it likes.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Installation

  @doc "`GET /api/v1/installation`: where the installation runs and what it uses."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, _params) do
    case Installation.read(conn.assigns.current_scope) do
      {:ok, reading} ->
        json(conn, reading(reading))

      {:error, :forbidden} ->
        refuse(
          conn,
          :forbidden,
          :forbidden,
          "Reading the installation needs one of " <>
            Enum.join(Ehos.Authority.platform_capabilities(), ", ") <> "."
        )
    end
  end

  defp reading(reading) do
    %{
      installation: reading.description,
      ehos: reading.ehos,
      four_eyes: reading.four_eyes,
      database_channel_binding: reading.database_channel_binding,
      nodes: reading.nodes,
      quotas: reading.quotas,
      usage: reading.usage,
      environments: reading.environments
    }
  end
end
