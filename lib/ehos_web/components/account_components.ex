defmodule EhosWeb.AccountComponents do
  @moduledoc """
  The frame of a person's account (D-223): its header, with the person's name and email address,
  and its one row of tabs, on each page that shows a tab of the account. `EhosWeb.ObjectHooks`
  assigns the account as `@object`.
  """

  use EhosWeb, :html

  attr :object, :map, required: true, doc: "the account, as `EhosWeb.ObjectHooks` assigns it"
  attr :email, :string, required: true, doc: "the email address of the person"
  attr :active, :string, required: true, doc: "the id of the tab this page shows"

  @doc """
  The account's header and tabs, with `active` marked.

  ## Examples

      <.account_frame object={@object} email={@current_scope.person.email} active="roles" />
  """
  @spec account_frame(map()) :: Phoenix.LiveView.Rendered.t()
  def account_frame(assigns) do
    ~H"""
    <div class="space-y-4">
      <div>
        <.object_header title={@object.title} />
        <p id="account-about" class="mt-1 text-sm text-fg-secondary">
          Your account · <span class="font-mono text-[12.5px]">{@email}</span>
        </p>
      </div>
      <.object_tabs tabs={@object.tabs} active={@active} />
    </div>
    """
  end
end
