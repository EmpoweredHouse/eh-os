defmodule Ehos.Mail do
  @moduledoc """
  Sends an application's workload's mail through EHOS, as itself, over the installation's relay
  (D-140), as far as its mail agreement allows (`Ehos.Mail.Agreements.sending/2`).

  `send_mail/2` takes what `POST /api/v1/mail` was given, and:

  1. refuses anyone but a workload, an installation without SMTP (`:mail_disabled`), and a workload
     with no mail agreement in force (`:not_agreed`);
  2. reads the message, refusing every reason at once (`:invalid`): at most 50 recipients, each a
     person's id or an address; a subject of at most 255 characters on one line; a text; an HTML
     part, sent as the application wrote it, or, with `verify_html`, refused when it holds what
     could run, submit or reach outside the web; text and HTML together at most 512 KB; a reply address;
     the ids of the messages it answers, at most 20 of each; and at most 20 attachments, 10 MB
     together once decoded, each a file name cut to its last path segment, a content type and its
     content in base64, inline with a content id
     for an image the HTML shows; an executable or a script, by its name, its type or its first
     bytes, a ZIP archive with an encrypted entry, and a 7z or RAR archive, which EHOS cannot look
     into, are refused;
  3. holds it to the level in force (`:beyond_agreement`): at `internal` every recipient and a
     reply address are people in EHOS's directory, or a reply address is in an agreed reply domain;
     a person disabled, or an id that names no one, is refused at any level. Nothing is sent when
     anything is refused;
  4. counts the messages against the workload's day (`:too_many_messages`);
  5. sends one message to each recipient, so none sees another's address, from `MAIL_FROM` under
     the application's name, with a `Message-ID` under `MAIL_FROM`'s domain and headers that name
     the application and the environment; and answers, for each, whether the relay took it, its
     `message_id`, and the relay's own answer as it wrote it.

  A call named by an `Idempotency-Key` (`Ehos.Mail.IdempotencyKeys`) takes the key between
  3 and 4. While the key is remembered, 24 hours, a repeat with the same body sends nothing and is
  answered the first call's results; one with another body is refused
  (`:idempotency_key_reused`), and so is one while the first sends (`:idempotency_key_in_progress`)
  or after it never ended (`:idempotency_key_abandoned`). A call refused at 4 gives the key back.

  Every call is recorded as `mail.send`, sent or refused, but a repeat answered with what its
  key's first call sent, which decides nothing new, with the level, how many recipients,
  people by their ids and the domains of addresses, how many attachments, their types and size,
  and how many the relay took: never the subject, a body, a reply address, an address or a file's
  name or content. A workload's refused calls are rows up to 60 a minute, and past that are
  refused unrecorded, counted only in EHOS's own logs.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Deployments,
      Ehos.Environments,
      Ehos.Mailer,
      Ehos.Principals,
      Ehos.RateLimit,
      Ehos.Repo,
      Ehos.Workloads
    ],
    exports: [Agreement, Agreements, IdempotencyKeys]

  import Ecto.Query, only: [from: 2]
  import Swoosh.Email, except: [from: 2]

  require Logger

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Environments.Environment
  alias Ehos.Mail.Agreements
  alias Ehos.Mail.IdempotencyKeys
  alias Ehos.Mailer
  alias Ehos.Mailer.Delivery
  alias Ehos.Repo
  alias Ehos.Workloads.Workload

  @max_recipients 50
  @max_subject 255
  @max_body 512 * 1024
  @max_ids 20
  @max_attachments 20
  @attachment_bytes 10 * 1024 * 1024

  # The extensions Google Workspace refuses as executables and scripts, and the content types and
  # first bytes that say a file is one: a program sent under the company's address is refused,
  # whatever the relay would do with it.
  @executables ~w(ade adp apk appx appxbundle bat cab chm cmd com cpl diagcab diagcfg diagpack dll
                  dmg ex ex_ exe hta img ins iso isp jar jnlp js jse lib lnk mde msc msi msix
                  msixbundle msp mst nsh pif ps1 scr sct shb sys vb vbe vbs vhd vxd wsc wsf wsh xll)
  @executable_types ~w(application/x-msdownload application/x-msdos-program application/x-ms-installer
                       application/x-msi application/vnd.microsoft.portable-executable
                       application/x-executable application/x-sh application/x-bat
                       application/javascript application/x-javascript text/javascript
                       application/java-archive application/vnd.android.package-archive
                       application/x-apple-diskimage application/x-iso9660-image application/hta)

  # D-140: how many messages a workload may send in a day, counted on each node as every limit is
  # (`Ehos.RateLimit`).
  @messages_per_day 1000
  @day_ms 86_400_000

  # An address as a person writes one: a local part of RFC 5322's atom characters and dots, ASCII
  # alone, and a domain of DNS labels ending in letters. Mail programs take more; a workload sends
  # no more.
  @address ~r/\A[A-Za-z0-9!#$%&'*+\/=?^_`{|}~.-]{1,64}@([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}\z/i
  # A message id as RFC 5322 writes it, without the obsolete forms: dot-atom text on each side of
  # its `@`.
  @message_id ~r/\A<[A-Za-z0-9!#$%&'*+\/=?^_`{|}~.-]{1,200}@[A-Za-z0-9!#$%&'*+\/=?^_`{|}~.-]{1,200}>\z/
  # A header line is at most 998 characters (RFC 5322 §2.1.1); `References: ` and its ids fit in one.
  @max_ids_length 980
  # How long the relay has for each message, and for all of a call's: past either, the message is
  # not sent, and said so, rather than holding the request while the relay is slow.
  @send_timeout_ms 30_000
  @send_budget_ms 120_000

  @typedoc "What one recipient came to: sent, its id and the relay's answer, or why not."
  @type result :: %{
          required(:to) => map(),
          required(:sent) => boolean(),
          required(:message_id) => String.t(),
          optional(:relay_response) => String.t() | nil,
          optional(:reason) => String.t()
        }

  @typedoc "Why a call is refused; recorded with its reasons where it has them, up to D-145's bound."
  @type refusal ::
          :forbidden
          | :mail_disabled
          | :not_agreed
          | :invalid
          | :beyond_agreement
          | :too_many_messages
          | :idempotency_key_reused
          | :idempotency_key_in_progress
          | :idempotency_key_abandoned

  @doc """
  Sends what `params` asks, as the workload of `scope`. Returns each recipient's result in the
  order given, or the refusal with the reasons for it, each naming the path of the value it is
  about.

  `idempotency_key:` names the call (D-147). A call D-140's checks pass takes the key; while it is
  remembered, a repeat with the same body sends nothing and is answered the first call's results,
  and one with another body, or while the first sends or after it was abandoned, is refused.
  """
  @spec send_mail(Scope.t() | nil, map(), keyword()) ::
          {:ok, [result()]} | {:error, refusal(), [String.t()]}
  def send_mail(scope, params, opts \\ [])

  def send_mail(%Scope{person: nil, workload: %Workload{} = workload} = scope, params, opts)
      when is_map(params) do
    entry = [
      scope: {:application, workload.application_id, workload.environment_id},
      subject_id: workload.id
    ]

    key = Keyword.get(opts, :idempotency_key)

    with :ok <- key_valid(key),
         :ok <- mailing(),
         {:ok, reach} <- agreed(workload),
         {:ok, message} <- read(params, @attachment_bytes),
         {:ok, recipients, reply_to} <- within(message, reach),
         {:ok, claim} <- claimed(workload, key, params, message, recipients),
         :ok <- released(counted(workload, length(recipients)), claim) do
      # What raises before any message is tried, reading the application or the sender, gives
      # the key back, since nothing was sent.
      sender =
        try do
          sender(workload)
        rescue
          exception ->
            _ = released(:raised, claim)
            reraise exception, __STACKTRACE__
        end

      # Each message is tried apart, and one that fails or raises is said not sent, so what was
      # sent is always answered and recorded.
      results = deliver(sender, message, recipients, reply_to)

      details =
        reach.level
        |> recorded(recipients, results)
        |> Map.merge(attachments_recorded(message.attachments))

      # What was sent is kept with the key, and recorded even when keeping it raises: a key
      # left unfinished is answered abandoned, while a record lost would hide messages sent.
      :ok =
        try do
          finished(claim, results)
        after
          _event = Audit.allowed!(scope, "mail.send", Keyword.put(entry, :details, details))
        end

      {:ok, results}
    else
      # D-147: a repeat of a call that ended decides nothing new, so it is answered, not recorded.
      {:repeated, results} ->
        {:ok, results}

      # D-145, #1000: a workload looping on a message it may not send is a row up to the bound,
      # counted apart for each reason, so 60 malformed calls do not hide one beyond its agreement.
      {:error, reason, reasons} = refused ->
        _event =
          if Audit.recordable?(["mail_refused:#{reason}:workload:#{workload.id}"]) do
            Audit.refused(
              scope,
              "mail.send",
              reason,
              entry ++ [details: %{"reasons" => Enum.map(reasons, &Audit.given/1)}]
            )
          end

        refused
    end
  end

  def send_mail(scope, _params, _opts) do
    _event = Audit.refused(scope, "mail.send", :forbidden)
    {:error, :forbidden, ["only an application's workload sends mail through EHOS"]}
  end

  # D-147: 1 to 255 visible ASCII characters, taken as given.
  defp key_valid(nil), do: :ok

  defp key_valid(key) when is_binary(key) do
    if key =~ ~r/\A[\x21-\x7E]{1,255}\z/,
      do: :ok,
      else: {:error, :invalid, ["Idempotency-Key: must be 1 to 255 visible ASCII characters"]}
  end

  defp key_valid(_key),
    do: {:error, :invalid, ["Idempotency-Key: must be given once, as a string"]}

  # D-147: the call takes its key once D-140's checks pass, or is answered what an earlier call
  # with it came to. The digest is of the message as read, in RFC 8785's form as D-38's of a
  # manifest, so the same JSON in another order is the same message, and what EHOS does not read
  # is no part of it. Each attachment counts by its own SHA-256: encoding 13 MB of base64 took
  # four seconds, a repeat's as well; text and HTML, up to 512 KB, a tenth of one.
  defp claimed(_workload, nil, _params, _message, _recipients), do: {:ok, nil}

  defp claimed(%Workload{id: id}, key, params, message, recipients) do
    digest = :crypto.hash(:sha256, Jcs.encode(digested(params, message)))

    case IdempotencyKeys.claim(id, key, digest) do
      {:claimed, claim} ->
        {:ok, claim}

      {:done, results} ->
        {:repeated, repeated(results, recipients)}

      :reused ->
        {:error, :idempotency_key_reused,
         ["Idempotency-Key: was used in the last 24 hours for another message"]}

      :in_progress ->
        {:error, :idempotency_key_in_progress,
         ["Idempotency-Key: the call that used it first is still sending"]}

      :abandoned ->
        {:error, :idempotency_key_abandoned,
         [
           "Idempotency-Key: the call that used it first never ended, and EHOS does not know " <>
             "which of its messages were sent"
         ]}
    end
  end

  defp digested(params, message) do
    pair = fn {kind, value} -> %{Atom.to_string(kind) => value} end

    %{
      "to" => Enum.map(message.to, pair),
      "reply_to" => message.reply_to && pair.(message.reply_to),
      "subject" => message.subject,
      "text" => sha256(message.text),
      "html" => message.html && sha256(message.html),
      "verify_html" => params["verify_html"] == true,
      "in_reply_to" => message.in_reply_to,
      "references" => message.references,
      "attachments" =>
        Enum.map(message.attachments, fn file ->
          %{
            "filename" => file.filename,
            "content_type" => file.content_type,
            "sha256" => sha256(file.data),
            "inline" => file.inline,
            "content_id" => file.cid
          }
        end)
    }
  end

  defp sha256(data), do: Base.encode16(:crypto.hash(:sha256, data), case: :lower)

  defp released(:ok, _claim), do: :ok
  defp released(refused, nil), do: refused

  defp released(refused, claim) do
    :ok = IdempotencyKeys.release(claim)
    refused
  end

  # What each recipient came to is kept without the recipient, which a repeat, whose message the
  # digest shows is the same, gives again; the relay's answer is kept as it wrote it, an address
  # it names included, for the key's day.
  defp finished(nil, _results), do: :ok

  defp finished(claim, results),
    do: IdempotencyKeys.finish(claim, Enum.map(results, &Map.delete(&1, :to)))

  defp repeated(kept, recipients) do
    Enum.zip_with(kept, recipients, fn result, {{kind, value}, _address} ->
      result
      |> Map.take(~w(sent message_id relay_response reason))
      |> Map.new(fn {name, value} -> {String.to_existing_atom(name), value} end)
      |> Map.put(:to, %{Atom.to_string(kind) => value})
    end)
  end

  defp mailing do
    if Mailer.enabled?(),
      do: :ok,
      else: {:error, :mail_disabled, ["this installation sends no mail"]}
  end

  defp agreed(%Workload{application_id: application_id, environment_id: environment_id}) do
    case Agreements.sending(application_id, environment_id) do
      {:ok, reach} ->
        {:ok, reach}

      :none ->
        {:error, :not_agreed,
         [
           "no mail agreement is given for this application in this environment, or no active " <>
             "deployment of it here asks for mail"
         ]}
    end
  end

  @doc """
  The most bytes `POST /api/v1/mail` reads (`EhosWeb.Plugs.Parsers`): the attachments in base64,
  text and HTML as JSON may escape them, and room for the rest.
  """
  @spec max_body_bytes() :: pos_integer()
  def max_body_bytes, do: div(@attachment_bytes * 4, 3) + 6 * @max_body + 1024 * 1024

  @doc """
  The most words of heap the JSON of `POST /api/v1/mail` may take while it is decoded
  (`EhosWeb.Plugs.Parsers`), past Plug's default of 4 million: 16 for each byte of text and HTML,
  which JSON may escape one character at a time, and one for every 8 bytes of the most it reads. A
  message this module takes, escaped throughout, needs about 7 million.
  """
  @spec max_parse_heap_words() :: pos_integer()
  def max_parse_heap_words, do: 16 * @max_body + div(max_body_bytes(), 8)

  # What the message asks, every reason it is refused for at once.
  defp read(params, attachment_bytes) do
    {to, to_reasons} = recipients(params["to"])
    {reply_to, reply_reasons} = reply_to(params["reply_to"])
    {attachments, attachment_reasons} = attachments(params["attachments"], attachment_bytes)

    reasons =
      to_reasons ++
        reply_reasons ++
        subject_reasons(params["subject"]) ++
        body_reasons(params["text"], params["html"]) ++
        ids_reasons("in_reply_to", params["in_reply_to"]) ++
        ids_reasons("references", params["references"]) ++
        attachment_reasons ++
        inline_reasons(attachments, params["html"])

    # The HTML is verified only once it is within the limit: reading it costs time.
    reasons =
      if reasons == [],
        do: verify_reasons(params["verify_html"], params["html"]),
        else: reasons

    case reasons do
      [] ->
        {:ok,
         %{
           to: to,
           reply_to: reply_to,
           subject: params["subject"],
           text: params["text"],
           html: html(params["html"]),
           in_reply_to: params["in_reply_to"] || [],
           references: params["references"] || [],
           attachments: attachments
         }}

      reasons ->
        {:error, :invalid, reasons}
    end
  end

  defp recipients(to) when is_list(to) and to != [] and length(to) <= @max_recipients do
    to
    |> Enum.with_index()
    |> Enum.map(fn {recipient, index} -> recipient(recipient, "to[#{index}]") end)
    |> Enum.reduce({[], []}, fn
      {:ok, recipient}, {ok, reasons} -> {[recipient | ok], reasons}
      {:error, reason}, {ok, reasons} -> {ok, [reason | reasons]}
    end)
    |> then(fn {ok, reasons} -> {Enum.reverse(ok), Enum.reverse(reasons)} end)
  end

  defp recipients(_to),
    do: {[], ["to: must list from 1 to #{@max_recipients} recipients"]}

  defp reply_to(nil), do: {nil, []}

  defp reply_to(reply_to) do
    case recipient(reply_to, "reply_to") do
      {:ok, recipient} -> {recipient, []}
      {:error, reason} -> {nil, [reason]}
    end
  end

  # A recipient names a person by their id, or an address; never both.
  defp recipient(%{"person" => id} = recipient, path)
       when map_size(recipient) == 1 and is_binary(id) and byte_size(id) == 36 do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> {:ok, {:person, String.downcase(id)}}
      :error -> {:error, "#{path}.person: a person is named by their id"}
    end
  end

  defp recipient(%{"address" => address} = recipient, path)
       when map_size(recipient) == 1 and is_binary(address) do
    if byte_size(address) <= 254 and Regex.match?(@address, address),
      do: {:ok, {:address, lowercase_domain(address)}},
      else: {:error, "#{path}.address: must be an address such as client@example.org"}
  end

  defp recipient(_recipient, path),
    do: {:error, "#{path}: must be {\"person\": id} or {\"address\": address}"}

  defp lowercase_domain(address) do
    [local, domain] = String.split(address, "@", parts: 2)
    local <> "@" <> String.downcase(domain)
  end

  # One line, since a line break in a header would start another header.
  defp subject_reasons(subject) when is_binary(subject) do
    cond do
      subject == "" or String.length(subject) > @max_subject ->
        ["subject: must be from 1 to #{@max_subject} characters"]

      String.match?(subject, ~r/[\x00-\x1f\x7f]/) ->
        ["subject: must be one line, with no control character"]

      true ->
        []
    end
  end

  defp subject_reasons(_subject), do: ["subject: is required, a string"]

  defp body_reasons(text, html) do
    cond do
      not is_binary(text) or text == "" -> ["text: is required, the message as plain text"]
      not (is_nil(html) or is_binary(html)) -> ["html: must be a string"]
      true -> encoding_reasons(text, html || "")
    end
  end

  defp encoding_reasons(text, html) do
    cond do
      not (String.valid?(text) and String.valid?(html)) ->
        ["text, html: must be UTF-8"]

      byte_size(text) + byte_size(html) > @max_body ->
        ["text, html: must be at most #{div(@max_body, 1024)} KB together"]

      true ->
        []
    end
  end

  # D-140: an inline file is shown by the HTML; a message without it would carry a file no one
  # sees, since a mail program shows inline parts only in the HTML.
  defp inline_reasons(attachments, html) do
    if Enum.any?(attachments, & &1.inline) and html(html) == nil,
      do: ["attachments: an inline file needs html that shows it"],
      else: []
  end

  # Empty HTML is none: the text is the message. Any other is sent as the application wrote it
  # (D-140, amended by #1023): what a mail program renders of it is the mail program's to decide.
  defp html(html) when is_binary(html) do
    if String.trim(html) == "", do: nil, else: html
  end

  defp html(_none), do: nil

  # #1023: on the application's request, `"verify_html": true`, its HTML is refused when it holds
  # what could run, submit or reach outside the web when a mail program honours it: a script, a
  # form, a frame, an object, a <base>, a <meta> that refreshes or sets a cookie, an event
  # attribute, or an address in an attribute or a stylesheet whose scheme is not one a message
  # needs (a UNC path included, which Outlook for Windows may open over SMB). The HTML is never
  # changed: it is sent as written or not at all.
  #
  # It is read as a browser reads it, with LazyHTML's HTML5 parser, so markup a browser runs cannot
  # hide from the check in what another parser takes for a comment or an attribute's text. The
  # text of every comment is read as HTML too, since Outlook for Windows renders what its
  # conditional comments hold. At most @max_verify_reasons reasons are gathered, in one pass.
  @verified_elements ~w(script form iframe frame frameset object embed applet base)
  @address_attributes ~w(href src action formaction background poster data xlink:href dynsrc
                         lowsrc cite longdesc codebase classid archive profile icon manifest usemap)
  @animations ~w(set animate animatemotion animatetransform)
  @address_schemes ~w(http https mailto tel cid)
  @max_verify_reasons 20

  defp verify_reasons(nil, _html), do: []
  defp verify_reasons(false, _html), do: []

  defp verify_reasons(true, html) when is_binary(html) do
    html
    |> verify_document([], 0)
    |> Enum.reverse()
    |> Enum.uniq()
    |> Enum.take(@max_verify_reasons)
    |> Enum.map(&("html: " <> &1))
  end

  defp verify_reasons(true, _no_html), do: []
  defp verify_reasons(_other, _html), do: ["verify_html: must be true or false"]

  # The comments' text is read once more as HTML, all of it in one document, and no deeper.
  defp verify_document(html, found, depth) do
    {found, comments} =
      html
      |> LazyHTML.from_document()
      |> LazyHTML.to_tree()
      |> verify_nodes({found, []})

    if comments == [] or depth > 0,
      do: found,
      else: comments |> Enum.reverse() |> Enum.join("\n") |> verify_document(found, depth + 1)
  end

  defp verify_nodes(_nodes, {found, _comments} = acc) when length(found) >= @max_verify_reasons,
    do: acc

  defp verify_nodes([], acc), do: acc

  defp verify_nodes([{:comment, text} | rest], {found, comments}),
    do: verify_nodes(rest, {found, [text | comments]})

  defp verify_nodes([{tag, attributes, children} | rest], {found, comments})
       when is_binary(tag) do
    found = Enum.reverse(element_reasons(tag, attributes, children), found)
    verify_nodes(rest, verify_nodes(children, {found, comments}))
  end

  defp verify_nodes([_text | rest], acc), do: verify_nodes(rest, acc)

  defp element_reasons(tag, attributes, children) do
    tag = String.downcase(tag)

    element =
      if tag in @verified_elements or (tag == "meta" and refreshes?(attributes)),
        do: ["has a <#{tag}>"],
        else: []

    stylesheet =
      if tag == "style",
        do: children |> Enum.filter(&is_binary/1) |> Enum.join() |> style_reasons(),
        else: []

    element ++ stylesheet ++ Enum.flat_map(attributes, &attribute_reasons(tag, &1))
  end

  defp attribute_reasons(tag, {name, value}) do
    name = String.downcase(name)

    cond do
      String.starts_with?(name, "on") ->
        ["has an event attribute, #{name}"]

      name in @address_attributes ->
        address_reasons(name, value)

      name in ["srcset", "imagesrcset"] ->
        srcset_reasons(name, value)

      name == "ping" ->
        value |> String.split() |> Enum.flat_map(&address_reasons(name, &1))

      name == "style" ->
        style_reasons(value)

      tag in @animations and name in ["to", "from", "by", "values"] ->
        animation_reasons(name, value)

      true ->
        []
    end
  end

  defp refreshes?(attributes) do
    Enum.any?(attributes, fn {name, value} ->
      String.downcase(name) == "http-equiv" and
        String.downcase(String.trim(value)) in ["refresh", "set-cookie"]
    end)
  end

  defp srcset_reasons(name, srcset) do
    srcset
    |> String.split(",")
    |> Enum.flat_map(fn candidate -> candidate |> String.split() |> Enum.take(1) end)
    |> Enum.flat_map(&address_reasons(name, &1))
  end

  defp animation_reasons(name, value),
    do: value |> String.split(";") |> Enum.flat_map(&address_reasons(name, &1))

  # CSS reads `\66 ile` as `file` and `u\72l(` as `url(`, so the escapes are decoded first; then
  # every url(…) and every quoted string, which is how @import and image-set() name an address.
  defp style_reasons(css) do
    css = css_unescape(css)

    unquoted = Regex.scan(~r/url\(\s*([^'")\s][^)\s]*)/i, css, capture: :all_but_first)
    quoted = Regex.scan(~r/"([^"]*)"|'([^']*)'/, css, capture: :all_but_first)

    (unquoted ++ quoted)
    |> List.flatten()
    |> Enum.reject(&(&1 == ""))
    |> Enum.flat_map(&address_reasons("a stylesheet", &1))
  end

  defp css_unescape(css) do
    Regex.replace(~r/\\(?:([0-9a-fA-F]{1,6})\s?|(.))/su, css, fn
      _all, "", char -> char
      _all, hex, _char -> hex |> String.to_integer(16) |> codepoint()
    end)
  end

  defp codepoint(code) when code in 0..0x10FFFF and code not in 0xD800..0xDFFF, do: <<code::utf8>>
  defp codepoint(_code), do: "�"

  # A browser ignores whitespace and control characters inside a scheme, `java\tscript:` too.
  defp address_reasons(where, address) do
    address = String.replace(address, ~r/[\x00-\x20]/, "")

    cond do
      String.starts_with?(address, ["\\\\", "/\\", "\\/"]) ->
        ["#{where}: a UNC path is not allowed"]

      match = Regex.run(~r/\A([a-zA-Z][a-zA-Z0-9+.\-]*):/, address) ->
        scheme = match |> Enum.at(1) |> String.downcase()

        if scheme in @address_schemes,
          do: [],
          else: ["#{where}: the scheme #{scheme}: is not allowed"]

      true ->
        []
    end
  end

  defp attachments(nil, _bytes), do: {[], []}

  defp attachments(attachments, bytes)
       when is_list(attachments) and length(attachments) <= @max_attachments do
    {read, reasons} =
      attachments
      |> Enum.with_index()
      |> Enum.map(fn {attachment, index} ->
        read_attachment(attachment, "attachments[#{index}]")
      end)
      |> Enum.reduce({[], []}, fn
        {:ok, attachment}, {ok, reasons} -> {[attachment | ok], reasons}
        {:error, more}, {ok, reasons} -> {ok, reasons ++ more}
      end)

    total = read |> Enum.map(&byte_size(&1.data)) |> Enum.sum()

    if total > bytes,
      do:
        {[], reasons ++ ["attachments: must be at most #{div(bytes, 1024 * 1024)} MB together"]},
      else: {Enum.reverse(read), reasons}
  end

  defp attachments(_attachments, _bytes),
    do: {[], ["attachments: must list at most #{@max_attachments} files"]}

  defp read_attachment(
         %{"filename" => name, "content_type" => type, "content" => content} = given,
         path
       )
       when is_binary(name) and is_binary(type) and is_binary(content) do
    name = name |> String.split(["/", "\\"]) |> List.last() |> String.trim()
    type = String.downcase(type)
    inline = Map.get(given, "inline", false)
    cid = given["content_id"]
    decoded = Base.decode64(content, ignore: :whitespace)

    case {attachment_reasons(path, name, type, decoded, inline, cid), decoded} do
      {[], {:ok, data}} -> checked_file(path, name, type, data, inline, cid)
      {reasons, _decoded} -> {:error, reasons}
    end
  end

  defp read_attachment(_given, path),
    do: {:error, ["#{path}: must name its filename, content_type and content"]}

  defp attachment_reasons(path, name, type, decoded, inline, cid) do
    [
      name_reason(path, name),
      type_reason(path, type),
      decoded == :error && "#{path}.content: must be the file in base64",
      not is_boolean(inline) && "#{path}.inline: must be true or false",
      (inline == true and not content_id?(cid)) &&
        "#{path}.content_id: an inline file needs an id its HTML names as cid:<id>"
    ]
    |> Enum.filter(&is_binary/1)
  end

  # A name goes into a MIME header, as a parameter the SMTP adapter quotes without escaping: one
  # line, and no quote or semicolon, which would end it and start another, such as a second
  # filename a mail program shows instead.
  defp name_reason(path, name) do
    if name == "" or String.length(name) > 255 or String.match?(name, ~r/[\x00-\x1f\x7f";]/),
      do:
        "#{path}.filename: must be a file's name of at most 255 characters, with no quote or semicolon"
  end

  defp type_reason(path, type) do
    unless Regex.match?(
             ~r/\A[a-z0-9][a-z0-9!#$&^_.+-]{0,126}\/[a-z0-9][a-z0-9!#$&^_.+-]{0,126}\z/,
             type
           ),
           do: "#{path}.content_type: must be a type such as application/pdf"
  end

  defp content_id?(cid),
    do:
      is_binary(cid) and
        Regex.match?(~r/\A[A-Za-z0-9._%+-]{1,100}(@[A-Za-z0-9.-]{1,100})?\z/, cid)

  defp checked_file(path, name, type, data, inline, cid) do
    case refused_file(name, type, data) do
      nil ->
        {:ok, %{filename: name, content_type: type, data: data, inline: inline == true, cid: cid}}

      why ->
        {:error, ["#{path}: #{why}"]}
    end
  end

  # D-140: a program or a script, by any of its signs; a message, whose parts EHOS does not check;
  # and an archive no one on the way can look into, or one holding a program: a ZIP whose entries
  # are encrypted or named as programs, or a 7z or RAR, which EHOS does not open. Windows drops a
  # name's final dots and spaces when it saves the file, so they are dropped here too.
  defp refused_file(name, type, data) do
    cond do
      executable?(name) or type in @executable_types ->
        "is an executable or a script, which EHOS does not send"

      String.starts_with?(data, ["MZ", "\x7fELF", "\xCA\xFE\xBA\xBE", "\xCF\xFA\xED\xFE", "#!"]) ->
        "is a program or a script, whatever its name, which EHOS does not send"

      String.starts_with?(type, "message/") ->
        "is a message, whose parts EHOS does not check"

      extension(name) in ~w(7z rar) or
          String.starts_with?(data, ["7z\xBC\xAF\x27\x1C", "Rar!\x1A\x07"]) ->
        "is a 7z or RAR archive, which EHOS cannot look into"

      zip?(name, type, data) ->
        zip_refusal(data)

      true ->
        nil
    end
  end

  defp extension(name) do
    name
    |> String.replace(~r/[. ]+\z/, "")
    |> Path.extname()
    |> String.trim_leading(".")
    |> String.downcase()
  end

  defp executable?(name), do: extension(name) in @executables

  # A file is read as a ZIP when it starts as one, is named or typed as one, or ends with a ZIP's
  # central directory, which is how extractors find an archive with bytes in front of it.
  defp zip?(name, type, data) do
    String.starts_with?(data, "PK\x03\x04") or extension(name) == "zip" or
      type in ~w(application/zip application/x-zip-compressed) or
      :binary.match(data, "PK\x05\x06", scope: tail(data, 65_557)) != :nomatch
  end

  defp tail(data, bytes) do
    from = max(byte_size(data) - bytes, 0)
    {from, byte_size(data) - from}
  end

  # Each local file header of a ZIP (APPNOTE 4.3.7): its signature, the version, the flags, whose
  # first bit says the entry is encrypted (4.4.4), and its name, at offset 30, of the length at 26.
  # Found one after the other, from past the last one's name, so a crafted file of headers costs
  # one look at each; a header inside a compressed entry may be read as one too, which refuses a
  # file rather than sending one. Only a name's last bytes are read, where its extension is.
  defp zip_refusal(data), do: zip_refusal(data, 0)

  defp zip_refusal(data, from) when from < byte_size(data) do
    case :binary.match(data, "PK\x03\x04", scope: {from, byte_size(data) - from}) do
      {at, _length} ->
        entry_refusal(data, at)

      :nomatch ->
        nil
    end
  end

  defp zip_refusal(_data, _from), do: nil

  defp entry_refusal(data, at) do
    case zip_entry(data, at) do
      :encrypted ->
        "is an archive with an encrypted file, which no one on the way can look into"

      :program ->
        "is an archive holding an executable or a script, which EHOS does not send"

      {:fine, next} ->
        zip_refusal(data, next)
    end
  end

  defp zip_entry(data, at) do
    case data do
      <<_::binary-size(^at), "PK", 3, 4, _version::16, flags::little-16, _::binary-size(18),
        name_length::little-16, extra_length::little-16, name::binary-size(name_length),
        _::binary>> ->
        last = binary_part(name, max(name_length - 32, 0), min(name_length, 32))

        cond do
          Bitwise.band(flags, 1) == 1 -> :encrypted
          executable?(last) -> :program
          true -> {:fine, at + 30 + name_length + extra_length}
        end

      _short ->
        {:fine, at + 4}
    end
  end

  defp ids_reasons(_key, nil), do: []

  defp ids_reasons(key, ids) when is_list(ids) and length(ids) <= @max_ids do
    cond do
      not Enum.all?(ids, &(is_binary(&1) and Regex.match?(@message_id, &1))) ->
        ["#{key}: must be message ids such as <id@example.org>"]

      ids |> Enum.join(" ") |> byte_size() > @max_ids_length ->
        ["#{key}: must fit in one header line, #{@max_ids_length} characters"]

      true ->
        []
    end
  end

  defp ids_reasons(key, _ids), do: ["#{key}: must list at most #{@max_ids} message ids"]

  # D-140: at internal, people only, and a reply to a person or an agreed reply domain; a person
  # must be one not disabled at any level. Each person is resolved to their address here, and the
  # workload is never told it.
  defp within(message, reach) do
    people = people(message)

    {recipients, reasons} =
      message.to
      |> Enum.with_index()
      |> Enum.map_reduce([], fn {recipient, index}, reasons ->
        case allowed(recipient, reach, people, "to[#{index}]") do
          {:ok, resolved} -> {resolved, reasons}
          {:error, reason} -> {nil, [reason | reasons]}
        end
      end)

    {reply_to, reply_reasons} =
      case message.reply_to && allowed_reply(message.reply_to, reach, people) do
        nil -> {nil, []}
        {:ok, resolved} -> {resolved, []}
        {:error, reason} -> {nil, [reason]}
      end

    case Enum.reverse(reasons) ++ reply_reasons do
      [] -> {:ok, recipients, reply_to}
      reasons -> {:error, :beyond_agreement, reasons}
    end
  end

  defp people(message) do
    ids =
      for {:person, id} <- [message.reply_to | message.to], uniq: true, do: id

    Repo.all(
      from p in Person,
        where: p.id in ^ids and is_nil(p.disabled_at),
        select: {p.id, p.email}
    )
    |> Map.new()
  end

  defp allowed({:person, id} = recipient, _reach, people, path) do
    case Map.fetch(people, id) do
      {:ok, email} -> {:ok, {recipient, email}}
      :error -> {:error, "#{path}.person: names no one EHOS may write to, or someone disabled"}
    end
  end

  defp allowed({:address, address} = recipient, %{level: :external}, _people, _path),
    do: {:ok, {recipient, address}}

  defp allowed({:address, _address}, %{level: :internal}, _people, path),
    do: {:error, "#{path}.address: the mail agreement allows people in EHOS's directory only"}

  defp allowed_reply({:person, _id} = recipient, reach, people),
    do:
      with(
        {:ok, {_recipient, email}} <- allowed(recipient, reach, people, "reply_to"),
        do: {:ok, email}
      )

  defp allowed_reply({:address, address}, %{level: level, reply_domains: domains}, _people) do
    [_local, domain] = String.split(address, "@", parts: 2)

    if level == :external or domain in domains,
      do: {:ok, address},
      else:
        {:error,
         "reply_to.address: the mail agreement allows replies to people or to " <>
           "#{if domains == [], do: "no domain", else: Enum.join(domains, ", ")} only"}
  end

  defp counted(%Workload{id: id}, messages) do
    limit = @messages_per_day
    rate_limit = Ehos.RateLimit.current()

    # Hammer counts a refused hit too, so a call past the limit is refused before it is counted,
    # and the messages left in the day stay for a smaller call.
    key = "mail_messages:#{id}"

    if rate_limit.get(key, @day_ms) + messages > limit do
      {:error, :too_many_messages,
       ["this workload may send #{limit} messages a day, and this call would pass it"]}
    else
      {_allowed_or_raced, _count} = rate_limit.hit(key, @day_ms, limit, messages)
      :ok
    end
  end

  defp sender(workload) do
    application = Repo.get!(Application, workload.application_id)
    environment = Repo.get!(Environment, workload.environment_id)
    {_name, sender} = Mailer.from()

    %{
      application: application,
      environment: environment,
      sender: sender,
      domain: sender |> String.split("@") |> List.last()
    }
  end

  defp deliver(
         %{application: application, environment: environment, sender: sender, domain: domain},
         message,
         recipients,
         reply_to
       ) do
    deadline = System.monotonic_time(:millisecond) + @send_budget_ms

    for {{kind, value} = _recipient, address} <- recipients do
      message_id = "<#{Ecto.UUID.generate()}@#{domain}>"

      email =
        new()
        |> Swoosh.Email.from({application.name, sender})
        |> to(address)
        |> subject(message.subject)
        |> text_body(message.text)
        |> then(&if(message.html, do: html_body(&1, message.html), else: &1))
        |> then(&if(reply_to, do: reply_to(&1, reply_to), else: &1))
        |> header("Message-ID", message_id)
        |> header("X-EHOS-Application", application.name)
        |> header("X-EHOS-Environment", environment.name)
        |> threaded(message)
        |> attached(message.attachments)

      to = %{Atom.to_string(kind) => value}

      case sent(email, deadline) do
        {:ok, receipt} ->
          %{to: to, sent: true, message_id: message_id, relay_response: relay(receipt)}

        {:error, reason} ->
          %{to: to, sent: false, message_id: message_id, reason: reason}
      end
    end
  end

  # One message, in a task of its own bounded by what is left of the call's time: a relay that is
  # slow, refuses or makes the client raise leaves this message unsent, said so, and the others
  # tried. D-36: what the relay said is logged by its kind alone, never its text, which may name the
  # recipient.
  defp sent(email, deadline) do
    case deadline - System.monotonic_time(:millisecond) do
      left when left <= 0 ->
        {:error, "not tried: the relay took the call's time"}

      left ->
        sent_within(email, left)
    end
  end

  defp sent_within(email, left) do
    task =
      Task.async(fn ->
        try do
          Delivery.current().deliver(email)
        rescue
          exception -> {:error, {:raised, exception.__struct__}}
        catch
          kind, _reason -> {:error, kind}
        end
      end)

    case Task.yield(task, min(left, @send_timeout_ms)) || Task.shutdown(task, :brutal_kill) do
      {:ok, {:ok, receipt}} ->
        {:ok, receipt}

      {:ok, {:error, reason}} ->
        Logger.error("could not send an application's mail: #{kind(reason)}")
        {:error, "the relay did not take it"}

      _late ->
        Logger.error("could not send an application's mail: the relay did not answer in time")
        {:error, "the relay did not answer in time"}
    end
  end

  defp kind({:raised, module}), do: "raised #{inspect(module)}"
  defp kind({kind, _detail}) when is_atom(kind), do: Atom.to_string(kind)
  defp kind(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp kind(_reason), do: "refused"

  defp threaded(email, %{in_reply_to: in_reply_to, references: references}) do
    email
    |> then(
      &if(in_reply_to == [], do: &1, else: header(&1, "In-Reply-To", Enum.join(in_reply_to, " ")))
    )
    |> then(
      &if(references == [], do: &1, else: header(&1, "References", Enum.join(references, " ")))
    )
  end

  # Swoosh puts each attachment before the ones it has, so they are given last first, and the
  # message keeps the order the application gave.
  defp attached(email, attachments) do
    attachments
    |> Enum.reverse()
    |> Enum.reduce(email, fn attachment, email ->
      attachment(
        email,
        Swoosh.Attachment.new({:data, attachment.data},
          filename: attachment.filename,
          content_type: attachment.content_type,
          type: if(attachment.inline, do: :inline, else: :attachment),
          cid: attachment.cid
        )
      )
    end)
  end

  # The SMTP adapter answers with the relay's last line; another adapter, as in tests, with none.
  defp relay(receipt) when is_binary(receipt), do: String.trim(receipt)
  defp relay(_receipt), do: nil

  # D-46: how many files, of which types, and how large together; never a name or what is in one.
  defp attachments_recorded([]), do: %{}

  defp attachments_recorded(attachments),
    do: %{
      "attachments" => length(attachments),
      "attachment_types" => attachments |> Enum.map(& &1.content_type) |> Enum.uniq(),
      "attachment_bytes" => attachments |> Enum.map(&byte_size(&1.data)) |> Enum.sum()
    }

  # D-46: people by their ids, addresses by their domains only, and how many were taken.
  defp recorded(level, recipients, results) do
    %{
      "level" => Atom.to_string(level),
      "recipients" => length(recipients),
      "people" => for({{:person, id}, _address} <- recipients, uniq: true, do: id),
      "domains" =>
        for(
          {{:address, address}, _address} <- recipients,
          uniq: true,
          do: address |> String.split("@") |> List.last()
        ),
      "sent" => Enum.count(results, & &1.sent)
    }
  end
end
