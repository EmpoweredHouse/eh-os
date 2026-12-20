defmodule Ehos.Dev.EnterpriseOff do
  @moduledoc """
  Finds each `<.enterprise_off>` in a template whose `feature` is not a direct call of a function
  of `Ehos.Licensing.Features` (D-247). eh-os's Credo check reads it inside `~H`, and
  `mix ehos.gen.licensing_places --check` in each `.heex` file under `lib/`, which Credo does not
  read.

  A tag is the local form, `<.enterprise_off …>`, or the remote one,
  `<EhosWeb.LicenseComponents.enterprise_off …>`; an attribute's value in braces may hold `>`. A
  tag this module cannot read, such as one with braces inside an attribute's braces, is refused,
  and so is a tag with dynamic attributes (`{@rest}`), which can replace `feature`.
  """

  @opening ~r/<(?:[A-Z][\w.]*)?\.enterprise_off(?![\w-])/
  @tag ~r/\G<(?:[A-Z][\w.]*)?\.enterprise_off(?![\w-])(?:[^>{}"]|\{[^{}]*\}|"[^"]*")*>/s
  @string ~r/"[^"]*"/
  @dynamic ~r/\s\{/
  @attribute ~r/(?<![\w:-])feature=\{\s*([^{}]*?)\s*\}/
  @direct ~r/\A(Ehos\.)?(Licensing\.)?Features\.[a-z][a-z0-9_]*\(\)\z/

  @doc """
  The line of each tag in `content` whose `feature` is missing or not a direct call, counting the
  first line of `content` as `first`.
  """
  @spec refused_lines(String.t(), pos_integer()) :: [pos_integer()]
  def refused_lines(content, first \\ 1) do
    for [{start, _length}] <- Regex.scan(@opening, content, return: :index),
        not direct?(Regex.run(@tag, content, offset: start)) do
      first + (content |> binary_part(0, start) |> String.split("\n") |> length()) - 1
    end
  end

  # The attributes' text with each quoted value emptied, so a `feature=` inside one is not read.
  defp direct?([tag]) do
    attributes = Regex.replace(@string, tag, ~s(""))

    case Regex.run(@attribute, attributes, capture: :all_but_first) do
      [expression] -> Regex.match?(@direct, expression) and not Regex.match?(@dynamic, attributes)
      nil -> false
    end
  end

  defp direct?(nil), do: false
end
