defmodule Ehos.Accounts.PersonNotifierTest do
  # Swaps the node's mail adapter, which every other test reads.
  use Ehos.DataCase, async: false

  import ExUnit.CaptureLog
  import Ehos.AccountsFixtures

  alias Ehos.Accounts.{Person, PersonNotifier}

  @moduletag evidence: "D-36"

  setup do
    mailer = Application.fetch_env!(:ehos, Ehos.Mailer)

    Application.put_env(
      :ehos,
      Ehos.Mailer,
      Keyword.put(mailer, :adapter, Ehos.RefusingMailAdapter)
    )

    on_exit(fn -> Application.put_env(:ehos, Ehos.Mailer, mailer) end)
  end

  test "a message the relay refuses is logged with the reason, not with the recipient" do
    person = %Person{email: unique_person_email()}

    log =
      capture_log(fn ->
        assert {:error, _reason} =
                 PersonNotifier.deliver_login_instructions(person, "http://ehos.test/x")
      end)

    assert log =~ "could not send"
    assert log =~ "550 relay refused"
    refute log =~ person.email
  end
end
