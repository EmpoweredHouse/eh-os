defmodule EhosWeb.EiExportController do
  @moduledoc """
  What each application in force in production lets out to recipients, through EHOS's API (D-EI),
  from `Ehos.EiReads.exports/1`. The console's tab Empowered Intelligence also shows each value and
  how it leaves.

  An export is `environment`, `application`, `deployment`, `version`, `state` (`exported`, `paused`
  or `none`), `reasons`, `views`, each `name`, `label`, `document` and `fields`, the names of the
  fields that leave, and `notExported`, each `name` and `reason`.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.EiReads
  alias EhosWeb.EiRecipientController

  @doc "`GET /api/v1/ei-exports`: the exports, by application, then environment."
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    case EiReads.exports(conn.assigns.current_scope) do
      {:ok, exports} ->
        json(conn, %{exports: Enum.map(exports, &export/1)})

      {:error, :forbidden} ->
        refuse(conn, :forbidden, :forbidden, EiRecipientController.refusal(:forbidden))
    end
  end

  defp export(export) do
    {not_exported, export} = Map.pop!(export, :not_exported)
    Map.put(export, :notExported, not_exported)
  end
end
