defmodule EhosWeb.CopyComponents do
  @moduledoc """
  The controls that take a value out of the page. A button that copies a value a person types or
  pastes elsewhere: a DNS record at the DNS
  provider (`EhosWeb.DNSComponents`), the MCP server's address in an AI assistant
  (`EhosWeb.MyAssistantsLive`), or the signed report on the License page, which has a label.
  And a button that downloads a value shown once, such as a recipient's key file
  (`EhosWeb.EiRecipientsLive`).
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
      <%!-- Both signs share one cell, so the button keeps its width. --%>
      <span class="inline-grid">
        <span data-copy="idle" class="inline-flex items-center gap-2 [grid-area:1/1]">
          <.icon name="hero-clipboard-document" class="size-4" />
          {render_slot(@inner_block)}
        </span>
        <span
          data-copy="done"
          aria-hidden="true"
          class="invisible inline-flex items-center justify-center gap-2 [grid-area:1/1]"
        >
          <.icon name="hero-check" class="size-4" />
          <span :if={@inner_block != []}>Copied</span>
        </span>
      </span>
    </button>
    <span id={"#{@id}-copied"} role="status" class="sr-only" phx-update="ignore"></span>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".Copy">
      // #1282, #1371, #2759: copies the value of the button, and says so for 2 seconds: on the
      // button, a check mark and "Copied" in place of its icon and words; to a screen reader, the
      // status beside it. Both live in elements that phx-update="ignore" keeps through a patch;
      // LiveView would drop a data attribute that the server does not render.
      export default {
        mounted() {
          const idle = this.el.querySelector("[data-copy=idle]")
          const done = this.el.querySelector("[data-copy=done]")
          const status = document.getElementById(`${this.el.id}-copied`)
          this.el.addEventListener("click", () => {
            navigator.clipboard.writeText(this.el.dataset.value).then(() => {
              idle.classList.add("invisible")
              done.classList.remove("invisible")
              status.textContent = "Copied"
              clearTimeout(this.timer)
              this.timer = setTimeout(() => {
                idle.classList.remove("invisible")
                done.classList.add("invisible")
                status.textContent = ""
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

  attr :id, :string, required: true
  attr :value, :string, required: true
  attr :file, :string, required: true, doc: "the name of the file"
  attr :type, :string, required: true, doc: "the file's media type"
  slot :inner_block, required: true

  @doc """
  A button that downloads `value` as a file named `file`, with the colocated `.Download` hook. The
  browser makes the file from the value in the page, so the value is in no address and in no
  request.
  """
  @spec download_button(map()) :: Phoenix.LiveView.Rendered.t()
  def download_button(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      phx-hook=".Download"
      data-value={@value}
      data-file={@file}
      data-type={@type}
      class="btn btn-secondary"
    >
      <.icon name="hero-arrow-down-tray" class="size-4" />
      {render_slot(@inner_block)}
    </button>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".Download">
      export default {
        mounted() {
          this.el.addEventListener("click", () => {
            const { value, file, type } = this.el.dataset
            const href = URL.createObjectURL(new Blob([value], { type }))
            const link = document.createElement("a")
            link.href = href
            link.download = file
            link.click()
            // The browser reads the address after the click, so it is revoked a moment later.
            setTimeout(() => URL.revokeObjectURL(href), 1000)
          })
        }
      }
    </script>
    """
  end
end
