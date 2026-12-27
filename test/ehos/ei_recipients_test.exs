defmodule Ehos.EiRecipientsTest do
  # D-EI: the installation administrator adds and removes the recipients of the `ei` role and their
  # keys; a key file is answered once, its private half kept nowhere, and every change is recorded.
  # A new recipient, and a key that ends later than every key the recipient ever had, ask for an
  # Enterprise license that names `empowered_intelligence_export` (D-260); nothing else does.
  #
  # Not async: the licensing node's process runs under its own name, as a release starts it, and
  # reads the clock and the database the test owns, as global mocks and a shared sandbox give them.
  use Ehos.DataCase, async: false, group: :licensing

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.EiLicenseFixtures
  import Ehos.EiRecipientsFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Authority.Principal
  alias Ehos.Credentials
  alias Ehos.EiReads
  alias Ehos.EiRecipients
  alias Ehos.EiRecipients.{Key, KeyFile, Recipient}
  alias Ehos.Principals
  alias Ehos.RoleBindings

  doctest Ehos.EiRecipients.Settings

  @moduletag evidence: "D-EI"

  setup :verify_on_exit!

  setup do
    licensing = start_licensing()
    stub_ei_address()
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{admin: Scope.for_person(administrator), administrator: administrator, licensing: licensing}
  end

  defp licensed(c), do: license(c.licensing, c.admin)

  describe "adding a recipient" do
    setup :licensed

    test "answers its key file once, with the private half, and keeps only the public one", c do
      name = unique_recipient_name()

      assert {:ok, %KeyFile{} = file} = EiRecipients.add(c.admin, %{"name" => name})

      document = KeyFile.document(file)
      %{"privateJwk" => private} = document
      kid = private["kid"]
      public = private |> JOSE.JWK.from_map() |> JOSE.JWK.to_public()

      assert Map.delete(document, "notAfter") == %{
               "format" => "ehos.ei_key/v1",
               "recipient" => %{"id" => file.recipient_id, "name" => name},
               "clientId" => "recipient:" <> file.recipient_id,
               "tokenEndpoint" => Credentials.issuer() <> "/oauth/token",
               "roleAddress" => ei_address(),
               "privateJwk" => private
             }

      assert Map.keys(private) |> Enum.sort() == ["crv", "d", "kid", "kty", "x"]
      assert {private["kty"], private["crv"]} == {"OKP", "Ed25519"}
      assert kid == JOSE.JWK.thumbprint(public)
      assert file.recipient_id == String.downcase(file.recipient_id)

      assert document["notAfter"] == "2031-01-15T00:00:00Z"

      key = Repo.get!(Key, kid)
      refute Map.has_key?(key.public_jwk, "d")
      assert key.public_jwk["x"] == private["x"]
      assert Repo.get!(Principal, file.recipient_id).kind == :recipient

      assert {:ok, [listed]} = only(EiRecipients.list(c.admin), file.recipient_id)

      assert listed == %{
               id: file.recipient_id,
               name: name,
               client_id: "recipient:" <> file.recipient_id,
               address: ei_address(),
               pseudonym_generation: 1,
               last_end: ~U[2031-01-15 00:00:00Z],
               keys: [
                 %{kid: kid, not_after: ~U[2031-01-15 00:00:00Z], added_at: key.inserted_at}
               ]
             }

      assert [%Event{outcome: :allowed} = event] = rows("ei_recipient.add", file.recipient_id)
      assert event.details == %{"name" => name, "kid" => kid, "not_after" => document["notAfter"]}
      assert {event.actor_id, event.via} == {c.administrator.id, :console}
    end

    test "leaves the private half out of what is shown of the key file", c do
      {:ok, file} = EiRecipients.add(c.admin, %{"name" => unique_recipient_name()})

      refute inspect(file) =~ file.private_jwk["d"]
      refute inspect(Repo.all(Event)) =~ file.private_jwk["d"]
      refute inspect(Repo.all(Key)) =~ file.private_jwk["d"]
    end

    test "takes a key's life in days, from 1 to 365, and refuses any other, recorded", c do
      assert {:ok, %KeyFile{not_after: ~U[2030-01-16 00:00:00Z]}} =
               EiRecipients.add(c.admin, %{
                 "name" => unique_recipient_name(),
                 "expiresInDays" => 1
               })

      for days <- [0, 366, "30", 1.5] do
        assert EiRecipients.add(c.admin, %{
                 "name" => unique_recipient_name(),
                 "expiresInDays" => days
               }) ==
                 {:error, :invalid_expiry}
      end

      assert length(refused("ei_recipient.add", "invalid_expiry")) == 4
    end

    test "refuses a field it does not take, and adds nothing, recorded", c do
      name = unique_recipient_name()

      assert EiRecipients.add(c.admin, %{"name" => name, "expiresInDay" => 7}) ==
               {:error, :invalid}

      assert [_invalid] = refused("ei_recipient.add", "invalid")
      assert {:ok, recipients} = EiRecipients.list(c.admin)
      refute Enum.any?(recipients, &(&1.name == name))
    end

    test "refuses a name that is empty, not a label, or a live recipient's; a removed one's is free",
         c do
      name = unique_recipient_name()
      file = ei_recipient_fixture(c.admin, %{"name" => name})

      assert EiRecipients.add(c.admin, %{"name" => name}) == {:error, :taken}
      assert EiRecipients.add(c.admin, %{"name" => ""}) == {:error, :invalid_name}
      assert EiRecipients.add(c.admin, %{"name" => "line\nbreak"}) == {:error, :invalid_name}
      assert EiRecipients.add(c.admin, %{}) == {:error, :invalid_name}

      assert [_taken] = refused("ei_recipient.add", "taken")
      assert length(refused("ei_recipient.add", "invalid_name")) == 3

      {:ok, _removed} = EiRecipients.remove(c.admin, file.recipient_id)
      assert {:ok, again} = EiRecipients.add(c.admin, %{"name" => name})
      assert again.recipient_id != file.recipient_id
    end

    test "is refused while the installation runs no ei role, recorded", c do
      stub_ei_address(nil)

      assert EiRecipients.add(c.admin, %{"name" => unique_recipient_name()}) ==
               {:error, :not_enabled}

      assert [_refused] = refused("ei_recipient.add", "not_enabled")
      assert Repo.aggregate(from(p in Principal, where: p.kind == :recipient), :count) == 0
    end
  end

  describe "who may manage recipients" do
    test "only the installation administrator; anyone else is refused, each recorded", c do
      file = ei_recipient_fixture(c.admin)
      kid = file.private_jwk["kid"]
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      for scope <- [Scope.for_person(person_fixture()), Scope.for_person(operator), nil] do
        assert EiRecipients.list(scope) == {:error, :forbidden}

        assert EiRecipients.add(scope, %{"name" => unique_recipient_name()}) ==
                 {:error, :forbidden}

        assert EiRecipients.add_key(scope, file.recipient_id, %{}) == {:error, :forbidden}
        assert EiRecipients.remove_key(scope, file.recipient_id, kid) == {:error, :forbidden}
        assert EiRecipients.remove(scope, file.recipient_id) == {:error, :forbidden}
        refute EiRecipients.manages?(scope)
      end

      assert EiRecipients.manages?(c.admin)

      assert length(refused("ei_recipient.read", "missing_capability")) == 3

      for action <- ~w(ei_recipient.add ei_recipient_key.add ei_recipient_key.remove
                       ei_recipient.remove) do
        assert length(refused(action, "missing_capability")) == 3, action
      end

      assert {:ok, %{recipient: %{id: _}}} = EiRecipients.client(file.recipient_id)
    end
  end

  describe "the Enterprise license" do
    test "missing, not started or ended, refuses a new recipient, and says which, recorded", c do
      community_license(c.licensing, c.admin)
      assert_not_added(c, :not_licensed, nil)

      license(c.licensing, c.admin, from: 3, until: 5)
      assert_not_added(c, :starts_later, ~D[2030-01-18])

      after_days(c.licensing, 4)
      assert {:ok, _file} = EiRecipients.add(c.admin, %{"name" => unique_recipient_name()})

      after_days(c.licensing, 2)
      assert_not_added(c, :lapsed, ~D[2030-01-20])

      assert Enum.map(refused("ei_recipient.add", "enterprise_required"), & &1.details["state"])
             |> Enum.sort() == ["lapsed", "not_licensed", "starts_later"]
    end

    test "that ended refuses a key that ends later than each the recipient had, and no other",
         c do
      license(c.licensing, c.admin, until: 10)
      {:ok, first} = EiRecipients.add(c.admin, %{"name" => unique_recipient_name()})
      id = first.recipient_id
      after_days(c.licensing, 20)

      # The first key ends in 345 days, and is removed after a leak.
      {:ok, _} = EiRecipients.remove_key(c.admin, id, first.private_jwk["kid"])

      for params <- [%{}, %{"expiresInDays" => 346}] do
        assert {:error, {:enterprise_required, %{state: :lapsed, date: ~D[2030-01-25]}}} =
                 EiRecipients.add_key(c.admin, id, params)
      end

      assert [%Event{details: details}, _second] =
               refused("ei_recipient_key.add", "enterprise_required")

      assert %{"feature" => "empowered_intelligence_export", "id" => ^id} = details

      # The list says until when a key needs no license, the removed key's end included.
      assert {:ok, [%{keys: [], last_end: ~U[2031-01-15 00:00:00Z]}]} = EiRecipients.list(c.admin)

      assert {:ok, %KeyFile{not_after: ~U[2031-01-15 00:00:00Z]}} =
               EiRecipients.add_key(c.admin, id, %{"expiresInDays" => 345})
    end

    test "is asked for before the room for a key, so nobody removes a key for nothing", c do
      community_license(c.licensing, c.admin)
      # Another recipient's longer key gives this one no later end.
      _other = ei_recipient_fixture(c.admin, %{"expiresInDays" => 300})
      first = ei_recipient_fixture(c.admin, %{"expiresInDays" => 30})
      _second = ei_key_fixture(c.admin, first, 30)

      assert {:error, {:enterprise_required, %{state: :not_licensed}}} =
               EiRecipients.add_key(c.admin, first.recipient_id, %{"expiresInDays" => 31})

      assert EiRecipients.add_key(c.admin, first.recipient_id, %{"expiresInDays" => 30}) ==
               {:error, :two_keys}
    end

    test "that ended leaves a recipient reading until its key ends, and every removal allowed",
         c do
      license(c.licensing, c.admin, until: 10)
      {:ok, file} = EiRecipients.add(c.admin, %{"name" => unique_recipient_name()})
      {:ok, other} = EiRecipients.add(c.admin, %{"name" => unique_recipient_name()})
      {id, kid} = {file.recipient_id, file.private_jwk["kid"]}

      after_days(c.licensing, 364)
      assert {:ok, %{id: ^id}} = EiRecipients.live(id, kid)
      assert {:ok, %{jwks: [%{"kid" => ^kid}]}} = EiRecipients.client(id)
      assert {:ok, %{recipient: %{id: ^id}}} = EiReads.catalog(catalog_params(file))

      assert {:ok, [_, _]} = EiRecipients.list(c.admin)
      assert {:ok, _} = EiRecipients.remove(c.admin, other.recipient_id)

      after_days(c.licensing, 1)
      assert EiRecipients.live(id, kid) == :error
      assert EiRecipients.client(id) == :error
    end

    test "is asked for after the capability", c do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")
      file = ei_recipient_fixture(c.admin, %{"expiresInDays" => 30})

      for scope <- [Scope.for_person(operator), nil] do
        assert EiRecipients.add(scope, %{"name" => unique_recipient_name()}) ==
                 {:error, :forbidden}

        assert EiRecipients.add_key(scope, file.recipient_id, %{}) == {:error, :forbidden}
      end
    end
  end

  describe "a recipient's keys" do
    setup :licensed

    test "a second key is added; a third is refused while two are live; removing one frees room",
         c do
      first = ei_recipient_fixture(c.admin)
      id = first.recipient_id

      assert {:ok, %KeyFile{recipient_id: ^id} = second} =
               EiRecipients.add_key(c.admin, id, %{"expiresInDays" => 30})

      assert second.private_jwk["kid"] != first.private_jwk["kid"]
      assert EiRecipients.add_key(c.admin, id, %{}) == {:error, :two_keys}

      assert {:ok, %{kid: kid}} = EiRecipients.remove_key(c.admin, id, first.private_jwk["kid"])
      assert kid == first.private_jwk["kid"]
      assert {:ok, %KeyFile{}} = EiRecipients.add_key(c.admin, id, %{})

      assert [_two_keys] = refused("ei_recipient_key.add", "two_keys")
      assert length(rows("ei_recipient_key.add", id)) == 2
      assert [%Event{outcome: :allowed}] = rows("ei_recipient_key.remove", id)
    end

    test "a second key with a field it does not take is refused, recorded", c do
      %{recipient_id: id} = ei_recipient_fixture(c.admin)

      for params <- [%{"expiresInDay" => 7}, %{"expiresInDays" => 7, "name" => "other"}] do
        assert EiRecipients.add_key(c.admin, id, params) == {:error, :invalid}
      end

      assert length(refused("ei_recipient_key.add", "invalid")) == 2
      assert rows("ei_recipient_key.add", id) == []
    end

    test "a key removed, or one of another recipient, is not found, recorded", c do
      first = ei_recipient_fixture(c.admin)
      other = ei_recipient_fixture(c.admin)
      kid = first.private_jwk["kid"]

      {:ok, _} = EiRecipients.remove_key(c.admin, first.recipient_id, kid)

      assert EiRecipients.remove_key(c.admin, first.recipient_id, kid) == {:error, :not_found}

      assert EiRecipients.remove_key(c.admin, first.recipient_id, other.private_jwk["kid"]) ==
               {:error, :not_found}

      assert EiRecipients.add_key(c.admin, Ecto.UUID.generate(), %{}) == {:error, :not_found}
      assert EiRecipients.add_key(c.admin, "not-an-id", %{}) == {:error, :not_found}
    end

    test "a key is live until it is removed or its end comes", c do
      file = ei_recipient_fixture(c.admin, %{"expiresInDays" => 1})
      kid = file.private_jwk["kid"]
      id = file.recipient_id
      name = file.recipient_name

      assert EiRecipients.live(id, kid) == {:ok, %{id: id, name: name, pseudonym_generation: 1}}
      assert {:ok, %{jwks: [%{"kid" => ^kid}]}} = EiRecipients.client(id)
      assert EiRecipients.live(id, "another") == :error

      after_days(c.licensing, 2)

      assert EiRecipients.live(id, kid) == :error
      assert EiRecipients.client(id) == :error
    end

    test "removing a recipient refuses every key it has at once, and keeps its principal", c do
      file = ei_recipient_fixture(c.admin)
      {:ok, second} = EiRecipients.add_key(c.admin, file.recipient_id, %{})

      assert {:ok, %{id: id, keys: keys}} = EiRecipients.remove(c.admin, file.recipient_id)
      assert id == file.recipient_id
      assert length(keys) == 2

      for kid <- [file.private_jwk["kid"], second.private_jwk["kid"]] do
        assert EiRecipients.live(id, kid) == :error
      end

      assert EiRecipients.client(id) == :error
      assert EiRecipients.remove(c.admin, id) == {:error, :not_found}
      assert {:ok, listed} = EiRecipients.list(c.admin)
      refute Enum.any?(listed, &(&1.id == id))
      assert %Recipient{removed_at: %DateTime{}} = Repo.get!(Recipient, id)
      assert Repo.get!(Principal, id).kind == :recipient
      assert [%Event{outcome: :allowed}] = rows("ei_recipient.remove", id)
    end
  end

  describe "a recipient as a principal" do
    test "is labelled by its name in the audit record", c do
      file = ei_recipient_fixture(c.admin)

      assert Principals.labels([file.recipient_id]) == %{
               file.recipient_id => %{kind: :recipient, label: "Recipient #{file.recipient_name}"}
             }
    end

    test "is bound no role, refused as no one", c do
      file = ei_recipient_fixture(c.admin)

      assert RoleBindings.bind(c.admin, file.recipient_id, "ehos.log_reader", :platform) ==
               {:error, :unknown_principal}
    end
  end

  describe "a refused token request" do
    test "is counted against the recipient it names, or one bucket for an id EHOS does not know",
         c do
      Ehos.RateLimits.stub_hits()
      file = ei_recipient_fixture(c.admin)
      client_id = "recipient:" <> file.recipient_id
      unknown = "recipient:" <> Ecto.UUID.generate()

      assert EiRecipients.token_refused(client_id, :invalid_client) == :ok
      assert EiRecipients.token_refused(unknown, :invalid_client) == :ok

      known_key = "credential.issue_refused:recipient:" <> file.recipient_id
      assert_received {:hit, ^known_key, 60_000, 60, 1}
      assert_received {:hit, "credential.issue_refused:recipient:", 60_000, 60, 1}

      rows = refused("credential.issue", "invalid_client")
      assert Enum.map(rows, & &1.actor_id) |> Enum.sort() == Enum.sort([file.recipient_id, nil])
      assert Enum.all?(rows, &(&1.via == :ei))

      assert Enum.map(rows, & &1.details["client_id"]) |> Enum.sort() ==
               Enum.sort([client_id, unknown])
    end
  end

  defp assert_not_added(c, state, date) do
    name = unique_recipient_name()

    assert EiRecipients.add(c.admin, %{"name" => name}) ==
             {:error,
              {:enterprise_required,
               %{
                 feature: "empowered_intelligence_export",
                 label: "Export to Empowered Intelligence",
                 state: state,
                 date: date
               }}}

    {:ok, recipients} = EiRecipients.list(c.admin)
    refute Enum.any?(recipients, &(&1.name == name))
  end

  # A read of the catalog as the `ei` role relays it, with a credential of the key of `file`.
  defp catalog_params(file) do
    kid = file.private_jwk["kid"]

    {:ok, %{token: token}} =
      Credentials.issue_for_recipient(
        %{id: file.recipient_id},
        "recipient:" <> file.recipient_id,
        kid,
        ei_address()
      )

    %{"subjectToken" => token, "keyFingerprint" => String.duplicate("a1", 32)}
  end

  defp only({:ok, listed}, id), do: {:ok, Enum.filter(listed, &(&1.id == id))}

  defp rows(action, subject_id),
    do:
      Repo.all(
        from e in Event,
          where: e.action == ^action and e.subject_id == ^subject_id,
          order_by: e.occurred_at
      )

  defp refused(action, reason),
    do:
      Repo.all(
        from e in Event,
          where: e.action == ^action and e.outcome == :refused and e.reason == ^reason
      )
end
