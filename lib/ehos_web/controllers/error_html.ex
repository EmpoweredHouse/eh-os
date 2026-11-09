defmodule EhosWeb.ErrorHTML do
  @moduledoc """
  Renders the endpoint's error pages for an HTML request (`render_errors` in `config/config.exs`):
  a plain text page named after the status, such as "Not Found" for `404.html`.
  """
  use EhosWeb, :html

  @doc """
  The text of the error page for `template`: the status's name, or, for a manifest a newer EHOS
  stored, that this EHOS waits for its upgrade.
  """
  @spec render(String.t(), map()) :: String.t()
  # #895: a page that read a manifest a newer EHOS stored says so, as the upgrade it waits for.
  def render("503.html", %{reason: %Ehos.Applications.Manifest.NewerVersion{} = reason}),
    do: Exception.message(reason)

  def render(template, _assigns) do
    Phoenix.Controller.status_message_from_template(template)
  end
end
