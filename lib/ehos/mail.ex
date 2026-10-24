defmodule Ehos.Mail do
  @moduledoc """
  An application's workload sending mail through EHOS, as itself, over the installation's relay
  (D-140), as far as its mail agreement allows (`Ehos.Mail.Agreements.sending/2`).

  `send_mail/2` takes what `POST /api/v1/mail` was given, and:

  1. refuses anyone but a workload, an installation without SMTP (`:mail_disabled`), and a workload
     with no mail agreement in force (`:not_agreed`);
  2. reads the message, refusing every reason at once (`:invalid`): at most 50 recipients, each a
     person's id or an address; a subject of at most 255 characters on one line; a text; an HTML
     part, cleaned by `Ehos.Mail.Scrubber`; text and HTML together at most 512 KB; a reply address;
     and the ids of the messages it answers, at most 20 of each;
  3. holds it to the level in force (`:beyond_agreement`): at `internal` every recipient and a
     reply address are people in EHOS's directory, or a reply address is in an agreed reply domain;
     a person disabled, or an id that names no one, is refused at any level. Nothing is sent when
     anything is refused;
  4. counts the messages against the workload's day (`:too_many_messages`);
  5. sends one message to each recipient, so none sees another's address, from `MAIL_FROM` under
     the application's name, with a `Message-ID` under `MAIL_FROM`'s domain and headers that name
     the application and the environment; and answers, for each, whether the relay took it, its
     `message_id`, and the relay's own answer as it wrote it.

  Every call is recorded as `mail.send`, sent or refused, with the level, how many recipients,
  people by their ids and the domains of addresses, and how many the relay took: never the
  subject, a body, a reply address or an address (D-46).
  """

  import Ecto.Query, only: [from: 2]
  import Swoosh.Email, except: [from: 2]

  require Logger

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Environments.Environment
  alias Ehos.Mail.Agreements
  alias Ehos.Mail.Scrubber
  alias Ehos.Mailer
  alias Ehos.Repo
  alias Ehos.Workloads.Workload

  @max_recipients 50
  @max_subject 255
  @max_body 512 * 1024
  @max_ids 20

  # D-140: how many messages a workload may send in a day, counted on each node as every limit is
  # (`Ehos.RateLimit`); `:ehos, :rate_limits, :mail_messages` may set another.
  @messages_per_day 1000
  @day_ms 86_400_000

  # An address as a person writes one: no space, angle bracket, quote or separator in it, and a
  # domain of DNS labels ending in letters. Mail programs take more; a workload sends no more.
  @address ~r/\A[^@\s<>()\[\]\\,;:"]{1,64}@([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}\z/i
  # A message id as RFC 5322 writes it, without the obsolete forms.
  @message_id ~r/\A<[^<>\s@]{1,200}@[^<>\s@]{1,200}>\z/

  @typedoc "What one recipient came to: sent, its id and the relay's answer, or why not."
  @type result :: %{
          required(:to) => map(),
          required(:sent) => boolean(),
          required(:message_id) => String.t(),
          optional(:relay_response) => String.t() | nil,
          optional(:reason) => String.t()
        }

  @typedoc "Why a call is refused; each is recorded, with its reasons where it has them."
  @type refusal ::
          :forbidden
          | :mail_disabled
          | :not_agreed
          | :invalid
          | :beyond_agreement
          | :too_many_messages

  @doc """
  Sends what `params` asks, as the workload of `scope`. Returns each recipient's result in the
  order given, or the refusal with the reasons for it, each naming the path of the value it is
  about.
  """
  @spec send_mail(Scope.t() | nil, map()) ::
          {:ok, [result()]} | {:error, refusal(), [String.t()]}
  def send_mail(%Scope{person: nil, workload: %Workload{} = workload} = scope, params)
      when is_map(params) do
    entry = [
      scope: {:application, workload.application_id, workload.environment_id},
      subject_id: workload.id
    ]

    with :ok <- mailing(),
         {:ok, reach} <- agreed(workload),
         {:ok, message} <- read(params),
         {:ok, recipients, reply_to} <- within(message, reach),
         :ok <- counted(workload, length(recipients)) do
      results = deliver(workload, message, recipients, reply_to)

      _event =
        Audit.allowed!(
          scope,
          "mail.send",
          Keyword.put(entry, :details, recorded(reach.level, recipients, results))
        )

      {:ok, results}
    else
      {:error, reason, reasons} = refused ->
        _event =
          Audit.refused(
            scope,
            "mail.send",
            reason,
            entry ++ [details: %{"reasons" => Enum.map(reasons, &Audit.given/1)}]
          )

        refused
    end
  end

  def send_mail(scope, _params) do
    _event = Audit.refused(scope, "mail.send", :forbidden)
    {:error, :forbidden, ["only an application's workload sends mail through EHOS"]}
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
         ["no mail agreement is in force for this application in this environment"]}
    end
  end

  # What the message asks, every reason it is refused for at once.
  defp read(params) do
    {to, to_reasons} = recipients(params["to"])
    {reply_to, reply_reasons} = reply_to(params["reply_to"])

    reasons =
      to_reasons ++
        reply_reasons ++
        subject_reasons(params["subject"]) ++
        body_reasons(params["text"], params["html"]) ++
        ids_reasons("in_reply_to", params["in_reply_to"]) ++
        ids_reasons("references", params["references"])

    case reasons do
      [] ->
        {:ok,
         %{
           to: to,
           reply_to: reply_to,
           subject: params["subject"],
           text: params["text"],
           html: params["html"] && clean(params["html"]),
           in_reply_to: params["in_reply_to"] || [],
           references: params["references"] || []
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
      not is_binary(text) or text == "" ->
        ["text: is required, the message as plain text"]

      not (is_nil(html) or is_binary(html)) ->
        ["html: must be a string"]

      not String.valid?(text) or (is_binary(html) and not String.valid?(html)) ->
        ["text, html: must be UTF-8"]

      byte_size(text) + byte_size(html || "") > @max_body ->
        ["text, html: must be at most #{div(@max_body, 1024)} KB together"]

      true ->
        []
    end
  end

  defp ids_reasons(_key, nil), do: []

  defp ids_reasons(key, ids) when is_list(ids) and length(ids) <= @max_ids do
    if Enum.all?(ids, &(is_binary(&1) and Regex.match?(@message_id, &1))),
      do: [],
      else: ["#{key}: must be message ids such as <id@example.org>"]
  end

  defp ids_reasons(key, _ids), do: ["#{key}: must list at most #{@max_ids} message ids"]

  # D-140: the application's HTML keeps what mail programs render; a script's or a stylesheet's
  # text goes with its element rather than being left as words in the message.
  defp clean(html) do
    case Floki.parse_document(html) do
      {:ok, document} ->
        document
        |> Floki.filter_out("script, style, head, title, template, noscript, iframe, object")
        |> Floki.raw_html()
        |> HtmlSanitizeEx.Scrubber.scrub(Scrubber)

      {:error, _reason} ->
        HtmlSanitizeEx.Scrubber.scrub(html, Scrubber)
    end
  end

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
    %{limit: limit} =
      :ehos
      |> Elixir.Application.get_env(:rate_limits, %{})
      |> Map.new()
      |> Map.get(:mail_messages, %{limit: @messages_per_day})
      |> Map.new()

    case Ehos.RateLimit.hit("mail_messages:#{id}", @day_ms, limit, messages) do
      {:allow, _count} ->
        :ok

      {:deny, _retry_after_ms} ->
        {:error, :too_many_messages,
         ["this workload has sent the #{limit} messages a day it may send"]}
    end
  end

  defp deliver(workload, message, recipients, reply_to) do
    application = Repo.get!(Application, workload.application_id)
    environment = Repo.get!(Environment, workload.environment_id)
    {_name, sender} = Mailer.from()
    domain = sender |> String.split("@") |> List.last()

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

      to = %{Atom.to_string(kind) => value}

      case Mailer.deliver(email) do
        {:ok, receipt} ->
          %{to: to, sent: true, message_id: message_id, relay_response: relay(receipt)}

        # D-36: the relay's reason is logged without the recipient, as for EHOS's own mail.
        {:error, reason} ->
          Logger.error("could not send an application's mail: #{inspect(reason, limit: 5)}")
          %{to: to, sent: false, message_id: message_id, reason: "the relay did not take it"}
      end
    end
  end

  defp threaded(email, %{in_reply_to: in_reply_to, references: references}) do
    email
    |> then(
      &if(in_reply_to == [], do: &1, else: header(&1, "In-Reply-To", Enum.join(in_reply_to, " ")))
    )
    |> then(
      &if(references == [], do: &1, else: header(&1, "References", Enum.join(references, " ")))
    )
  end

  # The SMTP adapter answers with the relay's last line; another adapter, as in tests, with none.
  defp relay(receipt) when is_binary(receipt), do: String.trim(receipt)
  defp relay(_receipt), do: nil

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
