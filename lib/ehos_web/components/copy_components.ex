defmodule EhosWeb.CopyComponents do
  @moduledoc """
  A button that copies a value a person types or pastes elsewhere: a DNS record at the DNS
  provider (`EhosWeb.DNSComponents`), or the MCP server's address in an AI assistant
  (`EhosWeb.MyAssistantsLive`).
  """

  use Phoenix.Component

  import EhosWeb.CoreComponents, only: [icon: 1]

  attr :id, :string, required: true
  attr :value, :string, required: true
  attr :label, :string, required: true, doc: "what the button copies, as its accessible name says"

  @doc """
  A button that copies `value`, with the colocated `.Copy` hook, and says so on itself for 2
  seconds.
  """
  @spec copy_button(map()) :: Phoenix.LiveView.Rendered.t()
  def copy_button(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      phx-hook=".Copy"
      phx-update="ignore"
      data-value={@value}
      aria-label={"Copy #{@label}"}
      title="Copy"
      class="shrink-0 rounded-sm px-1 text-fg-tertiary transition-colors duration-200 ease-eh hover:text-fg"
    >
      <.icon name="hero-clipboard-document" class="size-4" />
    </button>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".Copy">
      // #1282, #1371: copies the value of the button, and says so on the button for 2 seconds.
      export default {
        mounted() {
          this.el.addEventListener("click", () => {
            navigator.clipboard.writeText(this.el.dataset.value).then(() => {
              this.el.setAttribute("title", "Copied")
              this.el.dataset.copied = "true"
              setTimeout(() => {
                this.el.setAttribute("title", "Copy")
                delete this.el.dataset.copied
              }, 2000)
            })
          })
        }
      }
    </script>
    """
  end
end
