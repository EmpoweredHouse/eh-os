defmodule Ehos.AssistantClientsFixtures do
  @moduledoc """
  AI assistants' clients an installation lists (D-214), inserted as a person listed them, without
  a decision: for a test of what a listed client may do, not of listing it.

  A URL is unique in `assistant_clients`. A module that lists the URL of a known assistant
  (`Ehos.SignIn.KnownAssistants`), with this fixture or not, runs in `group: :known_assistants`:
  two async tests that list two such URLs in opposite orders deadlock (#2388). Any other test lists
  `unique_url/1`.
  """

  import Ehos.AccountsFixtures

  alias Ehos.Repo
  alias Ehos.SignIn.AssistantClient

  @doc "A URL no other test lists, on `host`."
  @spec unique_url(String.t()) :: String.t()
  def unique_url(host \\ "assistant.example"),
    do: "https://#{host}/client-#{System.unique_integer([:positive])}.json"

  @doc """
  Lists `url`, a unique one unless given, marked as a program on the person's computer when
  `on_computer` is given true, by a new person unless `listed_by` names one.
  """
  @spec listed_client_fixture(keyword()) :: AssistantClient.t()
  def listed_client_fixture(opts \\ []) do
    listed_by = Keyword.get_lazy(opts, :listed_by, &person_fixture/0)

    Repo.insert!(%AssistantClient{
      url: Keyword.get_lazy(opts, :url, &unique_url/0),
      on_computer: Keyword.get(opts, :on_computer, false),
      listed_by_id: listed_by.id
    })
  end
end
