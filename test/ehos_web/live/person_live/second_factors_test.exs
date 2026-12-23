defmodule EhosWeb.PersonLive.SecondFactorsTest do
  # D-257: the page of a person's own second factors, before its route opens: a phone added with
  # its QR code, named again and removed, and new recovery codes shown once.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Phoenix.LiveViewTest
  import Ehos.SecondFactorFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias EhosWeb.PersonLive.Settings.SecondFactors

  @moduletag evidence: "D-257"

  setup do
    %{person: person_fixture() |> set_password()}
  end

  test "has no route yet: nobody can add a factor before the step that opens it" do
    refute Enum.any?(Phoenix.Router.routes(EhosWeb.Router), &(&1.plug == SecondFactors))
  end

  test "adds a first phone with a people manager's code, and shows its codes once", c do
    {:ok, lv, _html} = open(c.person, {:password, nil})

    {:ok, {mailbox_code, _at}} =
      Accounts.give_mailbox_code(manager_scope(), c.person, :second_factor)

    assert has_element?(lv, "#no-factors")
    assert has_element?(lv, "#mailbox-needed")

    lv |> element("#start-phone") |> render_click()
    assert has_element?(lv, "svg#phone-qr path")
    key = lv |> element("#phone-key") |> render() |> LazyHTML.from_fragment() |> LazyHTML.text()
    secret = key |> String.replace(" ", "") |> Base.decode32!(padding: false)

    lv
    |> form("#phone_form",
      phone: %{name: "Work phone", code: app_code(secret), mailbox_code: mailbox_code}
    )
    |> render_submit()

    assert has_element?(lv, "#recovery-codes li", ~r/^[A-Z2-9]/)
    assert lv |> element("#recovery-codes") |> render() =~ "does not show them again"
    assert [%{name: "Work phone"}] = factors(c.person)
    refute has_element?(lv, "#new-phone")

    # The session in use counts the code just given: the page goes on without a sign-in.
    lv |> element("#new-recovery-codes") |> render_click()
    assert has_element?(lv, "#recovery-codes")
  end

  test "asks for the mailbox before a first phone after a password", c do
    {:ok, lv, _html} = open(c.person, {:password, nil})

    assert has_element?(lv, "#mailbox-needed")
    lv |> element("#start-phone") |> render_click()
    secret = phone_secret(lv)

    html =
      lv
      |> form("#phone_form", phone: %{name: "Phone", code: app_code(secret)})
      |> render_submit()

    assert html =~ "Open the link that EHOS mailed you"
    assert factors(c.person) == []

    lv |> element("#mail-link") |> render_click()
    assert_received {:email, %Swoosh.Email{subject: "Add a second factor" <> _}}
  end

  test "a refusal adds nothing and keeps the name", c do
    {:ok, lv, _html} = open(c.person, {:password, nil})
    lv |> element("#start-phone") |> render_click()
    secret = phone_secret(lv)

    html =
      lv
      |> form("#phone_form", phone: %{name: "Phone", code: wrong_app_code(secret)})
      |> render_submit()

    assert html =~ "Open the link that EHOS mailed you"
    assert lv |> element("#phone_name") |> render() =~ ~s(value="Phone")
    assert factors(c.person) == []
  end

  describe "a person who has a phone" do
    setup c do
      second_factor_fixture(c.person)
      [factor] = factors(c.person)
      %{factor: factor}
    end

    test "names it again", c do
      {:ok, lv, _html} = open(c.person, {:password, :totp})

      lv
      |> form("#rename-#{c.factor.id}", factor: %{id: c.factor.id, name: "Old phone"})
      |> render_submit()

      assert [%{name: "Old phone"}] = factors(c.person)
    end

    test "removes it", c do
      {:ok, lv, _html} = open(c.person, {:password, :totp})

      lv |> element("#remove-#{c.factor.id}") |> render_click()

      assert factors(c.person) == []
      assert has_element?(lv, "#no-factors")
    end

    test "makes new recovery codes", c do
      {:ok, lv, _html} = open(c.person, {:password, :totp})

      lv |> element("#new-recovery-codes") |> render_click()

      assert lv
             |> element("#recovery-codes")
             |> render()
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("li")
             |> Enum.count() == 10
    end

    # #2831: a phone under the key in use would stop working when the database's key comes back.
    test "adds no phone while EHOS runs with another key than the database's", c do
      {:ok, lv, _html} = open(c.person, {:password, :totp})

      Ehos.Repo.query!("UPDATE second_factors SET totp_secret = $1 WHERE id = $2", [
        foreign_ciphertext(),
        Ecto.UUID.dump!(c.factor.id)
      ])

      lv |> element("#start-phone") |> render_click()
      secret = phone_secret(lv)

      html =
        lv
        |> form("#phone_form", phone: %{name: "New phone", code: app_code(secret)})
        |> render_submit()

      assert html =~ "runs with another key of second factors"
      assert [%{name: name}] = factors(c.person)
      refute name == "New phone"
    end

    test "is sent to sign in again after a sign-in without the code", c do
      assert {:error, {:redirect, %{to: "/people/reauthenticate"}}} =
               open(c.person, {:password, nil})
    end
  end

  # A secret encrypted under a key the vault does not hold, as a restore without its key leaves.
  defp foreign_ciphertext do
    {:ok, ciphertext} =
      Cloak.Ciphers.AES.GCM.encrypt(:crypto.strong_rand_bytes(20),
        key: :crypto.strong_rand_bytes(32),
        tag: "AES.GCM.V1",
        iv_length: 12
      )

    ciphertext
  end

  defp open(person, factors) do
    token = session_token_with(person, factors)

    build_conn()
    |> Phoenix.ConnTest.init_test_session(%{person_token: token})
    |> live_isolated(SecondFactors, session: %{"person_token" => token})
  end

  defp manager_scope do
    manager = person_fixture()
    Ehos.AuthorityFixtures.bind_role(manager, "ehos.administrator")
    Scope.for_person(manager)
  end

  defp phone_secret(lv) do
    lv
    |> element("#phone-key")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.replace(" ", "")
    |> Base.decode32!(padding: false)
  end

  defp factors(person),
    do: Accounts.list_own_second_factors(Scope.for_person(person))
end
