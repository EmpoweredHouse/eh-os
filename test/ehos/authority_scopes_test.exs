defmodule Ehos.AuthorityScopesTest do
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Authority

  @moduletag evidence: "D-31"

  test "a principal holds a capability at the scope of each binding that grants it" do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    application_id = submit_manifest!(administrator).application_id
    environment_id = environment_fixture().id
    person = person_fixture()
    bind_role(person, "ehos.application_administrator", {:application, application_id})

    bind_role(
      person,
      "ehos.application_administrator",
      {:application, application_id, environment_id}
    )

    bind_role(person, "ehos.platform_operator")

    assert Enum.sort(Authority.scopes(person, "ehos.role_binding.manage")) ==
             Enum.sort([
               {:application, application_id},
               {:application, application_id, environment_id}
             ])

    assert Authority.scopes(person, "ehos.environment.manage") == [:platform]
    assert Authority.scopes(person, "ehos.people.manage") == []
    assert Authority.scopes(nil, "ehos.people.manage") == []

    {:ok, _} = Accounts.disable_person(Scope.for_person(administrator), person)
    assert Authority.scopes(person, "ehos.environment.manage") == []
  end

  test "a scope contains itself and what is inside it, and nothing else" do
    a = Ecto.UUID.generate()
    e = Ecto.UUID.generate()

    assert Authority.contains?(:platform, {:application, a, e})
    assert Authority.contains?({:application, a}, {:application, a})
    assert Authority.contains?({:application, a}, {:application, a, e})
    assert Authority.contains?({:application, a, e}, {:application, a, e})
    refute Authority.contains?({:application, a}, :platform)
    refute Authority.contains?({:application, a, e}, {:application, a})
    refute Authority.contains?({:application, a}, {:application, Ecto.UUID.generate()})
    refute Authority.contains?({:application, a, e}, {:application, a, Ecto.UUID.generate()})
  end

  test "an unknown capability is refused even for nobody" do
    assert_raise ArgumentError, fn -> Authority.scopes(nil, "ehos.nothing") end
    assert_raise ArgumentError, fn -> Authority.allowed?(nil, "ehos.nothing", :platform) end
  end
end
