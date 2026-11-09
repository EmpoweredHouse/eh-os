defmodule Ehos.Mailer.SMTPTest do
  use ExUnit.Case, async: true

  alias Ehos.Mailer.SMTP

  @moduletag evidence: "D-36"

  doctest SMTP

  @base %{"SMTP_HOST" => "mail.example.com", "MAIL_FROM" => "ehos@example.com"}

  defp config(env) do
    {:ok, config, _from} = SMTP.from_env(Map.merge(@base, env))
    config
  end

  test "an unset or empty host sends no mail" do
    assert SMTP.from_env(%{}) == :disabled
    assert SMTP.from_env(%{"SMTP_HOST" => ""}) == :disabled
  end

  test "defaults to verified STARTTLS on port 587, without authentication" do
    assert {:ok, config, "ehos@example.com"} = SMTP.from_env(@base)

    assert config[:adapter] == Swoosh.Adapters.SMTP
    assert config[:relay] == "mail.example.com"
    assert config[:port] == 587
    assert config[:tls] == :always
    assert config[:ssl] == false
    assert config[:auth] == :never
    assert config[:tls_options][:verify] == :verify_peer
    assert config[:tls_options][:server_name_indication] == ~c"mail.example.com"
    assert config[:tls_options][:cacerts] != []
  end

  test "implicit TLS verifies the certificate on the initial connection" do
    config = config(%{"SMTP_TLS" => "implicit", "SMTP_PORT" => "465"})

    assert config[:port] == 465
    assert config[:ssl] == true
    assert config[:tls] == :never
    assert config[:sockopts][:verify] == :verify_peer
    refute Keyword.has_key?(config, :tls_options)
  end

  test "sends unencrypted only when told to" do
    config = config(%{"SMTP_TLS" => "disable", "SMTP_PORT" => "1025"})

    assert config[:ssl] == false
    assert config[:tls] == :never
    refute Keyword.has_key?(config, :tls_options)
    refute Keyword.has_key?(config, :sockopts)
  end

  test "authenticates when a username is given" do
    config = config(%{"SMTP_USERNAME" => "ehos", "SMTP_PASSWORD" => "secret"})

    assert config[:auth] == :always
    assert config[:username] == "ehos"
    assert config[:password] == "secret"
  end

  test "refuses a password without the user it belongs to" do
    assert SMTP.from_env(Map.put(@base, "SMTP_PASSWORD", "secret")) ==
             {:error, "SMTP_PASSWORD is set without SMTP_USERNAME: name the user it belongs to"}
  end

  test "refuses settings it does not understand, and names them" do
    assert SMTP.from_env(Map.put(@base, "SMTP_TLS", "require")) ==
             {:error, "SMTP_TLS must be one of disable, implicit, starttls, got \"require\""}

    assert SMTP.from_env(Map.put(@base, "SMTP_PORT", "smtp")) ==
             {:error, "SMTP_PORT must be a port number, got \"smtp\""}

    assert SMTP.from_env(Map.put(@base, "SMTP_PORT", "70000")) ==
             {:error, "SMTP_PORT must be a port number, got \"70000\""}
  end
end
