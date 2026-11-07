defprotocol Ehos.Authority.Holder do
  @moduledoc """
  A principal that role bindings are bound to: a person or an agent (D-37, D-47).

  `Ehos.Authority` reads a holder's role bindings and asks the holder's context two things about
  it: which of its role bindings count, and which person owns it. Each context implements this
  protocol for its own struct, so `Ehos.Authority` names no context above it.
  """

  @doc "The id of the holder's principal, which its role bindings name."
  @spec id(t()) :: Ecto.UUID.t()
  def id(holder)

  @doc """
  Narrows `bindings`, a query of the holder's role bindings, to those that count now. A disabled
  person's role bindings stay but count for nothing until they are enabled again; an agent's all
  count, and its owner is asked apart (`owner/1`).
  """
  @spec counting(t(), Ecto.Query.t()) :: Ecto.Query.t()
  def counting(holder, bindings)

  @doc """
  The person who owns the holder, with only the id set, or `nil` for a person: an agent holds a
  capability only where its owner holds it too (D-47).
  """
  @spec owner(t()) :: t() | nil
  def owner(holder)
end
