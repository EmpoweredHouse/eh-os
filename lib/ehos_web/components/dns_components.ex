defmodule EhosWeb.DNSComponents do
  @moduledoc """
  What the console's pages of DNS records share: a value to type at the DNS
  provider with a button that copies it. The installation's records
  (`EhosWeb.InstallationDomainLive`) and a mapped domain's record (`EhosWeb.DomainLive`) show
  them the same way.
  """

  use Phoenix.Component

  import EhosWeb.CopyComponents, only: [copy_button: 1]

  attr :id, :string, required: true
  attr :value, :string, required: true
  attr :label, :string, required: true
  attr :field, :string, default: nil, doc: "the field's label, when the value is one of several"
  attr :wrap, :boolean, default: true, doc: "whether a long value may break, as a name may not"

  @doc """
  A value to type at the DNS provider, and a button that copies it (`EhosWeb.CopyComponents`);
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
      <.copy_button id={"#{@id}-copy"} value={@value} label={@label} />
    </div>
    """
  end
end
