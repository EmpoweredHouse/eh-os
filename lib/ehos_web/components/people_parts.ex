defmodule EhosWeb.PeopleParts do
  @moduledoc """
  The console's words for the two parts of a people agreement (`Ehos.People.Parts`, D-259), and
  the items of a menu that gives one, for the pages that name them: the people page, an
  application's environment and previews, and the preview of a deployment.
  """

  use EhosWeb, :html

  alias Ehos.People.Parts

  @doc ~s(What the parts let an application do, after "asks to" or "may".)
  @spec said(Parts.t()) :: String.t()
  def said(%Parts{list: list, checks_capabilities: check}) do
    "list #{listed(list)}" <>
      if(check, do: ", and check which of its capabilities people hold", else: "")
  end

  defp listed(:company), do: "everyone in the company"
  defp listed(:application), do: "only the people with a role in it"

  @doc """
  What to add once an agreement is given, with a space before it: an application that names no
  list asks for everyone, so an agreement to the shorter one alone gives it nothing.
  """
  @spec named_only(Parts.t()) :: String.t()
  def named_only(%Parts{list: :application}),
    do: " EHOS gives this list only to a request that names it."

  def named_only(%Parts{list: :company}), do: ""

  @doc """
  That EHOS does not answer the check yet, for a page that says it is asked or agreed, so an
  agreement is not read as an answer.
  """
  @spec check_refused(map()) :: Phoenix.LiveView.Rendered.t()
  def check_refused(assigns) do
    ~H"""
    For now, EHOS refuses the check, also when a person agreed to it.
    """
  end

  @doc "What each part lets an application learn, for whoever agrees to it."
  @spec learnt(map()) :: Phoenix.LiveView.Rendered.t()
  def learnt(assigns) do
    ~H"""
    <span class="mt-2 block">
      <strong>Everyone in the company:</strong>
      the application learns the name, email address and state of each person, and if the person has a second factor. This includes the people who use only other applications.
    </span>
    <span class="mt-2 block">
      <strong>Only the people with a role in it:</strong>
      the application learns the name, email address and state of these people only. If it has the id of another person, it can still read that person.
    </span>
    <span class="mt-2 block">
      <strong>The check:</strong>
      the application learns which of its capabilities each person holds. The audit record does not keep the answers.
      <.check_refused />
    </span>
    """
  end

  attr :id, :string, required: true, doc: "the start of each item's id"
  attr :menu, :string, required: true, doc: "the id of the `actions_menu/1` that holds the items"
  attr :bound, Parts, default: nil, doc: "what is asked, or nil where nothing bounds it"
  attr :agreed, Parts, default: nil, doc: "what stands now, which is not offered again"
  attr :confirm, :string, default: nil, doc: "asked before the list is lowered from everyone"
  attr :rest, :global, doc: "the event, as `phx-click`, and the `phx-value-*` that name the place"

  @doc """
  An item for each agreement a person can give: every combination of the two parts, no wider than
  `bound`, but the one that stands.
  """
  @spec agree_items(map()) :: Phoenix.LiveView.Rendered.t()
  def agree_items(assigns) do
    assigns = assign(assigns, :offered, offered(assigns.bound, assigns.agreed))

    ~H"""
    <button
      :for={parts <- @offered}
      type="button"
      id={"#{@id}-#{key(parts)}"}
      popovertarget={"#{@menu}-menu"}
      popovertargetaction="hide"
      phx-value-list={parts.list}
      phx-value-capabilities={Parts.to_map(parts).capabilities}
      data-confirm={if lowers?(@agreed, parts), do: @confirm}
      class={menu_item_class()}
      {@rest}
    >
      <.icon name={item_icon(parts)} class="size-4" /> {item(parts)}
    </button>
    """
  end

  @doc "The agreements a person can give: no wider than `bound`, and not the one that stands."
  @spec offered(Parts.t() | nil, Parts.t() | nil) :: [Parts.t()]
  def offered(bound, agreed) do
    Enum.filter(Parts.all(), fn parts ->
      parts != agreed and (is_nil(bound) or Parts.within?(parts, bound))
    end)
  end

  defp lowers?(%Parts{list: :company}, %Parts{list: :application}), do: true
  defp lowers?(_agreed, _parts), do: false

  defp key(%Parts{list: list, checks_capabilities: check}),
    do: if(check, do: "#{list}-check", else: "#{list}")

  defp item_icon(%Parts{list: :company}), do: "hero-user-group"
  defp item_icon(%Parts{list: :application}), do: "hero-user"

  defp item(%Parts{list: list, checks_capabilities: check}),
    do: "Agree to #{short(list)}#{if check, do: " and the check"}"

  defp short(:company), do: "everyone"
  defp short(:application), do: "people with a role only"
end
