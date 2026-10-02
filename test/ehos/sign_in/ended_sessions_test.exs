defmodule Ehos.SignIn.EndedSessionsTest do
  # #129: an ended session is kept as long as a sign-in can live, then forgotten, whether or not a
  # client ever exchanges a code.
  use Ehos.DataCase, async: true

  import Ecto.Query

  alias Ehos.SignIn
  alias Ehos.SignIn.EndedSession

  @moduletag evidence: "D-64"

  defp sid, do: "sid-#{System.unique_integer([:positive])}"

  defp ended(ago) do
    sid = sid()
    Repo.insert!(%EndedSession{sid: sid, ended_at: System.os_time(:second) - ago})
    sid
  end

  # Of `sids`, those still kept: other tests' rows may be in the table too.
  defp kept(sids) do
    Repo.all(from e in EndedSession, where: e.sid in ^sids, select: e.sid) |> Enum.sort()
  end

  test "signing out forgets the sessions that ended longer ago than a sign-in can live" do
    limit = SignIn.absolute_limit_seconds()
    old = ended(limit + 60)
    recent = ended(limit - 60)
    now = sid()

    :ok = SignIn.sign_out(now)

    assert kept([old, recent, now]) == Enum.sort([recent, now])
  end

  test "ending several sessions at once forgets the old ones too" do
    old = ended(SignIn.absolute_limit_seconds() + 60)
    ending = [sid(), sid()]

    :ok = SignIn.sign_out_all(ending)

    assert kept([old | ending]) == Enum.sort(ending)
  end
end
