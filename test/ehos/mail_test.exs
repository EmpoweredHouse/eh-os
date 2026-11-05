defmodule Ehos.MailTest do
  # D-140: an application's workload sends mail through EHOS as far as its mail agreement allows:
  # to people only at internal, to any address at external; one message to each recipient, from
  # MAIL_FROM under the application's name, its own HTML as written; nothing sent when anything is
  # refused; every call recorded without its content. Not async: one test turns mail off, and one
  # sets the day's limit, in the application's environment.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Swoosh.TestAssertions

  alias Ehos.Accounts.{PersonNotifier, Scope}
  alias Ehos.Applications
  alias Ehos.Audit.{Event, Unrecorded}
  alias Ehos.Deployments
  alias Ehos.Deployments.ClusterMock
  alias Ehos.Mail
  alias Ehos.Mail.Agreements
  alias Ehos.Mail.{IdempotencyKey, IdempotencyKeys}
  alias Ehos.SignIn.Prune
  alias Ehos.Workloads

  @moduletag evidence: "D-140"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    document =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v7", "ehos_yaml" => "ehos.yaml/v6"})
      |> put_in(["needs", "mail"], %{
        "level" => "external",
        "reply_domains" => ["reply.office.example.org"]
      })
      |> Jason.encode!()

    {:ok, deployment} = Deployments.deploy(admin, target, @image, document)
    activate(deployment)
    ledger = Applications.get_application_by_name("ledger")
    workload = Workloads.get(ledger.id, target.id)

    %{
      admin: admin,
      administrator: administrator,
      target: target,
      ledger: ledger,
      scope: Scope.workload(workload),
      workload: workload,
      reader: person_fixture()
    }
  end

  defp activate(deployment) do
    Deployments.reconcile(
      %{
        deployment.object => %{
          "metadata" => %{"name" => deployment.object, "generation" => 1},
          "spec" => deployment.spec,
          "status" => %{
            "deployment" => deployment.id,
            "image" => deployment.image_digest,
            "conditions" => [
              %{"type" => "Available", "status" => "True", "reason" => "Available"},
              %{"type" => "Progressing", "status" => "True", "reason" => "Done", "message" => "."}
            ]
          }
        }
      },
      pending_after: 30_000
    )
  end

  defp agree(c, level, domains \\ ["reply.office.example.org"]) do
    {:ok, _} =
      Agreements.agree(c.admin, c.ledger.id, c.target.id, %{level: level, reply_domains: domains})
  end

  defp message(to, extra \\ %{}) do
    Map.merge(
      %{"to" => to, "subject" => "A document waits for you", "text" => "Please look."},
      extra
    )
  end

  defp events(outcome),
    do:
      Repo.all(
        from e in Event,
          where: e.action == "mail.send" and e.outcome == ^outcome,
          order_by: e.occurred_at
      )

  test "is refused, and recorded, before agreement and after a withdrawal", c do
    assert {:error, :not_agreed, _} =
             Mail.send_mail(c.scope, message([%{"person" => c.reader.id}]))

    agree(c, :internal)
    assert {:ok, [%{sent: true}]} = Mail.send_mail(c.scope, message([%{"person" => c.reader.id}]))

    {:ok, _} = Agreements.withdraw(c.admin, c.ledger.id, c.target.id)

    assert {:error, :not_agreed, _} =
             Mail.send_mail(c.scope, message([%{"person" => c.reader.id}]))

    assert [%{reason: "not_agreed"}, %{reason: "not_agreed"}] = events(:refused)
  end

  # D-145, #1000: a workload looping on a message it may not send is refused each time, a row up to
  # the bound and counted past it; a person's refusals are each a row.
  test "is refused each time, but a row only up to the bound, and counted past it", c do
    limits = Elixir.Application.get_env(:ehos, :rate_limits, %{})

    Elixir.Application.put_env(
      :ehos,
      :rate_limits,
      Map.put(Map.new(limits), :refusals, %{limit: 2, window_ms: 60_000})
    )

    on_exit(fn -> Elixir.Application.put_env(:ehos, :rate_limits, limits) end)

    test = self()
    handler = "mail-unrecorded-#{c.scope.workload.id}"

    :ok =
      :telemetry.attach(
        handler,
        Unrecorded.event(),
        fn _event, %{count: 1}, %{key: key}, _config -> send(test, {:unrecorded, key}) end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    for _ <- 1..3 do
      assert {:error, :not_agreed, _} =
               Mail.send_mail(c.scope, message([%{"person" => c.reader.id}]))
    end

    assert [_, _] = events(:refused)
    key = "mail_refused:not_agreed:workload:#{c.scope.workload.id}"
    assert_received {:unrecorded, ^key}

    # Counted for each reason: those past the bound do not hide a refusal of another kind.
    agree(c, :internal)
    assert {:error, :invalid, _} = Mail.send_mail(c.scope, %{})
    assert [_, _, %{reason: "invalid"}] = events(:refused)

    for _ <- 1..3, do: assert({:error, :forbidden, _} = Mail.send_mail(c.admin, message([])))
    assert length(events(:refused)) == 6
  end

  test "is refused to a person, even one who holds every capability", c do
    agree(c, :external)

    assert {:error, :forbidden, _} =
             Mail.send_mail(c.admin, message([%{"person" => c.reader.id}]))

    assert {:error, :forbidden, _} = Mail.send_mail(nil, message([%{"person" => c.reader.id}]))
    assert_no_email_sent()
  end

  test "sends each recipient a message of its own, from MAIL_FROM under the application's name",
       c do
    agree(c, :external)
    other = person_fixture()

    assert {:ok, [first, second, third]} =
             Mail.send_mail(
               c.scope,
               message(
                 [
                   %{"person" => c.reader.id},
                   %{"person" => other.id},
                   %{"address" => "client@Clients.Example.org"}
                 ],
                 %{"html" => "<p>Please <b>look</b>.</p>"}
               )
             )

    assert first.to == %{"person" => c.reader.id}
    assert third.to == %{"address" => "client@clients.example.org"}
    assert Enum.all?([first, second, third], & &1.sent)
    assert first.message_id =~ ~r/\A<[0-9a-f-]{36}@localhost>\z/
    assert length(Enum.uniq([first.message_id, second.message_id, third.message_id])) == 3

    for address <- [c.reader.email, other.email, "client@clients.example.org"] do
      assert_email_sent(fn email ->
        assert email.to == [{"", address}]
        assert email.from == {"ledger", "ehos@localhost"}
        assert email.subject == "A document waits for you"
        assert email.text_body == "Please look."
        assert email.html_body == "<p>Please <b>look</b>.</p>"
        assert email.headers["X-EHOS-Application"] == "ledger"
        assert email.headers["X-EHOS-Environment"] == c.target.name
        assert email.headers["Message-ID"] =~ "@localhost>"
      end)
    end

    assert [event] = events(:allowed)
    assert event.subject_id == c.workload.id
    assert {event.application_id, event.environment_id} == {c.ledger.id, c.target.id}

    assert event.details == %{
             "level" => "external",
             "recipients" => 3,
             "people" => [c.reader.id, other.id],
             "domains" => ["clients.example.org"],
             "sent" => 3
           }

    # D-46: neither the subject, a body nor an address is recorded.
    refute inspect(event.details) =~ "document"
    refute inspect(event.details) =~ c.reader.email
  end

  test "at internal, refuses an address, a disabled person and an id that names no one, and sends nothing",
       c do
    agree(c, :internal)
    disabled = person_fixture()

    Repo.update_all(from(p in Ehos.Accounts.Person, where: p.id == ^disabled.id),
      set: [disabled_at: DateTime.utc_now(:second)]
    )

    assert {:error, :beyond_agreement, reasons} =
             Mail.send_mail(
               c.scope,
               message([
                 %{"person" => c.reader.id},
                 %{"address" => "client@clients.example.org"},
                 %{"person" => disabled.id},
                 %{"person" => Ecto.UUID.generate()}
               ])
             )

    assert [
             "to[1].address: the mail agreement allows people in EHOS's directory only",
             "to[2].person: " <> _,
             "to[3].person: " <> _
           ] = reasons

    assert_no_email_sent()
    assert [%{reason: "beyond_agreement"}] = events(:refused)
  end

  test "a reply goes to a person, an agreed reply domain, or at external anywhere", c do
    agree(c, :internal)
    to = [%{"person" => c.reader.id}]

    assert {:ok, _} =
             Mail.send_mail(
               c.scope,
               message(to, %{"reply_to" => %{"address" => "t-1@reply.office.example.org"}})
             )

    assert_email_sent(fn email ->
      assert email.reply_to == {"", "t-1@reply.office.example.org"}
    end)

    assert {:ok, _} =
             Mail.send_mail(c.scope, message(to, %{"reply_to" => %{"person" => c.reader.id}}))

    assert_email_sent(fn email -> assert email.reply_to == {"", c.reader.email} end)

    assert {:error, :beyond_agreement, ["reply_to.address: " <> _]} =
             Mail.send_mail(
               c.scope,
               message(to, %{"reply_to" => %{"address" => "x@elsewhere.example.org"}})
             )

    agree(c, :external)

    assert {:ok, _} =
             Mail.send_mail(
               c.scope,
               message(to, %{"reply_to" => %{"address" => "x@elsewhere.example.org"}})
             )
  end

  test "threads a message by the ids it answers", c do
    agree(c, :internal)

    assert {:ok, _} =
             Mail.send_mail(
               c.scope,
               message([%{"person" => c.reader.id}], %{
                 "in_reply_to" => ["<t-1@reply.office.example.org>"],
                 "references" => ["<a@x.example.org>", "<b@x.example.org>"]
               })
             )

    assert_email_sent(fn email ->
      assert email.headers["In-Reply-To"] == "<t-1@reply.office.example.org>"
      assert email.headers["References"] == "<a@x.example.org> <b@x.example.org>"
    end)
  end

  # D-140, amended by #1023: the HTML is the application's, sent as it wrote it. EHOS's own
  # invitation is the fixture: a <style> with the narrow screen's rules, Outlook's conditional
  # comments, classes, and inline styles with uppercase colours and quoted font names.
  test "sends the application's HTML byte for byte", c do
    agree(c, :internal)

    {:ok, %{html_body: html}} =
      PersonNotifier.deliver_invitation(c.reader, "https://console.example.test/x", nil)

    assert_email_sent(fn email -> assert email.html_body == html end)

    for kept <- [
          "<style>",
          "@media",
          "<!--[if mso]>",
          ~s(class="panel"),
          ~s("Albert Sans"),
          "#F0EEE9"
        ] do
      assert html =~ kept, kept
    end

    assert {:ok, _} =
             Mail.send_mail(c.scope, message([%{"person" => c.reader.id}], %{"html" => html}))

    assert_email_sent(fn email -> assert email.html_body == html end)
  end

  test "sends what a mail program might not show as given too: scripts, forms and their links",
       c do
    agree(c, :internal)

    html =
      ~s[<p onclick="x()">Hi</p><script>x()</script><form action="https://a.example.org">] <>
        ~s[<input name="p"></form><a href="javascript:x()">a</a>]

    assert {:ok, _} =
             Mail.send_mail(c.scope, message([%{"person" => c.reader.id}], %{"html" => html}))

    assert_email_sent(fn email -> assert email.html_body == html end)
  end

  describe "verify_html" do
    test "refuses, on request, HTML with what could run, submit or reach outside the web", c do
      agree(c, :internal)
      to = [%{"person" => c.reader.id}]

      html = """
      <p onClick="x()">Hi <a href="java\tscript:x()">a</a> <a href="search-ms:query=x">b</a></p>
      <img src="file://host/share/a.png"><img src="\\\\host\\share\\b.png">
      <script>x()</script><form action="https://a.example.org"><input></form>
      <meta http-equiv="refresh" content="0;url=https://a.example.org">
      <div style="background: url('ms-msdt:x')"></div><style>p { background: url(smb://host/x) }</style>
      """

      assert {:error, :invalid, reasons} =
               Mail.send_mail(c.scope, message(to, %{"html" => html, "verify_html" => true}))

      for reason <- [
            "html: has an event attribute, onclick",
            "html: href: the scheme javascript: is not allowed",
            "html: href: the scheme search-ms: is not allowed",
            "html: src: the scheme file: is not allowed",
            "html: src: a UNC path is not allowed",
            "html: has a <script>",
            "html: has a <form>",
            "html: has a <meta>",
            "html: a stylesheet: the scheme ms-msdt: is not allowed",
            "html: a stylesheet: the scheme smb: is not allowed"
          ] do
        assert reason in reasons, reason
      end

      assert_no_email_sent()
    end

    # What another parser than a browser's, or a stylesheet's escapes, would hide.
    test "reads the HTML as a browser does, comments and stylesheets included", c do
      agree(c, :internal)
      to = [%{"person" => c.reader.id}]

      cases = [
        {~s[<img/src="x"/onerror=alert(1)>], "html: has an event attribute, onerror"},
        {~s(<!--><img src=x onerror=1>-->), "html: has an event attribute, onerror"},
        {~s(<!-- x --!><img onerror=1>-->), "html: has an event attribute, onerror"},
        {~s(<!--[if mso]><v:fill src="file://host/x"/><![endif]-->),
         "html: src: the scheme file: is not allowed"},
        {~s(<img srcset="https://a.example.org/1.png 1x, file://host/2.png 2x">),
         "html: srcset: the scheme file: is not allowed"},
        {~s(<svg><set attributeName="href" to="javascript:x"/></svg>),
         "html: to: the scheme javascript: is not allowed"},
        {~s[<style>@import 'file://host/x.css';</style>],
         "html: a stylesheet: the scheme file: is not allowed"},
        {~s[<p style="background: url(fil\\65://host/x.png)">a</p>],
         "html: a stylesheet: the scheme file: is not allowed"},
        {~s[<p style="background: u\\72l(smb://host/x)">a</p>],
         "html: a stylesheet: the scheme smb: is not allowed"},
        {~s(<meta http-equiv="Refresh" content="0;url=https://a.example.org">),
         "html: has a <meta>"}
      ]

      for {html, reason} <- cases do
        assert {:error, :invalid, reasons} =
                 Mail.send_mail(c.scope, message(to, %{"html" => html, "verify_html" => true}))

        assert reason in reasons, "#{html}: #{inspect(reasons)}"
      end

      # A content type, as mail frameworks write it, is no redirect.
      ok = ~s(<meta http-equiv="Content-Type" content="text/html; charset=utf-8"><p>Hi</p>)

      assert {:ok, _} =
               Mail.send_mail(c.scope, message(to, %{"html" => ok, "verify_html" => true}))

      assert_email_sent(fn email -> assert email.html_body == ok end)
    end

    test "verifies only HTML within the limit, and gathers a bounded list of reasons", c do
      agree(c, :internal)
      to = [%{"person" => c.reader.id}]
      many = String.duplicate(~s(<b onx=1 oy=1 href="javascript:x">a</b>), 2000)

      assert {:error, :invalid, reasons} =
               Mail.send_mail(c.scope, message(to, %{"html" => many, "verify_html" => true}))

      assert length(reasons) <= 20

      big = String.duplicate("<b onx=1>a</b>", 40_000)

      assert {:error, :invalid, ["text, html: must be at most 512 KB together"]} =
               Mail.send_mail(c.scope, message(to, %{"html" => big, "verify_html" => true}))
    end

    test "sends a designed message it verifies as written, and verifies nothing unasked", c do
      agree(c, :internal)
      to = [%{"person" => c.reader.id}]

      {:ok, %{html_body: html}} =
        PersonNotifier.deliver_invitation(c.reader, "https://console.example.test/x", nil)

      assert_email_sent()

      html =
        html <>
          ~s(<a href="mailto:a@example.org">m</a><a href="tel:+48123">t</a><img src="cid:logo">)

      assert {:ok, _} =
               Mail.send_mail(c.scope, message(to, %{"html" => html, "verify_html" => true}))

      assert_email_sent(fn email -> assert email.html_body == html end)

      unsafe = ~s[<a href="javascript:x()">a</a>]

      for verify <- [false, nil] do
        assert {:ok, _} =
                 Mail.send_mail(
                   c.scope,
                   message(to, %{"html" => unsafe, "verify_html" => verify})
                 )

        assert_email_sent(fn email -> assert email.html_body == unsafe end)
      end

      assert {:error, :invalid, ["verify_html: must be true or false"]} =
               Mail.send_mail(c.scope, message(to, %{"html" => unsafe, "verify_html" => "yes"}))
    end
  end

  test "refuses a message that is not one, every reason at once", c do
    agree(c, :external)

    assert {:error, :invalid, reasons} =
             Mail.send_mail(c.scope, %{
               "to" => [
                 %{"address" => "not an address"},
                 %{"person" => "x"},
                 %{"person" => c.reader.id, "address" => "a@b.org"}
               ],
               "subject" => "Two\r\nBcc: someone@example.org",
               "html" => 1,
               "in_reply_to" => ["no angle brackets"]
             })

    assert Enum.any?(reasons, &String.starts_with?(&1, "to[0].address"))
    assert Enum.any?(reasons, &String.starts_with?(&1, "to[1]"))
    assert Enum.any?(reasons, &String.starts_with?(&1, "to[2]"))
    assert "subject: must be one line, with no control character" in reasons
    assert Enum.any?(reasons, &String.starts_with?(&1, "text:"))
    assert Enum.any?(reasons, &String.starts_with?(&1, "in_reply_to:"))

    many = for i <- 1..51, do: %{"address" => "r#{i}@example.org"}

    assert {:error, :invalid, ["to: must list from 1 to 50 recipients"]} =
             Mail.send_mail(c.scope, message(many))

    big = String.duplicate("a", 512 * 1024 + 1)

    assert {:error, :invalid, ["text, html: must be at most 512 KB together"]} =
             Mail.send_mail(c.scope, message([%{"person" => c.reader.id}], %{"text" => big}))

    assert_no_email_sent()
  end

  describe "attachments" do
    defp file(name, type, data, extra \\ %{}),
      do:
        Map.merge(
          %{"filename" => name, "content_type" => type, "content" => Base.encode64(data)},
          extra
        )

    # A ZIP's local file header: signature, version, flags (bit 0: encrypted), and the rest zeroed.
    defp zip(flags, name \\ ""),
      do:
        <<"PK", 3, 4, 20::little-16, flags::little-16>> <>
          :binary.copy(<<0>>, 18) <> <<byte_size(name)::little-16, 0::little-16>> <> name

    test "go with each message, an inline one where the HTML shows it, and are recorded by type and size",
         c do
      agree(c, :internal)

      assert {:ok, [%{sent: true}]} =
               Mail.send_mail(
                 c.scope,
                 message([%{"person" => c.reader.id}], %{
                   "html" => ~s(<p>Logo: <img src="cid:logo"></p>),
                   "attachments" => [
                     file("../../etc/report.pdf", "Application/PDF", "%PDF-1.7 report"),
                     file("logo.png", "image/png", <<137, 80, 78, 71>>, %{
                       "inline" => true,
                       "content_id" => "logo"
                     })
                   ]
                 })
               )

      assert_email_sent(fn email ->
        assert [report, logo] = email.attachments

        assert {report.filename, report.content_type, report.type} ==
                 {"report.pdf", "application/pdf", :attachment}

        assert report.data == "%PDF-1.7 report"
        assert {logo.type, logo.cid} == {:inline, "logo"}
        assert email.html_body =~ ~s(src="cid:logo")
      end)

      assert [event] = events(:allowed)

      assert Map.take(event.details, ~w(attachments attachment_types attachment_bytes)) == %{
               "attachments" => 2,
               "attachment_types" => ["application/pdf", "image/png"],
               "attachment_bytes" => 19
             }

      refute inspect(event.details) =~ "report"
    end

    test "refuses an executable, a program by its bytes, an encrypted or unopenable archive, and a file that is not one",
         c do
      agree(c, :internal)
      to = [%{"person" => c.reader.id}]

      for {attachment, said} <- [
            {file("setup.EXE", "application/octet-stream", "data"), "an executable or a script"},
            {file("run.txt", "application/x-sh", "echo"), "an executable or a script"},
            {file("invoice.pdf", "application/pdf", "MZ\x90\x00"), "a program"},
            {file("box.7z", "application/octet-stream", "data"), "7z or RAR"},
            {file("box.bin", "application/octet-stream", "Rar!\x1A\x07\x00"), "7z or RAR"},
            {file("box.zip", "application/zip", zip(0) <> zip(1)), "encrypted"},
            {file("box.zip", "application/zip", zip(0, "notes.txt") <> zip(0, "tools/run.JS")),
             "holding an executable"},
            {file("payload.js. ", "text/plain", "x"), "an executable or a script"},
            {file("notes.txt", "text/plain", "#!/bin/sh\nrm -rf ~"), "a program or a script"},
            {file("tool.bin", "application/octet-stream", "\x7fELF\x02"), "a program"},
            {file("box.bin", "application/octet-stream", "7z\xBC\xAF\x27\x1C\x00"), "7z or RAR"},
            {file("fwd.eml", "message/rfc822", "Subject: x"), "a message"},
            # A semicolon would end the name's MIME parameter and start another.
            {file("a;filename=run.exe;x=.pdf", "application/pdf", "x"), "no quote or semicolon"},
            # Bytes in front of a ZIP: extractors find it by its central directory at the end.
            {file(
               "box.bin",
               "application/octet-stream",
               "x" <> zip(1) <> "PK\x05\x06" <> :binary.copy(<<0>>, 18)
             ), "encrypted"},
            {file("x.png", "image/png", "x", %{"inline" => true, "content_id" => "x"}),
             "needs html"},
            {file("x.png", "image/png", "x", %{"inline" => true}), "content_id"},
            {%{"filename" => "a.pdf", "content_type" => "pdf", "content" => "!!"},
             "content_type"},
            {%{"filename" => "a.pdf"}, "must name its filename"}
          ] do
        assert {:error, :invalid, [reason | _]} =
                 Mail.send_mail(c.scope, message(to, %{"attachments" => [attachment]})),
               said

        assert reason =~ said, reason
      end

      # A ZIP with no encrypted entry and no program in it goes, and so does a PDF that happens to
      # hold a ZIP's local header: only a file that is a ZIP is read as one.
      assert {:ok, _} =
               Mail.send_mail(
                 c.scope,
                 message(to, %{
                   "attachments" => [
                     file("box.zip", "application/zip", zip(0, "notes.txt")),
                     file("a.pdf", "application/pdf", "%PDF" <> zip(1, "x.exe"))
                   ]
                 })
               )

      assert_email_sent()
      assert_no_email_sent()
    end

    test "a ZIP of crafted headers is read once over, not once a header", c do
      agree(c, :internal)
      unit = <<"PK", 3, 4>> <> :binary.copy(<<0>>, 22) <> <<255, 255>>
      data = :binary.copy(unit, div(10 * 1024 * 1024, byte_size(unit)) - 1)

      {microseconds, result} =
        :timer.tc(fn ->
          Mail.send_mail(
            c.scope,
            message([%{"person" => c.reader.id}], %{
              "attachments" => [file("box.zip", "application/zip", data)]
            })
          )
        end)

      assert {:ok, _} = result
      assert microseconds < 2_000_000
    end

    test "are at most 10 MB together, or what the installation sets", c do
      agree(c, :internal)
      limit = Elixir.Application.get_env(:ehos, :mail_attachment_bytes)
      Elixir.Application.put_env(:ehos, :mail_attachment_bytes, 8)

      on_exit(fn ->
        if limit,
          do: Elixir.Application.put_env(:ehos, :mail_attachment_bytes, limit),
          else: Elixir.Application.delete_env(:ehos, :mail_attachment_bytes)
      end)

      files = [file("a.txt", "text/plain", "12345"), file("b.txt", "text/plain", "6789")]

      assert {:error, :invalid, ["attachments: must be at most 0 MB together"]} =
               Mail.send_mail(
                 c.scope,
                 message([%{"person" => c.reader.id}], %{"attachments" => files})
               )

      assert_no_email_sent()
    end
  end

  test "drops HTML that is only blanks, and refuses an id list past one header line", c do
    agree(c, :internal)
    to = [%{"person" => c.reader.id}]

    assert {:ok, _} = Mail.send_mail(c.scope, message(to, %{"html" => " \n "}))
    assert_email_sent(fn email -> assert email.html_body == nil end)

    ids = for i <- 1..20, do: "<#{String.duplicate("a", 60)}#{i}@reply.office.example.org>"

    assert {:error, :invalid, ["references: must fit in one header line, 980 characters"]} =
             Mail.send_mail(c.scope, message(to, %{"references" => ids}))

    assert {:error, :invalid, ["to[0].address: " <> _]} =
             Mail.send_mail(c.scope, message([%{"address" => "a\x01b@example.org"}]))
  end

  defmodule RefusingRelay do
    @moduledoc false
    use Swoosh.Adapter

    @impl true
    def deliver(%{to: [{_, "thrown@example.org"}]}, _config), do: throw(:relay)

    def deliver(%{to: [{_, "refused@example.org"}]}, _config),
      do: {:error, {:permanent_failure, "550 <refused@example.org>"}}

    def deliver(_email, _config), do: {:ok, "250 2.0.0 OK queued as ABC123\r\n"}
  end

  test "says per recipient what the relay did, and logs no address", c do
    agree(c, :external)
    config = Elixir.Application.fetch_env!(:ehos, Ehos.Mailer)
    Elixir.Application.put_env(:ehos, Ehos.Mailer, adapter: RefusingRelay)
    on_exit(fn -> Elixir.Application.put_env(:ehos, Ehos.Mailer, config) end)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert {:ok, [taken, refused, thrown]} =
                 Mail.send_mail(
                   c.scope,
                   message([
                     %{"address" => "taken@example.org"},
                     %{"address" => "refused@example.org"},
                     %{"address" => "thrown@example.org"}
                   ])
                 )

        assert %{sent: true, relay_response: "250 2.0.0 OK queued as ABC123"} = taken
        assert %{sent: false, reason: "the relay did not take it"} = refused
        assert %{sent: false} = thrown
      end)

    assert log =~ "permanent_failure"
    refute log =~ "refused@example.org"
    assert [%{details: %{"sent" => 1, "recipients" => 3}}] = events(:allowed)
  end

  test "a call past the day's limit is refused without using up what is left", c do
    agree(c, :internal)
    limits = Elixir.Application.get_env(:ehos, :rate_limits, %{})

    Elixir.Application.put_env(
      :ehos,
      :rate_limits,
      Map.put(Map.new(limits), :mail_messages, %{limit: 3})
    )

    on_exit(fn -> Elixir.Application.put_env(:ehos, :rate_limits, limits) end)

    two = [%{"person" => c.reader.id}, %{"person" => c.administrator.id}]
    assert {:ok, _} = Mail.send_mail(c.scope, message(two))
    assert {:error, :too_many_messages, _} = Mail.send_mail(c.scope, message(two))
    assert {:ok, _} = Mail.send_mail(c.scope, message([%{"person" => c.reader.id}]))
  end

  test "refuses past the day's limit, and while the installation sends no mail", c do
    agree(c, :internal)
    limits = Elixir.Application.get_env(:ehos, :rate_limits, %{})

    Elixir.Application.put_env(
      :ehos,
      :rate_limits,
      Map.put(Map.new(limits), :mail_messages, %{limit: 2})
    )

    on_exit(fn -> Elixir.Application.put_env(:ehos, :rate_limits, limits) end)

    to = [%{"person" => c.reader.id}, %{"person" => c.administrator.id}]
    assert {:ok, _} = Mail.send_mail(c.scope, message(to))
    assert {:error, :too_many_messages, _} = Mail.send_mail(c.scope, message(to))

    mail = Elixir.Application.fetch_env!(:ehos, :mail)
    Elixir.Application.put_env(:ehos, :mail, Keyword.put(mail, :enabled, false))
    on_exit(fn -> Elixir.Application.put_env(:ehos, :mail, mail) end)

    assert {:error, :mail_disabled, _} = Mail.send_mail(c.scope, message(to))
  end

  describe "an Idempotency-Key (D-147)" do
    @describetag evidence: "D-147"

    setup c do
      agree(c, :internal)
      %{to: [%{"person" => c.reader.id}, %{"person" => c.administrator.id}]}
    end

    defp key_row(c, key),
      do: Repo.get_by(IdempotencyKey, workload_id: c.workload.id, key: key)

    defp began(c, key, seconds_ago, results \\ :kept) do
      set = [began_at: DateTime.add(DateTime.utc_now(), -seconds_ago)]
      set = if results == :kept, do: set, else: Keyword.put(set, :results, results)

      {1, _} =
        Repo.update_all(
          from(k in IdempotencyKey, where: k.workload_id == ^c.workload.id and k.key == ^key),
          set: set
        )
    end

    defp flush_emails do
      receive do
        {:email, _email} -> flush_emails()
      after
        0 -> :ok
      end
    end

    defp sent_today(c), do: Ehos.RateLimit.get("mail_messages:#{c.workload.id}", 86_400_000)

    test "a repeat sends nothing, answers what the first sent, and counts once", c do
      assert {:ok, first} = Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-1")
      assert_email_sent(to: [{"", c.reader.email}])
      assert_email_sent(to: [{"", c.administrator.email}])

      # The same JSON in another order is the same message.
      repeat = c.to |> message() |> Enum.reverse() |> Map.new()
      assert {:ok, ^first} = Mail.send_mail(c.scope, repeat, idempotency_key: "k-1")
      assert {:ok, ^first} = Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-1")

      # What EHOS does not read is no part of the message: a body filled with it costs no digest.
      filled = message(c.to, %{"filler" => String.duplicate("x", 1_000_000)})
      assert {:ok, ^first} = Mail.send_mail(c.scope, filled, idempotency_key: "k-1")

      assert_no_email_sent()
      assert sent_today(c) == 2
      assert [_] = events(:allowed)

      # The row keeps no recipient, subject or body.
      %IdempotencyKey{results: kept} = key_row(c, "k-1")
      refute inspect(kept) =~ c.reader.id
      refute inspect(kept) =~ "A document waits"
    end

    test "another key, or none, sends again", c do
      assert {:ok, _} = Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-1")
      assert {:ok, _} = Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-2")
      assert {:ok, _} = Mail.send_mail(c.scope, message(c.to))
      assert sent_today(c) == 6
    end

    test "is the workload's own: another workload's same key is another", c do
      other = Workloads.ensure!(c.ledger.id, environment_fixture().id)
      digest = :crypto.hash(:sha256, "a body")

      assert {:claimed, _} = IdempotencyKeys.claim(c.workload.id, "k-1", digest)
      assert {:claimed, _} = IdempotencyKeys.claim(other.id, "k-1", digest)
      assert :in_progress = IdempotencyKeys.claim(other.id, "k-1", digest)
    end

    test "with another body is refused, and recorded, sending nothing", c do
      assert {:ok, _} = Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-1")
      flush_emails()

      assert {:error, :idempotency_key_reused, [_]} =
               Mail.send_mail(c.scope, message(c.to, %{"text" => "Another."}),
                 idempotency_key: "k-1"
               )

      assert_no_email_sent()
      assert [%{reason: "idempotency_key_reused"}] = events(:refused)
    end

    test "while the first sends is in progress, and abandoned past 5 minutes", c do
      assert {:ok, _} = Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-1")
      flush_emails()

      began(c, "k-1", 60, nil)

      assert {:error, :idempotency_key_in_progress, _} =
               Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-1")

      began(c, "k-1", 5 * 60)

      assert {:error, :idempotency_key_abandoned, _} =
               Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-1")

      # Another body is refused for that, whatever the first call's state.
      assert {:error, :idempotency_key_reused, _} =
               Mail.send_mail(c.scope, message(c.to, %{"text" => "Another."}),
                 idempotency_key: "k-1"
               )

      assert_no_email_sent()
    end

    test "past 24 hours is a new key, and the pruner deletes it", c do
      assert {:ok, first} = Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-1")
      flush_emails()
      began(c, "k-1", 24 * 60 * 60 + 1)

      assert {:ok, again} = Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-1")
      refute again == first
      assert_email_sent(to: [{"", c.reader.email}])

      assert {:ok, _} = Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-2")
      began(c, "k-2", 24 * 60 * 60 + 1)
      :ok = IdempotencyKeys.prune()
      assert key_row(c, "k-1")
      refute key_row(c, "k-2")
    end

    test "is not taken by a refused call, and given back by one past the day's limit", c do
      {:ok, _} = Agreements.withdraw(c.admin, c.ledger.id, c.target.id)

      assert {:error, :not_agreed, _} =
               Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-1")

      refute key_row(c, "k-1")

      agree(c, :internal)
      limits = Elixir.Application.get_env(:ehos, :rate_limits, %{})

      Elixir.Application.put_env(
        :ehos,
        :rate_limits,
        Map.put(Map.new(limits), :mail_messages, %{limit: 1})
      )

      on_exit(fn -> Elixir.Application.put_env(:ehos, :rate_limits, limits) end)

      assert {:error, :too_many_messages, _} =
               Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-1")

      refute key_row(c, "k-1")

      assert {:ok, [%{sent: true}]} =
               Mail.send_mail(c.scope, message(tl(c.to)), idempotency_key: "k-1")
    end

    test "a call that raises before it sends gives its key back", c do
      mail = Elixir.Application.fetch_env!(:ehos, :mail)
      Elixir.Application.put_env(:ehos, :mail, Keyword.put(mail, :from, nil))
      on_exit(fn -> Elixir.Application.put_env(:ehos, :mail, mail) end)

      assert_raise FunctionClauseError, fn ->
        Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-1")
      end

      refute key_row(c, "k-1")
      assert_no_email_sent()

      Elixir.Application.put_env(:ehos, :mail, mail)

      assert {:ok, [%{sent: true}, _]} =
               Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-1")
    end

    test "are pruned in batches by when they began", c do
      old = DateTime.add(DateTime.utc_now(), -25 * 60 * 60)

      rows =
        for i <- 1..5 do
          %{
            workload_id: c.workload.id,
            key: "old-#{i}",
            digest: "d",
            began_at: DateTime.add(old, -i * 86_400)
          }
        end

      {5, _} = Repo.insert_all(IdempotencyKey, rows)
      {:claimed, _} = IdempotencyKeys.claim(c.workload.id, "new", "d")

      assert Prune.delete_before(
               IdempotencyKey,
               :began_at,
               DateTime.add(DateTime.utc_now(), -24 * 60 * 60),
               batch: 2
             ) == 5

      assert [%IdempotencyKey{key: "new"}] = Repo.all(IdempotencyKey)
    end

    test "calls at once with one key send each recipient one message", c do
      results =
        1..8
        |> Task.async_stream(
          fn _ -> Mail.send_mail(c.scope, message(c.to), idempotency_key: "k-1") end,
          timeout: :infinity
        )
        |> Enum.map(fn {:ok, result} -> result end)

      assert [{:ok, first} | _] = sent = Enum.filter(results, &match?({:ok, _}, &1))
      assert Enum.all?(sent, &(&1 == {:ok, first}))

      assert Enum.all?(
               results -- sent,
               &match?({:error, :idempotency_key_in_progress, _}, &1)
             )

      assert_email_sent(to: [{"", c.reader.email}])
      assert_email_sent(to: [{"", c.administrator.email}])
      assert_no_email_sent()
      assert sent_today(c) == 2
    end

    test "is refused when it is not 1 to 255 visible ASCII characters, or given twice", c do
      for key <- ["", "a b", "ą", String.duplicate("k", 256), ["k-1", "k-2"]] do
        assert {:error, :invalid, ["Idempotency-Key: " <> _]} =
                 Mail.send_mail(c.scope, message(c.to), idempotency_key: key)
      end

      assert {:ok, _} =
               Mail.send_mail(c.scope, message(c.to),
                 idempotency_key: "\"" <> String.duplicate("k", 253) <> "\""
               )
    end
  end
end
