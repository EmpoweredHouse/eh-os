defmodule Ehos.SignIn.KnownAssistantsTest do
  # D-219: the chart names the known assistants' hosts by default, so an administrator allows each
  # with one action and no upgrade.
  use ExUnit.Case, async: true

  alias Ehos.SignIn.KnownAssistants

  doctest KnownAssistants

  @moduletag evidence: "D-219"

  test "the chart's default clientHosts are the known assistants' hosts" do
    values = YamlElixir.read_from_file!("deploy/charts/ehos/values.yaml")

    assert get_in(values, ["governance", "assistants", "clientHosts"]) ==
             KnownAssistants.hosts()
  end

  test "each known assistant's URL is on its host, over https" do
    for assistant <- KnownAssistants.all() do
      assert %URI{scheme: "https", host: host, port: 443} = URI.parse(assistant.url)
      assert host == assistant.host
    end
  end
end
