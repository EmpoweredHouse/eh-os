defmodule EhosWeb.DNSComponents do
  @moduledoc """
  What the console's pages of DNS records share (#1282, #1371): a value to type at the DNS
  provider with a button that copies it. The installation's records
  (`EhosWeb.InstallationDomainLive`) and a mapped domain's record (`EhosWeb.DomainLive`) show
  them the same way.
  """

  use Phoenix.Component

  import EhosWeb.CoreComponents, only: [icon: 1]

  attr :id, :string, required: true
  attr :value, :string, required: true
  attr :label, :string, required: true
  attr :field, :string, default: nil, doc: "the field's label, when the value is one of several"
  attr :wrap, :boolean, default: true, doc: "whether a long value may break, as a name may not"

  @doc """
  A value to type at the DNS provider, and a button that copies it (the colocated `.Copy` hook);
  an empty value says to leave the field empty.
  """
  @spec dns_value(map()) :: Phoenix.LiveView.Rendered.t()
  def dns_value(assigns) do
    ~H"""
    <div :if={@value == ""} id={"#{@id}-text"} class="text-fg-tertiary">Leave it empty</div>
    <div :if={@value != ""} class="flex items-start gap-2">
      <span :if={@field} class="eh-eyebrow mt-1 shrink-0">{@field}</span>
      <span
        id={"#{@id}-text"}
        class={["font-mono text-fg", if(@wrap, do: "break-all", else: "whitespace-nowrap")]}
      >
        {@value}
      </span>
      <button
        type="button"
        id={"#{@id}-copy"}
        phx-hook=".Copy"
        phx-update="ignore"
        data-value={@value}
        aria-label={"Copy #{@label}"}
        title="Copy"
        class="shrink-0 rounded-sm px-1 text-fg-tertiary transition-colors duration-200 ease-eh hover:text-fg"
      >
        <.icon name="hero-clipboard-document" class="size-4" />
      </button>
    </div>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".Copy">
      // #1282, #1371: copies the value beside the button, and says so on the button for 2 seconds.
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
