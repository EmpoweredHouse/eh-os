defmodule EhosWeb.ResourceComponentsTest do
  # D-170: the words the console says a resource and its check in.
  use ExUnit.Case, async: true

  alias Ehos.Resources.Resource
  alias EhosWeb.ApplicationLive.Environment
  alias EhosWeb.ResourceComponents

  test "every line the check runs has words of its own, and another keeps its name" do
    lines =
      ~w(reachable certificate channelBinding signIn tlsRequired version superuser createDatabase createRole replication
         bypassRls grantConnect
         memberships publicDatabase publicConnect administratorRole overlap)

    for name <- lines, do: refute(ResourceComponents.line(name) == name)
    assert ResourceComponents.line("later") == "later"
  end

  test "says each state and where a resource is" do
    assert Enum.map([:fit, :not_fit, :not_checked, :unread], &ResourceComponents.state/1) ==
             ["Passes", "Does not pass", "Not checked yet", "Cannot be read now"]

    outside = %Resource{provider: "external", host: "h", port: 5432, database: "d"}
    assert ResourceComponents.provider(outside) == "Outside the installation"

    assert ResourceComponents.provider(%Resource{provider: "cloudnativepg"}) ==
             "In the installation"

    assert ResourceComponents.address(outside) == "h:5432/d"
    assert ResourceComponents.address(%Resource{provider: "cloudnativepg"}) == nil
    refute ResourceComponents.outside?(nil)
  end

  test "every reason a deployment waits for on a database outside has words of its own" do
    reasons =
      ~w(ResourceNotChecked ResourceNotFit DatabaseUnreachable CertificateNotVerified
         ManagingRoleRefused RoleTaken SchemaTaken SchemaLeft DataGone ProvisioningFailed
         ProvisioningUnschedulable ProvisioningNotStarted Provisioning RoleNotApplied
         PasswordNotWritten Granting GrantsNotStarted GrantsFailed EnvironmentNotReady)

    fallback = Environment.waiting("Later")
    assert fallback == "What the operator says below"
    for reason <- reasons, do: refute(Environment.waiting(reason) in [reason, fallback])
  end
end
