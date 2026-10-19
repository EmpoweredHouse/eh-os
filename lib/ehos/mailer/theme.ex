defmodule Ehos.Mailer.Theme do
  @moduledoc """
  The design system's tokens as EHOS's mail uses them (D-122): the light theme's values, from the
  stylesheet read when EHOS compiles, `priv/mail/colors_and_type.css`, a copy of `ehos_design`'s file that a test
  holds equal to the package's (D-72).

  Mail programs ignore custom properties, so each value is resolved here: a `var(…)` to what it
  names, and a colour given as `rgba(…)` to the solid colour it makes over the canvas, which
  Outlook needs.
  """

  @source Path.expand("../../../priv/mail/colors_and_type.css", __DIR__)
  @external_resource @source

  @typedoc "A token's resolved value, as CSS a mail program reads: `#1B1813`, `16px`, a font stack."
  @type value :: String.t()

  # The token each key is read from, as the design system names it.
  @names %{
    canvas: "canvas",
    surface: "surface-3",
    border: "border-soft",
    text_primary: "text-primary",
    text_secondary: "text-secondary",
    text_tertiary: "text-tertiary",
    accent_ink: "accent-ink",
    lime: "lime",
    on_accent: "on-accent",
    sans: "sans",
    mono: "mono",
    h3_size: "h3-size",
    h3_track: "h3-track",
    h3_lh: "h3-lh",
    body_size: "body-size",
    body_track: "body-track",
    body_lh: "body-lh",
    caption_size: "caption-size",
    caption_lh: "caption-lh",
    eyebrow_size: "eyebrow-size",
    eyebrow_track: "eyebrow-track",
    record_size: "record-size",
    radius_sm: "radius-sm",
    radius_lg: "radius-lg"
  }

  @doc """
  The declarations of a stylesheet's block whose selector is `selector`, exactly as written
  (`:root`, `[data-theme="light"]`), by name without the leading `--`; comments are dropped.
  """
  @spec declarations(String.t(), String.t()) :: %{String.t() => String.t()}
  def declarations(css, selector) do
    css = Regex.replace(~r{/\*.*?\*/}s, css, "")
    [_before, block | _] = String.split(css, "\n" <> selector <> " {", parts: 2)
    [body | _] = String.split(block, "\n}", parts: 2)

    ~r/--([a-z0-9-]+)\s*:\s*([^;]+);/
    |> Regex.scan(body, capture: :all_but_first)
    |> Map.new(fn [name, value] -> {name, String.trim(value)} end)
  end

  @doc """
  The light theme's tokens from the stylesheet `css`: `[data-theme="light"]`'s declarations over
  `:root`'s, each resolved for mail.
  """
  @spec light(String.t()) :: %{atom() => value()}
  def light(css) do
    tokens = Map.merge(declarations(css, ":root"), declarations(css, ~s([data-theme="light"])))
    canvas = resolve(tokens, "canvas")

    Map.new(@names, fn {key, name} -> {key, tokens |> resolve(name) |> solid(canvas)} end)
  end

  defp resolve(tokens, name) do
    case Map.fetch!(tokens, name) do
      "var(--" <> rest -> resolve(tokens, String.trim_trailing(rest, ")"))
      value -> value
    end
  end

  # An `rgba(r, g, b, a)` laid over `background`, a `#RRGGBB`, as the solid colour it shows.
  defp solid("rgba(" <> rest, "#" <> background) do
    [r, g, b, a] =
      rest |> String.trim_trailing(")") |> String.split(",") |> Enum.map(&String.trim/1)

    alpha = parse_number(a)
    {:ok, <<br, bg, bb>>} = Base.decode16(background, case: :mixed)

    [{r, br}, {g, bg}, {b, bb}]
    |> Enum.map(fn {top, under} ->
      round(String.to_integer(top) * alpha + under * (1 - alpha))
    end)
    |> then(&("#" <> Base.encode16(:binary.list_to_bin(&1))))
  end

  defp solid(value, _background), do: value

  defp parse_number(text) do
    {number, ""} = Float.parse(text)
    number
  end

  @css File.read!(@source)

  @doc "The tokens the mail's layout uses, resolved from the copy of `ehos_design`'s file."
  @spec tokens() :: %{atom() => value()}
  def tokens, do: light(@css)
end
