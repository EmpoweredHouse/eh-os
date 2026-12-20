defmodule Ehos.Dev.EnterpriseOff do
  @moduledoc """
  Finds each `<.enterprise_off>` in a template whose `feature` is not a direct call of a function
  of `Ehos.Licensing.Features` (D-247). eh-os's Credo check reads it inside `~H`, and
  `mix ehos.gen.licensing_places --check` in each `.heex` file under `lib/`, which Credo does not
  read.

  A tag is the local form, `<.enterprise_off …>`, or the remote one,
  `<EhosWeb.LicenseComponents.enterprise_off …>`; an attribute's value in braces may hold `>`.
  """

  @tag ~r/<(?:[A-Z][\w.]*)?\.enterprise_off(?![\w-])(?:[^>{}"]|\{[^{}]*\}|"[^"]*")*>/s
  @attribute ~r/(?<![\w:-])feature=\{\s*([^{}]*?)\s*\}/
  @direct ~r/\A(Ehos\.)?(Licensing\.)?Features\.[a-z][a-z0-9_]*\(\)\z/

  @doc """
  The line of each tag in `content` whose `feature` is missing or not a direct call, counting the
  first line of `content` as `first`.
  """
  @spec refused_lines(String.t(), pos_integer()) :: [pos_integer()]
  def refused_lines(content, first \\ 1) do
    for [{start, length}] <- Regex.scan(@tag, content, return: :index),
        not direct?(binary_part(content, start, length)) do
      first + (content |> binary_part(0, start) |> String.split("\n") |> length()) - 1
    end
  end

  defp direct?(tag) do
    case Regex.run(@attribute, tag, capture: :all_but_first) do
      [expression] -> Regex.match?(@direct, expression)
      nil -> false
    end
  end
end
