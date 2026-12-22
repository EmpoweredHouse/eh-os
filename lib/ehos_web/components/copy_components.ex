defmodule EhosWeb.CopyComponents do
  @moduledoc """
  A button that copies a value a person types or pastes elsewhere: a DNS record at the DNS
  provider (`EhosWeb.DNSComponents`), the MCP server's address in an AI assistant
  (`EhosWeb.MyAssistantsLive`), or the signed report on the License page, which has a label.
  """

  use Phoenix.Component

  import EhosWeb.CoreComponents, only: [icon: 1]

  attr :id, :string, required: true
  attr :value, :string, required: true
  attr :label, :string, required: true, doc: "what the button copies, as its accessible name says"
  slot :inner_block, doc: "the button's own words; without them, the button shows only its icon"

  @doc """
  A button that copies `value`, with the colocated `.Copy` hook, and says so on itself for 2
  seconds. With an inner block, it is a secondary button with the icon and those words.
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
      title={if(@inner_block == [], do: "Copy")}
      class={
        if(@inner_block == [],
          do:
            "shrink-0 rounded-sm px-1 text-fg-tertiary transition-colors duration-200 ease-eh hover:text-fg",
          else: "btn btn-secondary"
        )
      }
    >
      <span data-copy="idle" class="inline-flex items-center gap-2">
        <.icon name="hero-clipboard-document" class="size-4" />
        {render_slot(@inner_block)}
      </span>
      <span data-copy="done" role="status" hidden class="inline-flex items-center gap-1">
        <.icon name="hero-check" class="size-4" />
        <span class={if(@inner_block == [], do: "text-xs")}>Copied</span>
      </span>
    </button>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".Copy">
      // #1282, #1371, #2759: copies the value of the button, and says "Copied" on it for 2
      // seconds. The sign is in the button's children, which phx-update="ignore" keeps through a
      // patch; LiveView would drop a data attribute that the server does not render.
      export default {
        mounted() {
          const idle = this.el.querySelector("[data-copy=idle]")
          const done = this.el.querySelector("[data-copy=done]")
          this.el.addEventListener("click", () => {
            navigator.clipboard.writeText(this.el.dataset.value).then(() => {
              idle.hidden = true
              done.hidden = false
              clearTimeout(this.timer)
              this.timer = setTimeout(() => {
                idle.hidden = false
                done.hidden = true
              }, 2000)
            })
          })
        },
        destroyed() {
          clearTimeout(this.timer)
        }
      }
    </script>
    """
  end
end
