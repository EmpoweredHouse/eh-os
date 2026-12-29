defmodule EhosWeb.EiExportComponents do
  @moduledoc """
  Shows what a promotion lets out to recipients, the systems outside the installation that read
  through the role `ei` (D-EI): the export on each side, whether the business description starts or
  stops leaving, and each view and value of the candidate's export document that starts or stops
  leaving against production's, or changes, as `Ehos.EiExport.changes/2` gives them. A view or a
  value that took another's place says so. A personal value, a value a person writes and an
  identifier with no referent are marked, for the approver to read before the rest. A label is
  isolated in `<bdi>`, as a capability's is (D-75).
  """

  use Phoenix.Component

  @doc """
  The review's `ei_export` of a promotion to `environment`: why nothing would leave, if so, and
  what starts and stops leaving or changes; "none" when nothing does.
  """
  attr :export, :map, required: true, doc: "the review's `ei_export`"
  attr :environment, :string, required: true, doc: "the name of the environment promoted to"
  attr :id, :string, required: true

  @spec ei_export_changes(map()) :: Phoenix.LiveView.Rendered.t()
  def ei_export_changes(assigns) do
    ~H"""
    <span id={@id}>
      <span
        :if={@export.from && @export.from.state == "paused"}
        id={"#{@id}-from-paused"}
        class="mb-2 block"
      >
        EHOS refused the export document of the deployment that was current in {@environment} at
        the request. No view and no business description of the application left {@environment} then.
      </span>
      <span :if={@export.to.state == "paused"} id={"#{@id}-paused"} class="mb-2 block">
        EHOS refused the export document of the candidate. If you approve the promotion, no
        view and no business description of the application leaves {@environment}. Recipients see that the export is paused, but not the reasons. The reasons:
        <span :for={reason <- @export.to.reasons} class="block font-mono text-xs">
          {reason}
        </span>
      </span>
      <span :if={@export.to.state == "none"} id={"#{@id}-none"} class="mb-2 block">
        The candidate has no export document. If you approve the promotion, nothing of the
        application leaves {@environment}.
      </span>
      <span
        :if={description_said(@export.description)}
        id={"#{@id}-description"}
        class="mb-2 block"
      >
        {description_said(@export.description)}
      </span>
      <%= if @export.views == [] do %>
        none
      <% else %>
        <span
          :for={{before, view} <- Enum.zip([nil | @export.views], @export.views)}
          class="ei-export-view mt-2 block first:mt-0"
          data-view={view.view}
          data-change={view.change}
        >
          <span class="inline-flex flex-wrap items-center gap-x-2">
            <bdi class="text-fg">{view.label || view.view}</bdi>
            <span class="font-mono text-[11px] [overflow-wrap:anywhere] text-fg-tertiary">
              {view.view}
            </span>
          </span>
          <span :if={took_its_place?(before, view)} class="block">
            It is another read model than before, under the same name.
          </span>
          <span class="block">{view_said(view)}</span>
          <span :if={document_said(view.document)} class="block" data-mark="document">
            {document_said(view.document)}
          </span>
          <span
            :for={{before, value} <- Enum.zip([nil | view.fields], view.fields)}
            class="ei-export-field block pl-4"
            data-field={value.field}
            data-path={Enum.join(value.path, ".")}
            data-change={value.change}
            data-personal={to_string(value.personal)}
            data-free-text={to_string(value.free_text)}
            data-untyped-id={to_string(value.untyped_id)}
            data-widens={to_string(value.widens)}
          >
            <bdi class="text-fg">{value.label || value.field}</bdi>
            <span class="font-mono text-[11px] [overflow-wrap:anywhere] text-fg-tertiary">
              {Enum.join([value.field | value.path], ".")}
            </span>
            {value_said(value)}
            <span :if={took_its_place?(before, value)}>
              It is another value than before, under the same name.
            </span>
            <strong :if={value.personal and value.to != nil} class="block" data-mark="personal">
              The contract marks this field personal. The team of the application lets it out.
            </strong>
            <strong :if={value.free_text and value.to != nil} class="block" data-mark="free-text">
              A person writes this value, so it can hold any text, also personal data.
            </strong>
            <strong :if={value.untyped_id and value.to != nil} class="block" data-mark="untyped-id">
              The contract does not say what this identifier names. {untyped_said(value.to)}
            </strong>
          </span>
        </span>
      <% end %>
    </span>
    """
  end

  # The approver consents to it with the first view: it tells the business of the whole application,
  # not of that view alone.
  defp description_said(%{from: false, to: true}),
    do:
      "The business description of the whole application also starts to leave, with each earlier " <>
        "change of it that EHOS recorded."

  defp description_said(%{from: true, to: false}),
    do: "The business description of the application also stops leaving."

  defp description_said(_same), do: nil

  defp view_said(%{change: "starts"}), do: "Starts to leave, with these values:"
  defp view_said(%{change: "stops"}), do: "Stops leaving."
  defp view_said(%{change: "changes", fields: []}), do: "Leaves on both sides."
  defp view_said(%{change: "changes"}), do: "Leaves on both sides. These values change:"

  # `Ehos.EiExport.changes/2` gives a view or a value that stops right before the one that took its
  # place.
  defp took_its_place?(%{change: "stops", view: name}, %{change: "starts", view: name}), do: true

  defp took_its_place?(%{change: "stops", field: field, path: path}, %{
         change: "starts",
         field: field,
         path: path
       }),
       do: true

  defp took_its_place?(_before, _value), do: false

  # A recipient turns documents into statements with a language model, so this is said apart.
  defp document_said(%{from: false, to: true}),
    do: "Recipients also start to read this view as documents."

  defp document_said(%{from: true, to: false}),
    do: "Recipients stop reading this view as documents."

  defp document_said(_same), do: nil

  defp untyped_said("pseudonym"), do: "It leaves as a pseudonym."
  defp untyped_said("plain"), do: "It leaves as it is, so make sure that it names no person."

  defp value_said(%{change: "starts", to: "pseudonym"}), do: "starts to leave as a pseudonym."
  defp value_said(%{change: "starts"}), do: "starts to leave as it is."
  defp value_said(%{change: "stops"}), do: "stops leaving."
  defp value_said(%{change: "exit", to: "pseudonym"}), do: "leaves as a pseudonym, not as it is."
  defp value_said(%{change: "exit"}), do: "leaves as it is, not as a pseudonym."

  defp value_said(%{change: "personal", personal: true}),
    do: "leaves as before, and the contract now marks its field personal."

  defp value_said(%{change: "personal"}),
    do: "leaves as before, and the contract no longer marks its field personal."
end
