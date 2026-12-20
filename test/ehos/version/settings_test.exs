defmodule Ehos.Version.SettingsTest do
  # D-91, D-249: the build's commit and the image's digest as config/runtime.exs set them, held to
  # the behaviour's types; their defaults are Ehos.Version's doctests. This holds with EHOS_COMMIT
  # and EHOS_IMAGE_DIGEST unset, as in a test run.
  use ExUnit.Case, async: true
  use Hammox.Protect, module: Ehos.Version.SettingsImpl, behaviour: Ehos.Version.Settings

  test "answers no commit where the build gave none, as the behaviour types it" do
    assert commit() == nil
  end

  test "answers no digest where the process started without the chart, as the behaviour types it" do
    assert image_digest() == nil
  end
end
