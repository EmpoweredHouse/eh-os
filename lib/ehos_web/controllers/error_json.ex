defmodule EhosWeb.ErrorJSON do
  @moduledoc """
  Renders the endpoint's errors for a JSON request (`render_errors` in `config/config.exs`):
  `{"errors": {"detail": ...}}`, the detail the status's name, such as "Not Found" for `404.json`.
  """

  alias Ehos.Audit.NewerDatabase

  @doc """
  The body of the error for `template`: the status's name, or, for a manifest a newer EHOS stored,
  that this EHOS waits for its upgrade. A decision refused while an upgrade rolls out answers as
  every refusal of EHOS's API does, `{"error": "upgrade_in_progress", "message": ...}`.
  """
  @spec render(String.t(), map()) ::
          %{errors: %{detail: String.t()}} | %{error: String.t(), message: String.t()}
  # #895: a request that read a manifest a newer EHOS stored is told so, and may try again.
  def render("503.json", %{reason: %Ehos.Applications.Manifest.NewerVersion{} = reason}),
    do: %{errors: %{detail: Exception.message(reason)}}

  # #1593: a pod of the release before refuses to decide once a newer one migrated the database.
  def render("503.json", %{reason: %NewerDatabase{} = reason}),
    do: %{error: NewerDatabase.code(), message: Exception.message(reason)}

  def render(template, _assigns) do
    %{errors: %{detail: Phoenix.Controller.status_message_from_template(template)}}
  end
end
