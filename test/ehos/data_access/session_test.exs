defmodule Ehos.DataAccess.SessionTest do
  use ExUnit.Case, async: true

  alias Ehos.DataAccess.Session

  test "is opening until its role is applied, then open, then ended" do
    now = DateTime.utc_now()

    assert Session.state(%Session{}) == :opening
    assert Session.state(%Session{applied_at: now}) == :open
    assert Session.state(%Session{applied_at: now, ended_at: now}) == :ended
  end

  test "names its object after its role, - for _" do
    assert Session.object_name("ehos_s_k3v9q0w2m7d1x8c4b6na") == "ehos-s-k3v9q0w2m7d1x8c4b6na"
    assert Session.object_name(%Session{role: "ehos_s_a"}) == "ehos-s-a"
  end

  test "shows no verifier when inspected" do
    refute inspect(%Session{verifier: "SCRAM-SHA-256$4096:c2FsdA==$a:b"}) =~ "SCRAM"
  end

  test "ends for one of its reasons" do
    assert :not_applied in Session.end_reasons()
  end
end
