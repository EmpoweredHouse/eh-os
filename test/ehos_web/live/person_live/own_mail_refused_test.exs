defmodule EhosWeb.PersonLive.OwnMailRefusedTest do
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures

  alias Ehos.Accounts
  alias Ehos.Audit.Event
  alias Ehos.Repo

  @moduletag evidence: "D-36"

  # The fixture mails the person their first link, so it runs before the relay refuses.
  setup do
    person = person_fixture()
    mock_deliver_refused()
    %{person: person}
  end

  defp allowed(action),
    do: Repo.all(from e in Event, where: e.action == ^action and e.outcome == :allowed)

  test "an email change the relay refuses says so, and the request stays recorded", %{
    conn: conn,
    person: person
  } do
    {:ok, lv, _html} = conn |> log_in_person(person) |> live(~p"/people/settings")

    {html, _log} =
      with_log(fn ->
        lv
        |> form("#email_form", %{"person" => %{"email" => unique_person_email()}})
        |> render_submit()
      end)

    assert html =~ "EHOS could not send the link."
    assert [%Event{}] = allowed("person.email_change_request")
  end

  test "a sign-in link the relay refuses is not mailed, and the request stays recorded", %{
    person: person
  } do
    {result, _log} =
      with_log(fn ->
        Accounts.request_login_link(nil, person.email, &"https://ehos.test/people/log-in/#{&1}")
      end)

    assert result == {:error, :not_mailed}
    assert [%Event{}] = allowed("session.link_request")
  end

  # A relay that refuses every message.
  defp mock_deliver_refused,
    do:
      Hammox.stub(Ehos.Mailer.DeliveryMock, :deliver, fn _email ->
        {:error, {:permanent_failure, "550 relay refused"}}
      end)
end
