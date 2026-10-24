defmodule Ehos.Mail.Scrubber do
  @moduledoc """
  What an application's HTML may hold when EHOS sends it (D-140): what mail programs render, and
  nothing that runs, submits, embeds another page or reaches out on its own. Built on
  `html_sanitize_ex`'s scrubber macros, since its HTML5 scrubber keeps frames and inputs, drops a
  `cid:` image and empties a `<style>` element, and its basic one drops every style.

  - Kept: text formatting, headings, paragraphs, lists, quotes, code, tables with the layout
    attributes mail is still written with (`align`, `bgcolor`, `border`, `cellpadding`, …), links to
    `http`, `https` and `mailto`, images from `http`, `https` and `cid:` (an inline attachment), and
    inline `style` attributes, whose CSS `html_sanitize_ex` scrubs: an attribute named with a tag's
    others would pass its value as it is, so `style` is named only by the macro that scrubs it.
  - Removed: every other element, a `<style>` element included, since mail programs keep inline
    styles and many drop a stylesheet; event attributes; any other address scheme, `javascript:`
    and `data:` among them; comments and CDATA sections.
  """

  use HtmlSanitizeEx

  remove_cdata_sections_before_scrub()
  strip_comments()

  allow_tag_with_uri_attributes("a", ["href"], ["http", "https", "mailto"])
  allow_tag_with_these_attributes("a", ["name", "title"])

  allow_tag_with_uri_attributes("img", ["src"], ["http", "https", "cid"])
  allow_tag_with_these_attributes("img", ["width", "height", "alt", "title", "border"])

  allow_tag_with_these_attributes("b", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("i", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("em", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("strong", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("u", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("s", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("small", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("sub", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("sup", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("br", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("hr", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("p", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("div", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("span", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("blockquote", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("pre", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("code", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("h1", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("h2", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("h3", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("h4", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("h5", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("h6", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("ul", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("ol", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("li", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("center", ["align", "color", "face", "size"])
  allow_tag_with_these_attributes("font", ["align", "color", "face", "size"])

  allow_tag_with_these_attributes("table", [
    "align",
    "valign",
    "width",
    "height",
    "bgcolor",
    "border",
    "cellpadding",
    "cellspacing",
    "colspan",
    "rowspan"
  ])

  allow_tag_with_these_attributes("thead", [
    "align",
    "valign",
    "width",
    "height",
    "bgcolor",
    "border",
    "cellpadding",
    "cellspacing",
    "colspan",
    "rowspan"
  ])

  allow_tag_with_these_attributes("tbody", [
    "align",
    "valign",
    "width",
    "height",
    "bgcolor",
    "border",
    "cellpadding",
    "cellspacing",
    "colspan",
    "rowspan"
  ])

  allow_tag_with_these_attributes("tfoot", [
    "align",
    "valign",
    "width",
    "height",
    "bgcolor",
    "border",
    "cellpadding",
    "cellspacing",
    "colspan",
    "rowspan"
  ])

  allow_tag_with_these_attributes("tr", [
    "align",
    "valign",
    "width",
    "height",
    "bgcolor",
    "border",
    "cellpadding",
    "cellspacing",
    "colspan",
    "rowspan"
  ])

  allow_tag_with_these_attributes("td", [
    "align",
    "valign",
    "width",
    "height",
    "bgcolor",
    "border",
    "cellpadding",
    "cellspacing",
    "colspan",
    "rowspan"
  ])

  allow_tag_with_these_attributes("th", [
    "align",
    "valign",
    "width",
    "height",
    "bgcolor",
    "border",
    "cellpadding",
    "cellspacing",
    "colspan",
    "rowspan"
  ])

  allow_tags_with_style_attributes([
    "br",
    "hr",
    "a",
    "img",
    "b",
    "i",
    "em",
    "strong",
    "u",
    "s",
    "small",
    "sub",
    "sup",
    "p",
    "div",
    "span",
    "blockquote",
    "pre",
    "code",
    "h1",
    "h2",
    "h3",
    "h4",
    "h5",
    "h6",
    "ul",
    "ol",
    "li",
    "center",
    "font",
    "table",
    "thead",
    "tbody",
    "tfoot",
    "tr",
    "td",
    "th"
  ])
end
