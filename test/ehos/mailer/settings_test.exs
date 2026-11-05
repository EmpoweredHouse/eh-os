defmodule Ehos.Mailer.SettingsTest do
  # D-36: mail is sent only where SMTP is configured, from MAIL_FROM through SMTP_HOST; the
  # defaults are here, in the function config/runtime.exs calls (D-160).
  use ExUnit.Case, async: true

  alias Ehos.Mailer.Settings

  @moduletag evidence: "D-36"

  doctest Settings

  describe "from_env!/2" do
    test "with SMTP_HOST, sends from MAIL_FROM through that host" do
      env = %{"SMTP_HOST" => "smtp-relay.example.com", "MAIL_FROM" => "no-reply@example.com"}

      assert {mailer, mail} = Settings.from_env!(env, "ehos.example.com")

      assert mail == [
               enabled: true,
               from: "no-reply@example.com",
               relay: "smtp-relay.example.com"
             ]

      assert mailer[:adapter] == Swoosh.Adapters.SMTP
      assert mailer[:relay] == "smtp-relay.example.com"
    end

    test "without SMTP_HOST, sends nothing and has no relay" do
      assert Settings.from_env!(%{"SMTP_HOST" => ""}, "ehos.example.com") ==
               {nil, [enabled: false, from: "ehos@ehos.example.com", relay: nil]}
    end

    test "refuses SMTP settings that are incomplete, naming what is missing" do
      assert_raise ArgumentError,
                   "MAIL_FROM is required when SMTP_HOST is set: the address EHOS sends mail from",
                   fn -> Settings.from_env!(%{"SMTP_HOST" => "smtp.example.com"}, "ehos.test") end
    end
  end

  describe "the implementation" do
    use Hammox.Protect, module: Ehos.Mailer.SettingsImpl, behaviour: Settings

    test "answers config :ehos, :mail, as the behaviour types it" do
      mail = Application.fetch_env!(:ehos, :mail)

      assert {enabled?(), from(), relay()} == {mail[:enabled], mail[:from], mail[:relay]}
    end
  end
end
