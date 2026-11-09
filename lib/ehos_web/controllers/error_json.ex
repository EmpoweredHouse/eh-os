defmodule EhosWeb.ErrorJSON do
  @moduledoc """
  Renders the endpoint's errors for a JSON request (`render_errors` in `config/config.exs`):
  `{"errors": {"detail": ...}}`, the detail the status's name, such as "Not Found" for `404.json`.
  """

  @doc """
  The body of the error for `template`: the status's name, or, for a manifest a newer EHOS stored,
  that this EHOS waits for its upgrade.
  """
  @spec render(String.t(), map()) :: %{errors: %{detail: String.t()}}
  # #895: a request that read a manifest a newer EHOS stored is told so, and may try again.
  def render("503.json", %{reason: %Ehos.Applications.Manifest.NewerVersion{} = reason}),
    do: %{errors: %{detail: Exception.message(reason)}}

  def render(template, _assigns) do
    %{errors: %{detail: Phoenix.Controller.status_message_from_template(template)}}
  end
end
