defmodule EhosWeb.EnterpriseRequired do
  @moduledoc """
  The sentence for an Enterprise feature that is off (D-247), the same in the console and in
  EHOS's API: why the feature is off, from its state and date, then what to do, which depends on
  whether the reader may install a license (`Ehos.Licensing.manages?/1`). `docs/refusals.md`
  holds these sentences under `enterprise_required`.
  """

  alias Ehos.Licensing

  @doc """
  The sentence for `refused` (`t:Ehos.Licensing.enterprise_required/0`), for a reader who may
  install a license when `manages?` is true. The License page is named in words; the console
  makes it a link.
  """
  @spec sentence(Licensing.enterprise_required(), boolean()) :: String.t()
  def sentence(refused, manages?) do
    [why(refused), next(refused.state, manages?)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  @doc "Why the feature in `refused` is off: the first sentence, before what to do."
  @spec why(Licensing.enterprise_required()) :: String.t()
  def why(%{state: :not_licensed, label: label}),
    do: "#{label} is an Enterprise feature, and the license in force does not turn it on."

  def why(%{state: :starts_later, label: label, date: date}),
    do:
      "#{label} is an Enterprise feature, and the Enterprise license that turns it on starts on #{day(date)}."

  def why(%{state: :lapsed, label: label, date: date}),
    do:
      "The Enterprise license ended on #{day(date)}, so #{in_sentence(label)} adds nothing new. What it set up still holds."

  @doc """
  What to do about a feature in `state`, for a reader who may install a license when `manages?`
  is true; `nil` while a license that turns it on is only waiting for its start.
  """
  @spec next(:not_licensed | :starts_later | :lapsed, boolean()) :: String.t() | nil
  def next(:not_licensed, true = _manages?),
    do:
      "Install an Enterprise license that names it on the License page, or with `ehosctl license install <file>`."

  def next(:not_licensed, false = _manages?),
    do: "Ask an administrator of EHOS for an Enterprise license that names it."

  def next(:starts_later, _manages?), do: nil

  def next(:lapsed, manages?), do: renew(manages?)

  @doc """
  What to do once an Enterprise license has ended, for a reader who may install a license when
  `manages?` is true.
  """
  @spec renew(boolean()) :: String.t()
  def renew(true = _manages?),
    do:
      "Install a new Enterprise license on the License page, or with `ehosctl license install <file>`."

  def renew(false = _manages?), do: "Ask an administrator of EHOS for a new Enterprise license."

  defp day(date), do: Calendar.strftime(date, "%-d %B %Y")

  @doc """
  A feature's `label` inside a sentence: in lower case at its start, unless its first word is an
  abbreviation.
  """
  @spec in_sentence(String.t()) :: String.t()
  def in_sentence(<<first::utf8, second::utf8, _::binary>> = label)
      when first in ?A..?Z and second in ?A..?Z,
      do: label

  def in_sentence(<<first::utf8, rest::binary>>) when first in ?A..?Z,
    do: <<first + 32::utf8, rest::binary>>

  def in_sentence(label), do: label
end
