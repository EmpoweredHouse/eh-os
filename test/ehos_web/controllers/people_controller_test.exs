defmodule EhosWeb.PeopleControllerTest do
  # D-80: the people through EHOS's API, for a caller with an ehos credential, with the console's
  # rules and record.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Audit.Event
  alias Ehos.Repo

  @moduletag evidence: "D-80"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    reader = person_fixture()
    bind_role(reader, "ehos.people_reader")
    %{administrator: administrator, reader: reader, nobody: person_fixture()}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  defp rows(action, outcome) do
    Repo.all(
      from e in Event,
        where: e.action == ^action and e.outcome == ^outcome,
        select: %{
          reason: e.reason,
          via: e.via,
          subject_id: e.subject_id,
          capability: e.capability
        }
    )
  end

  defp ids(conn), do: Enum.map(json_response(conn, 200)["people"], & &1["id"])

  describe "GET /api/v1/people" do
    test "lists the invited and joined to a reader, as {id, email, name, state, second_factor}, unrecorded",
         c do
      invited = unconfirmed_person_fixture()
      {:ok, named} = Accounts.rename_person(Scope.for_person(c.nobody), c.nobody, "Ada")

      conn = c.conn |> as(c.reader) |> get("/api/v1/people")
      people = json_response(conn, 200)["people"]

      assert %{
               "id" => named.id,
               "email" => named.email,
               "name" => "Ada",
               "state" => "joined",
               "second_factor" => false
             } in people

      assert Enum.any?(people, &(&1["id"] == invited.id and &1["state"] == "invited"))
      assert rows("person.read", :allowed) == []
    end

    test "lists the disabled only to a manager, and refuses a reader who asks, recorded", c do
      {:ok, _} = Accounts.disable_person(Scope.for_person(c.administrator), c.nobody)

      refute c.nobody.id in ids(c.conn |> as(c.reader) |> get("/api/v1/people"))

      assert c.conn |> as(c.reader) |> get("/api/v1/people?state=disabled") |> json_response(403)

      assert [%{reason: "forbidden", via: :api, capability: "ehos.people.manage"}] =
               rows("person.read", :refused)

      assert [c.nobody.id] ==
               ids(c.conn |> as(c.administrator) |> get("/api/v1/people?state=disabled"))
    end

    test "refuses someone who holds neither, recorded", c do
      conn = c.conn |> as(c.nobody) |> get("/api/v1/people")

      assert %{
               "error" => "forbidden",
               "message" => "Reading the people needs ehos.people.read" <> _
             } =
               json_response(conn, 403)

      assert [%{reason: "forbidden", via: :api, capability: "ehos.people.read"}] =
               rows("person.read", :refused)
    end

    test "refuses a call without a credential", c do
      assert c.conn |> get("/api/v1/people") |> json_response(401)
    end

    test "pages by email with a cursor in Link, until the last page", c do
      for _ <- 1..3, do: person_fixture()
      everyone = ids(c.conn |> as(c.reader) |> get("/api/v1/people?limit=500"))

      {seen, _} =
        Enum.reduce_while(1..20, {[], "/api/v1/people?limit=2"}, fn _, {seen, path} ->
          conn = c.conn |> as(c.reader) |> get(path)
          seen = seen ++ ids(conn)

          case get_resp_header(conn, "link") do
            [link] ->
              [_, next] = Regex.run(~r/<([^>]+)>; rel="next"/, link)
              uri = URI.parse(next)
              {:cont, {seen, uri.path <> "?" <> uri.query}}

            [] ->
              {:halt, {seen, nil}}
          end
        end)

      assert seen == everyone
    end

    test "filters by a prefix of the name or the email, with LIKE's characters taken literally",
         c do
      {:ok, ada} = Accounts.rename_person(Scope.for_person(c.nobody), c.nobody, "Ada_Lovelace")
      prefix = ada.email |> String.split("@") |> hd()

      assert [ada.id] == ids(c.conn |> as(c.reader) |> get("/api/v1/people?q=Ada_"))
      assert [ada.id] == ids(c.conn |> as(c.reader) |> get("/api/v1/people?q=#{prefix}"))
      assert [] == ids(c.conn |> as(c.reader) |> get("/api/v1/people?q=%25"))
    end

    test "answers 422, unrecorded, to a query it cannot read", c do
      for query <- [
            "state=gone",
            "state=",
            "limit=0",
            "limit=501",
            "limit=ten",
            "q=",
            "after=not-a-cursor",
            "after=" <> Base.url_encode64(~s(["a@b", "not-a-uuid"]), padding: false),
            "after=" <>
              Base.url_encode64(Jason.encode!(["a\u0000b", Ecto.UUID.generate()]), padding: false),
            "q=" <> String.duplicate("a", 2049)
          ] do
        assert c.conn |> as(c.reader) |> get("/api/v1/people?" <> query) |> json_response(422),
               query
      end

      assert rows("person.read", :refused) == []
    end
  end

  describe "GET /api/v1/people/:id" do
    test "answers one person to a reader, a disabled one included", c do
      {:ok, _} = Accounts.disable_person(Scope.for_person(c.administrator), c.nobody)

      conn = c.conn |> as(c.reader) |> get("/api/v1/people/#{c.nobody.id}")
      assert %{"id" => id, "state" => "disabled"} = json_response(conn, 200)["person"]
      assert id == c.nobody.id
    end

    test "refuses alike whether the id exists or not, before looking it up", c do
      missing = Ecto.UUID.generate()
      a = c.conn |> as(c.nobody) |> get("/api/v1/people/#{c.reader.id}") |> json_response(403)
      b = c.conn |> as(c.nobody) |> get("/api/v1/people/#{missing}") |> json_response(403)
      assert a == b
      assert length(rows("person.read", :refused)) == 2
    end

    test "answers 404 for an id that is not a person's", c do
      assert c.conn
             |> as(c.reader)
             |> get("/api/v1/people/#{Ecto.UUID.generate()}")
             |> json_response(404)

      assert c.conn |> as(c.reader) |> get("/api/v1/people/nope") |> json_response(404)
    end
  end

  describe "POST /api/v1/people" do
    test "a manager invites someone with a name; the answer carries no link", c do
      email = unique_person_email()

      conn = c.conn |> as(c.administrator) |> post("/api/v1/people", %{email: email, name: "Ada"})
      body = json_response(conn, 201)

      assert %{"email" => ^email, "name" => "Ada", "state" => "invited"} = body["person"]
      assert body["delivery"] == "mailed"
      refute conn.resp_body =~ "log-in"
      assert [%{via: :api}] = rows("person.invite", :allowed)
      # D-131: an invitation through the API lets the person in, as the console's does.
      assert Ehos.Authority.console?(Ehos.Accounts.get_person_by_email(email))
    end

    test "a reader is refused once, recorded, and nobody is invited, whatever the body", c do
      email = unique_person_email()

      assert c.conn |> as(c.reader) |> post("/api/v1/people", %{}) |> json_response(403)

      assert c.conn
             |> as(c.reader)
             |> post("/api/v1/people", %{email: email})
             |> json_response(403)

      refute Accounts.get_person_by_email(email)

      assert [_, _] = refused = rows("person.invite", :refused)

      assert Enum.all?(
               refused,
               &match?(%{reason: "forbidden", via: :api, capability: "ehos.people.manage"}, &1)
             )
    end

    test "answers 422 for a missing or non-text email, and for a name D-75 refuses", c do
      assert c.conn |> as(c.administrator) |> post("/api/v1/people", %{}) |> json_response(422)

      assert c.conn
             |> as(c.administrator)
             |> post("/api/v1/people", %{email: 1})
             |> json_response(422)

      conn =
        c.conn
        |> as(c.administrator)
        |> post("/api/v1/people", %{email: unique_person_email(), name: "a\nb"})

      assert %{
               "error" => "invalid",
               "message" => "Some fields do not fit: name " <> _,
               "fields" => %{"name" => [_ | _]}
             } =
               json_response(conn, 422)
    end

    test "answers 409 for someone who has joined", c do
      conn = c.conn |> as(c.administrator) |> post("/api/v1/people", %{email: c.nobody.email})

      assert json_response(conn, 409) == %{
               "error" => "joined",
               "message" =>
                 "They have joined already. They can ask for a sign-in link on the sign-in page."
             }
    end
  end

  describe "inviting someone disabled" do
    # #335: `disabled` alone is the caller's own account, which ehosctl answers by signing in.
    test "answers 409 person_disabled, not the caller's own disabled", c do
      {:ok, _} = Accounts.disable_person(Scope.for_person(c.administrator), c.nobody)
      conn = c.conn |> as(c.administrator) |> post("/api/v1/people", %{email: c.nobody.email})

      assert json_response(conn, 409) == %{
               "error" => "person_disabled",
               "message" => "They are disabled. Enable them, then invite them again."
             }
    end
  end

  describe "PATCH /api/v1/people/:id" do
    test "a manager changes a name, and nothing else", c do
      conn =
        c.conn |> as(c.administrator) |> patch("/api/v1/people/#{c.nobody.id}", %{name: "Grace"})

      assert json_response(conn, 200)["person"]["name"] == "Grace"

      conn =
        c.conn
        |> as(c.administrator)
        |> patch("/api/v1/people/#{c.nobody.id}", %{name: "Ada", email: "mallory@example.com"})

      assert json_response(conn, 422) == %{
               "error" => "invalid",
               "message" => "only name can be changed; refused: email."
             }

      person = Repo.reload!(c.nobody)
      assert {person.name, person.email} == {"Grace", c.nobody.email}
    end

    test "null or blank removes the name; a name in the query string is not read", c do
      {:ok, _} = Accounts.rename_person(Scope.for_person(c.nobody), c.nobody, "Ada")

      conn =
        c.conn
        |> as(c.administrator)
        |> patch("/api/v1/people/#{c.nobody.id}?name=Mallory", %{name: nil})

      assert json_response(conn, 200)["person"]["name"] == nil

      conn =
        c.conn |> as(c.administrator) |> patch("/api/v1/people/#{c.nobody.id}?name=Mallory", %{})

      assert json_response(conn, 422)
      assert Repo.reload!(c.nobody).name == nil
    end

    test "a reader is refused whatever the body, recorded with whom it aimed at", c do
      for body <- [%{}, %{email: "x@example.com"}, %{name: 1}] do
        assert c.conn
               |> as(c.reader)
               |> patch("/api/v1/people/#{c.nobody.id}", body)
               |> json_response(403)
      end

      assert [_, _, _] = refused = rows("person.rename", :refused)
      assert Enum.all?(refused, &(&1.subject_id == c.nobody.id))
    end

    test "a reader is refused before the id is looked up, recorded", c do
      missing = Ecto.UUID.generate()

      for id <- [c.nobody.id, missing] do
        assert c.conn
               |> as(c.reader)
               |> patch("/api/v1/people/#{id}", %{name: "x"})
               |> json_response(403)
      end

      assert [%{reason: "forbidden"}, %{reason: "forbidden"}] = rows("person.rename", :refused)
      assert Repo.reload!(c.nobody).name == nil
    end
  end

  describe "disabling and enabling" do
    test "a manager disables and enables someone, recorded with via api", c do
      conn = c.conn |> as(c.administrator) |> post("/api/v1/people/#{c.nobody.id}/disable")
      assert json_response(conn, 200)["person"]["state"] == "disabled"
      assert Person.disabled?(Repo.reload!(c.nobody))

      conn = c.conn |> as(c.administrator) |> post("/api/v1/people/#{c.nobody.id}/enable")
      assert json_response(conn, 200)["person"]["state"] == "joined"

      assert [%{via: :api}] = rows("person.disable", :allowed)
      assert [%{via: :api}] = rows("person.enable", :allowed)
    end

    test "nobody disables themselves; a reader is refused; a missing id is 404", c do
      conn = c.conn |> as(c.administrator) |> post("/api/v1/people/#{c.administrator.id}/disable")

      assert json_response(conn, 409) == %{
               "error" => "self",
               "message" => "You cannot disable yourself."
             }

      assert %{
               "error" => "forbidden",
               "message" => "You cannot invite, rename, disable or enable people" <> _
             } =
               c.conn
               |> as(c.reader)
               |> post("/api/v1/people/#{c.nobody.id}/disable")
               |> json_response(403)

      assert c.conn
             |> as(c.administrator)
             |> post("/api/v1/people/#{Ecto.UUID.generate()}/enable")
             |> json_response(404) == %{
               "error" => "not_found",
               "message" => "That person no longer exists."
             }
    end
  end

  describe "DELETE /api/v1/people/:id/second-factors and POST .../second-factor-count" do
    @describetag evidence: "D-257"

    test "removes a person's second factors, recorded with via api", c do
      _factor = Ehos.SecondFactorFixtures.second_factor_fixture(c.nobody)

      conn =
        c.conn |> as(c.administrator) |> delete("/api/v1/people/#{c.nobody.id}/second-factors")

      assert %{"person" => %{"id" => id, "second_factor" => false}} = json_response(conn, 200)
      assert id == c.nobody.id
      refute Accounts.second_factor?(c.nobody)

      assert [%{via: :api, subject_id: subject, capability: "ehos.people.manage"}] =
               rows("person.second_factors_remove", :allowed)

      assert subject == c.nobody.id
    end

    test "lets a person enter codes again, and keeps their factors", c do
      _factor = Ehos.SecondFactorFixtures.second_factor_fixture(c.nobody)

      conn =
        c.conn
        |> as(c.administrator)
        |> post("/api/v1/people/#{c.nobody.id}/second-factor-count")

      assert %{"person" => %{"second_factor" => true}} = json_response(conn, 200)
      assert [%{via: :api}] = rows("person.second_factor_count", :allowed)
    end

    test "refuses a person with no second factor, and oneself", c do
      assert %{"error" => "no_second_factor"} =
               c.conn
               |> as(c.administrator)
               |> delete("/api/v1/people/#{c.nobody.id}/second-factors")
               |> json_response(409)

      assert %{"error" => "self"} =
               c.conn
               |> as(c.administrator)
               |> post("/api/v1/people/#{c.administrator.id}/second-factor-count")
               |> json_response(409)
    end
  end

  describe "POST /api/v1/people/:id/mailbox-codes" do
    @describetag evidence: "D-257"

    test "gives a people manager a code once, for its purpose, recorded with via api", c do
      {:ok, _person} =
        Accounts.request_email_change(
          Scope.for_person(c.nobody),
          %{"email" => unique_person_email()},
          &"https://x/#{&1}"
        )

      conn =
        c.conn
        |> as(c.administrator)
        |> post("/api/v1/people/#{c.nobody.id}/mailbox-codes", %{"purpose" => "email_change"})

      assert %{
               "person" => %{"id" => id},
               "purpose" => "email_change",
               "code" => code,
               "expires_at" => expires_at
             } = json_response(conn, 201)

      assert id == c.nobody.id
      assert code =~ ~r/^[A-Z2-9]{5}-[A-Z2-9]{5}$/
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert {:ok, _at, 0} = DateTime.from_iso8601(expires_at)

      assert [%{via: :api, subject_id: subject, capability: "ehos.people.manage"}] =
               rows("person.mailbox_code", :allowed)

      assert subject == c.nobody.id
      refute inspect(Repo.all(Event)) =~ code
    end

    test "the code stands in for the person's old mailbox", c do
      new_email = unique_person_email()
      scope = Scope.for_person(c.nobody)

      {:ok, _person} =
        Accounts.request_email_change(scope, %{"email" => new_email}, &"https://x/#{&1}")

      %{"code" => code} =
        c.conn
        |> as(c.administrator)
        |> post("/api/v1/people/#{c.nobody.id}/mailbox-codes", %{"purpose" => "email_change"})
        |> json_response(201)

      assert {:ok, {:waiting, %{old_confirmed?: true}}} =
               Accounts.confirm_email_change_with_code(
                 scope,
                 Accounts.email_change(scope).id,
                 code
               )
    end

    test "is refused while no change of address waits for it, with 409", c do
      assert c.conn
             |> as(c.administrator)
             |> post("/api/v1/people/#{c.nobody.id}/mailbox-codes", %{"purpose" => "email_change"})
             |> json_response(409) == %{
               "error" => "no_change",
               "message" =>
                 "EHOS did not give a code. The person has no change of email address that " <>
                   "waits for their present mailbox. Ask them to ask for the change first."
             }
    end

    test "nobody gives one to themselves; a reader is refused; a missing id is 404", c do
      assert c.conn
             |> as(c.administrator)
             |> post("/api/v1/people/#{c.administrator.id}/mailbox-codes", %{
               "purpose" => "email_change"
             })
             |> json_response(409) == %{
               "error" => "self",
               "message" =>
                 "You cannot give yourself a code. Ask another person who manages people."
             }

      assert %{"error" => "forbidden"} =
               c.conn
               |> as(c.reader)
               |> post("/api/v1/people/#{c.nobody.id}/mailbox-codes", %{
                 "purpose" => "email_change"
               })
               |> json_response(403)

      assert ["forbidden", "self"] ==
               "person.mailbox_code" |> rows(:refused) |> Enum.map(& &1.reason) |> Enum.sort()

      assert %{"error" => "not_found"} =
               c.conn
               |> as(c.administrator)
               |> post("/api/v1/people/#{Ecto.UUID.generate()}/mailbox-codes", %{
                 "purpose" => "email_change"
               })
               |> json_response(404)
    end

    test "refuses a purpose it does not know, and a code without mail", c do
      assert %{
               "error" => "invalid",
               "message" => "purpose must be email_change or second_factor."
             } =
               c.conn
               |> as(c.administrator)
               |> post("/api/v1/people/#{c.nobody.id}/mailbox-codes", %{"purpose" => "anything"})
               |> json_response(422)

      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)

      assert %{"error" => "mail_required"} =
               c.conn
               |> as(c.administrator)
               |> post("/api/v1/people/#{c.nobody.id}/mailbox-codes", %{
                 "purpose" => "email_change"
               })
               |> json_response(409)
    end
  end
end
