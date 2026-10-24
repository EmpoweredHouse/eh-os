defmodule Ehos.Mail.Scrubber do
  @moduledoc """
  What an application's HTML may hold when EHOS sends it (D-140): what mail programs render, and
  nothing that runs, submits, embeds another page or reaches out on its own. Built on
  `html_sanitize_ex`'s scrubber macros, since its HTML5 scrubber keeps frames and inputs, drops a
  `cid:` image and empties a `<style>` element, and its basic one drops every style.

  - Kept: text formatting, headings, paragraphs, lists, quotes, code, tables with the layout
    attributes mail is still written with (`align`, `bgcolor`, `border`, `cellpadding`, …), links to
    `http`, `https` and `mailto`, images from `http`, `https` and `cid:` (an inline attachment), and
    inline `style` attributes, whose CSS is scrubbed too.
  - Removed: every other element, a `<style>` element included, since mail programs keep inline
    styles and many drop a stylesheet; event attributes; any other address scheme, `javascript:`
    and `data:` among them; comments and CDATA sections.
  """

  use HtmlSanitizeEx

  remove_cdata_sections_before_scrub()
  strip_comments()

  allow_tag_with_uri_attributes("a", ["href"], ["http", "https", "mailto"])
  allow_tag_with_these_attributes("a", ["name", "title", "style"])

  allow_tag_with_uri_attributes("img", ["src"], ["http", "https", "cid"])
  allow_tag_with_these_attributes("img", ["width", "height", "alt", "title", "border", "style"])

  allow_tag_with_these_attributes("b", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("i", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("em", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("strong", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("u", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("s", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("small", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("sub", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("sup", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("br", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("hr", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("p", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("div", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("span", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("blockquote", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("pre", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("code", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("h1", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("h2", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("h3", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("h4", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("h5", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("h6", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("ul", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("ol", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("li", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("center", ["style", "align", "color", "face", "size"])
  allow_tag_with_these_attributes("font", ["style", "align", "color", "face", "size"])

  allow_tag_with_these_attributes("table", [
    "style",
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
    "style",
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
    "style",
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
    "style",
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
    "style",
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
    "style",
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
    "style",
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
