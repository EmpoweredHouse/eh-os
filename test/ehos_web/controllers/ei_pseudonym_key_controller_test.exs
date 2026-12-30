defmodule EhosWeb.EiPseudonymKeyControllerTest do
  # D-EI: the pseudonym key of the `ei` role through EHOS's API: its fingerprint, the one of another
  # key the role offers, and the act that takes it, for whoever manages the recipients alone. It
  # asks for no license: no test here installs one.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.EiRecipientsFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Audit.Event
  alias Ehos.EiReads.PseudonymFingerprint
  alias Ehos.EiRecipients.Recipient
  alias Ehos.Repo

  @moduletag evidence: "D-EI"

  @pinned String.duplicate("a1", 32)
  @offered String.duplicate("b2", 32)
  @path "/api/v1/ei-pseudonym-key"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    file = ei_recipient_fixture(Scope.for_person(administrator))
    %{administrator: administrator, recipient_id: file.recipient_id}
  end

  test "gives the key pinned and the one offered, and takes the one offered", c do
    assert read(c) == %{
             "pinned" => nil,
             "pinnedAt" => nil,
             "offered" => nil,
             "offeredAt" => nil,
             "acceptable" => false
           }

    refused_read(c)

    assert %{"pinned" => @pinned, "offered" => @offered, "offeredAt" => at, "acceptable" => true} =
             read(c)

    assert {:ok, _at, 0} = DateTime.from_iso8601(at)

    assert %{"pinned" => @offered, "offered" => nil} =
             c.conn
             |> as(c.administrator)
             |> post(@path, %{"fingerprint" => @offered})
             |> json_response(200)

    assert Repo.get!(Recipient, c.recipient_id).pseudonym_generation == 2
  end

  test "refuses a key the role does not offer, and keeps the one it has", c do
    refused_read(c)

    for body <- [%{"fingerprint" => @pinned}, %{"fingerprint" => ["x"]}, %{"other" => @offered}] do
      assert c.conn |> as(c.administrator) |> post(@path, body) |> json_response(409) == %{
               "error" => "key_not_offered",
               "message" =>
                 "EHOS kept the key it has. The ei role did not offer a key of this fingerprint " <>
                   "at the last read, or EHOS replaced that key before. Read the key again to see " <>
                   "what the role offers."
             },
             inspect(body)
    end

    assert %{"pinned" => @pinned} = read(c)
    assert Repo.get!(Recipient, c.recipient_id).pseudonym_generation == 1
  end

  test "is refused, and recorded, to a person who does not manage recipients", c do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    assert %{"error" => "forbidden"} =
             c.conn |> as(operator) |> get(@path) |> json_response(403)

    assert %{"error" => "forbidden"} =
             c.conn
             |> as(operator)
             |> post(@path, %{"fingerprint" => @offered})
             |> json_response(403)

    assert Repo.all(
             from e in Event,
               where: e.actor_id == ^operator.id and like(e.action, "ei_pseudonym_key.%"),
               order_by: e.action,
               select: {e.action, e.reason}
           ) == [
             {"ei_pseudonym_key.read", "missing_capability"},
             {"ei_pseudonym_key.renew", "missing_capability"}
           ]
  end

  # What a read with another key leaves: the key pinned before it, and the refusal's row.
  defp refused_read(c) do
    Repo.insert!(%PseudonymFingerprint{fingerprint: @pinned})

    Audit.refused(Scope.recipient(%{id: c.recipient_id}), "ei.read", :pseudonym_key_changed,
      details: %{"kind" => "catalog", "offered" => @offered}
    )
  end

  defp read(c), do: c.conn |> as(c.administrator) |> get(@path) |> json_response(200)

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end
end
