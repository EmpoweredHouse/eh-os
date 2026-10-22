defmodule EhosWeb.ErrorHTML do
  @moduledoc """
  This module is invoked by your endpoint in case of errors on HTML requests.

  See config/config.exs.
  """
  use EhosWeb, :html

  # If you want to customize your error pages,
  # uncomment the embed_templates/1 call below
  # and add pages to the error directory:
  #
  #   * lib/ehos_web/controllers/error_html/404.html.heex
  #   * lib/ehos_web/controllers/error_html/500.html.heex
  #
  # embed_templates "error_html/*"

  # The default is to render a plain text page based on
  # the template name. For example, "404.html" becomes
  # "Not Found".
  # #895: a page that read a manifest a newer EHOS stored says so, as the upgrade it waits for.
  def render("503.html", %{reason: %Ehos.Applications.Manifest.NewerVersion{} = reason}),
    do: Exception.message(reason)

  def render(template, _assigns) do
    Phoenix.Controller.status_message_from_template(template)
  end
end
