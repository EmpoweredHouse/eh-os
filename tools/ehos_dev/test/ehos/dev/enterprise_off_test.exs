defmodule Ehos.Dev.EnterpriseOffTest do
  # D-247: <.enterprise_off> takes only a direct call of a function of Ehos.Licensing.Features.
  use ExUnit.Case, async: true

  alias Ehos.Dev.EnterpriseOff

  test "passes a direct call, in the local and the remote form, and across lines" do
    content = """
    <.enterprise_off feature={Features.idp_sign_in()} />
    <EhosWeb.LicenseComponents.enterprise_off feature={Ehos.Licensing.Features.idp_sign_in()} />
    <.enterprise_off :if={@count > 0} id="a>b"
      feature={Licensing.Features.idp_sign_in()}
    />
    """

    assert EnterpriseOff.refused_lines(content) == []
  end

  test "refuses an assign, no feature, a call of another module, and a data-feature that hides one" do
    content = """
    <.enterprise_off feature={@feature} />
    <.enterprise_off />
    <EhosWeb.LicenseComponents.enterprise_off feature={Ehos.ExampleFeature.feature()} />
    <.enterprise_off data-feature={Features.idp_sign_in()} feature={@feature} />
    <.enterprise_offline feature={@feature} />
    """

    assert EnterpriseOff.refused_lines(content, 10) == [10, 11, 12, 13]
  end

  test "refuses a tag it cannot read, a feature inside another attribute's text, and dynamic attributes" do
    content = """
    <.enterprise_off feature={elem({Features.sso(), 1}, 0)} />
    <.enterprise_off title="feature={Features.sso()}" feature={@feature} />
    <.enterprise_off feature={Features.sso()} {@rest} />
    <.enterprise_off feature={Features.sso()} id={"a"} />
    """

    assert EnterpriseOff.refused_lines(content) == [1, 2, 3]
  end
end
