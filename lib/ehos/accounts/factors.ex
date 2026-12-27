defmodule Ehos.Accounts.Factors do
  @moduledoc """
  How a person signed in (D-257): the kind of the first factor, the kind of the second or none,
  and when the second was given. A console session keeps them in its row, and a code for an
  application and its refresh tokens in their claims, so that whatever renews a sign-in can decide
  from them.

  The first factor is a `:password`, or the `:mailbox`, shown by a sign-in link, a reset link or an
  invitation link that EHOS mailed. A passkey alone, from the log-in page, is both: its first
  factor and its second are `:passkey`. A session, a code or a refresh token made before EHOS recorded
  factors has none: it counts as one factor.

  A sign-in just made also names what answered as its second factor, `second_id`: the id of the
  phone, the passkey or the recovery code. The session starts only while it is still the
  person's, so a removal at the same moment ends the sign-in. Nothing keeps it after the start.
  """

  @enforce_keys [:first]
  defstruct [:first, second: nil, second_at: nil, second_id: nil]

  @typedoc "The kind of a first factor."
  @type first :: :password | :mailbox | :passkey

  @typedoc "The kind of a second factor."
  @type second :: :totp | :recovery_code | :passkey

  @type t :: %__MODULE__{
          first: first() | nil,
          second: second() | nil,
          second_at: DateTime.t() | nil,
          second_id: Ecto.UUID.t() | nil
        }

  @firsts [:password, :mailbox, :passkey]
  @seconds [:totp, :recovery_code, :passkey]

  @doc "The kinds of a first factor, as `Ecto.Enum` keeps them."
  @spec firsts() :: [first()]
  def firsts, do: @firsts

  @doc "The kinds of a second factor, as `Ecto.Enum` keeps them."
  @spec seconds() :: [second()]
  def seconds, do: @seconds

  @doc "A sign-in with the first factor `first` alone."
  @spec first_only(first()) :: t()
  def first_only(first) when first in @firsts, do: %__MODULE__{first: first}

  @doc "What a sign-in made before EHOS recorded factors counts as: one factor, of no known kind."
  @spec before_recorded() :: t()
  def before_recorded, do: %__MODULE__{first: nil}

  @doc "How many factors the sign-in gave: 2 with a second factor, 1 without."
  @spec count(t()) :: 1 | 2
  def count(%__MODULE__{second: nil}), do: 1
  def count(%__MODULE__{}), do: 2

  @doc """
  The factors as the claims of a code and its refresh tokens keep them: JSON, with the second
  factor's time in Unix seconds.
  """
  @spec to_claims(t()) :: %{String.t() => String.t() | integer() | nil}
  def to_claims(%__MODULE__{first: first, second: second, second_at: second_at}) do
    %{
      "first" => first && Atom.to_string(first),
      "second" => second && Atom.to_string(second),
      "second_at" => second_at && DateTime.to_unix(second_at)
    }
  end

  @doc """
  The factors that `claims` keep, as `to_claims/1` wrote them. Claims without them, from a code or a
  refresh token made before EHOS recorded factors, or with a kind EHOS does not know, count as one
  factor.
  """
  @spec from_claims(term()) :: t()
  def from_claims(%{"first" => first, "second" => second, "second_at" => second_at}) do
    with {:ok, first} <- kind(first, @firsts),
         {:ok, second} <- kind(second, @seconds),
         {:ok, second_at} <- time(second_at, second) do
      %__MODULE__{first: first, second: second, second_at: second_at}
    else
      :error -> before_recorded()
    end
  end

  def from_claims(_none), do: before_recorded()

  defp kind(nil, _kinds), do: {:ok, nil}

  defp kind(name, kinds) when is_binary(name) do
    case Enum.find(kinds, &(Atom.to_string(&1) == name)) do
      nil -> :error
      kind -> {:ok, kind}
    end
  end

  defp kind(_other, _kinds), do: :error

  defp time(nil, nil), do: {:ok, nil}

  defp time(at, second) when is_integer(at) and not is_nil(second) do
    case DateTime.from_unix(at) do
      {:ok, at} -> {:ok, at}
      {:error, _invalid} -> :error
    end
  end

  defp time(_at, _second), do: :error
end
