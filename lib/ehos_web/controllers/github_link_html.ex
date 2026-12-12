defmodule EhosWeb.GitHubLinkHTML do
  @moduledoc """
  Renders the pages of `EhosWeb.GitHubLinkController`, from the templates in the
  `github_link_html` directory.
  """
  use EhosWeb, :html

  embed_templates "github_link_html/*"

  @doc """
  Sends the browser on to GitHub's authorization page `address`, as a navigation of its own: after
  the console's form, the console's `form-action 'self'` refuses a redirect to another origin.
  """
  @spec continue(map()) :: Phoenix.LiveView.Rendered.t()
  def continue(assigns)
end
