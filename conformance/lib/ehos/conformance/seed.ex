defmodule Ehos.Conformance.Seed do
  @moduledoc """
  What the OpenID Foundation's suite signs in with, in the conformance build (D-66), seeded into a
  fresh database:

  - a person with a password and a role in `office` in the environment `conformance`, where a
    version of `conformance/manifest.json` is in force, so a sign-in there is granted;
  - the suite's two clients, `office/conformance` and `office/conformance-second`, each
    with an Ed25519 key, whose public halves `Ehos.Conformance.Clients` reads from `clients.json`;
  - the suite's configuration, `suite.json`: its clients' private keys, EHOS's discovery address,
    and the `browser` tasks that sign the person in through the console's own password form, as a
    person would, and follow the page that returns to the authorization endpoint.
  """

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Authority
  alias Ehos.Credentials
  alias Ehos.Environments
  alias Ehos.Repo
  alias Ehos.RoleBindings

  @email "conformance@example.com"
  @own "office/conformance"
  @alias "ehos"
  # The suite's own address, as its containers serve it.
  @suite "https://localhost.emobix.co.uk:8443"

  @doc "Seeds the database, and writes `clients.json` and `suite.json` into `dir`."
  @spec run(Path.t()) :: :ok
  def run(dir) do
    password = Base.url_encode64(:crypto.strong_rand_bytes(18))
    person = person(password)
    granted(person)

    keys = for n <- 1..2, do: {client_id(n), key()}

    File.write!(Path.join(dir, "clients.json"), Jason.encode!(clients(keys), pretty: true))
    File.write!(Path.join(dir, "suite.json"), Jason.encode!(suite(keys, password), pretty: true))
  end

  defp person(password) do
    {:ok, person} = Accounts.register_person(%{email: @email})
    {encoded, token} = Accounts.PersonToken.build_email_token(person, "login")
    Repo.insert!(token)
    {:ok, {person, _tokens}} = Accounts.login_person_by_magic_link(encoded)

    {:ok, {person, _expired}} =
      Accounts.update_person_password(Scope.for_person(person), %{
        password: password,
        password_confirmation: password
      })

    # D-80: a name, so the profile scope's modules have one to find.
    {:ok, person} = Accounts.rename_person(Scope.for_person(person), person, "Conformance Person")
    person
  end

  # The first administrator and the role binding through the console's own decisions, as a person
  # would be given them. Nothing is deployed in `conformance`, so the version is put in force with
  # the function a deployment's decision calls, which records nothing itself: no person puts one in
  # force by hand (D-154), and the Roles tab says only who put it there and when.
  defp granted(person) do
    {:ok, :bound} = Authority.bind_first_administrator(person)
    admin = Scope.for_person(person)

    manifest = File.read!(Path.expand("../../../manifest.json", __DIR__))
    {:ok, version, _diff} = Applications.submit_manifest(admin, manifest)

    {:ok, environment} =
      Environments.create_environment(%{name: "conformance", type: "ephemeral"})

    {:ok, _details} =
      Repo.transact(fn -> Applications.put_version_in_force(admin, version, environment) end)

    {:ok, _binding} =
      RoleBindings.bind(
        admin,
        person.id,
        "office.accountant",
        {:application, version.application_id, environment.id}
      )

    :ok
  end

  defp client_id(1), do: @own
  defp client_id(2), do: @own <> "-second"

  # EHOS takes client assertions in Ed25519 (D-64), named EdDSA, which the suite signs with.
  defp key do
    jwk = JOSE.JWK.generate_key({:okp, :Ed25519})
    members = %{"kid" => JOSE.JWK.thumbprint(jwk), "alg" => "EdDSA", "use" => "sig"}
    {_modules, private} = JOSE.JWK.to_map(jwk)
    {_modules, public} = jwk |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()
    {Map.merge(private, members), Map.merge(public, members)}
  end

  defp clients(keys) do
    for {client_id, {_private, public}} <- keys do
      %{
        "client_id" => client_id,
        "redirect_uri" => "#{@suite}/test/a/#{@alias}/callback",
        "post_logout_redirect_uri" => "#{@suite}/test/a/#{@alias}/post_logout_redirect",
        "jwks" => %{"keys" => [public]},
        "own" => @own,
        "resources" => %{"https://office.conformance.test" => @own}
      }
    end
  end

  defp suite([{first, {first_key, _}}, {second, {second_key, _}}], password) do
    issuer = Credentials.issuer()
    form = "//form[@id='login_form_password']"

    %{
      "alias" => @alias,
      "description" => "EHOS, the conformance build",
      "server" => %{"discoveryUrl" => issuer <> "/.well-known/openid-configuration"},
      "client" => %{"client_id" => first, "jwks" => %{"keys" => [first_key]}},
      "client2" => %{"client_id" => second, "jwks" => %{"keys" => [second_key]}},
      "browser" => [
        %{
          "match" => issuer <> "/oauth/authorize*",
          "tasks" => [
            %{
              "task" => "Sign in",
              "optional" => true,
              "match" => issuer <> "/people/log-in*",
              "commands" => [
                # Read-only, and already filled, when the person is signed in and asked again.
                [
                  "text",
                  "xpath",
                  form <> "//input[@type='email' and not(@readonly)]",
                  @email,
                  "optional"
                ],
                ["text", "id", "person_password", password],
                ["click", "xpath", form <> "//button[contains(@class, 'btn-secondary')]"]
              ]
            },
            %{
              "task" => "Return to the authorization endpoint",
              "optional" => true,
              "match" => issuer <> "/oauth/authorize/continue*",
              "commands" => [["click", "id", "sign-in-continue-link"]]
            },
            %{
              # A request EHOS refuses without redirecting: its own page, which the suite keeps
              # as the screenshot a person would judge (D-66).
              "task" => "EHOS's refusal",
              "optional" => true,
              "match" => issuer <> "/oauth/authorize*",
              "commands" => [
                ["wait", "id", "sign-in-refused", 10, "(?s).*", "update-image-placeholder"]
              ]
            },
            %{
              "task" => "Verify Complete",
              "optional" => true,
              # The suite's own callback, not a request to EHOS that names it as redirect_uri.
              "match" => @suite <> "/test/*/callback*",
              "commands" => [
                [
                  "wait",
                  "id",
                  "submission_complete",
                  10,
                  "(?s).*",
                  "update-image-placeholder-optional"
                ]
              ]
            }
          ]
        }
      ]
    }
  end
end
