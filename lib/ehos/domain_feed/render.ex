defmodule Ehos.DomainFeed.Render do
  @moduledoc """
  Writes an application's graph documents as a description of its business, and what changed in
  it between two sets of them (D-EI), with `EhosContract.GraphRenderer.Business`. A behaviour, so
  that a test can make the renderer fail or run past its bound; the implementation is
  `Ehos.DomainFeed.RenderImpl`, which `Ehos.DomainFeed` takes in its `opts` as `render:`.
  """

  alias EhosContract.GraphRenderer.Business
  alias EhosContract.GraphRenderer.Business.Part

  @doc "The description of the decoded documents `documents`, in parts within `budget`."
  @callback document(documents :: [map()], budget :: Business.budget()) :: [Part.t()]

  @doc "What changed for the business from `before` to `after_documents`; `[]` when nothing did."
  @callback diff(before :: [map()], after_documents :: [map()], budget :: Business.budget()) ::
              [Part.t()]

  @doc """
  The renderer's digest, `sha256:` and 64 hex digits: the same renderer writes the same parts of
  the same documents.
  """
  @callback digest() :: String.t()
end

defmodule Ehos.DomainFeed.RenderImpl do
  @moduledoc """
  `Ehos.DomainFeed.Render` with the renderer EHOS pins. Its digest is computed over the compiled
  renderer's modules, so it moves with the pin, and not with anything else.
  """

  @behaviour Ehos.DomainFeed.Render

  alias EhosContract.GraphRenderer.{Business, Words}

  # Every module of the renderer that writes a part's text, which a test holds to what the
  # renderer's compiled code calls.
  @modules [
    Business,
    Business.Compare,
    Business.Gloss,
    Business.Items,
    Business.Pack,
    Business.Part,
    Business.Set,
    Business.Shape,
    Words
  ]

  @doc "The renderer's modules whose compiled code `digest/0` is computed over."
  @spec modules() :: [module()]
  def modules, do: @modules

  @impl true
  def document(documents, budget), do: Business.document(documents, budget)

  @impl true
  def diff(before, after_documents, budget), do: Business.diff(before, after_documents, budget)

  @impl true
  def digest do
    hash = :crypto.hash(:sha256, Enum.map(@modules, & &1.module_info(:md5)))
    "sha256:" <> Base.encode16(hash, case: :lower)
  end
end
