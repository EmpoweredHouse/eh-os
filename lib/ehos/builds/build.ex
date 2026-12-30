defmodule Ehos.Builds.Build do
  @moduledoc """
  A build of an application (D-146): what a pipeline, or a person, registered of one image.

  - The bundle: `image` and its `image_digest`, the `manifest` as its bytes with its
    `manifest_digest`, `bundle_digest`, the SHA-256 of `bundle.json`, and the graph documents, kept
    once per application and linked by `build_graph_documents`, with the versions skipped; and a
    utility service's OpenAPI file, `openapi` as its bytes with the name `openapi_path` the bundle
    gave it, or neither (D-175); an application's assistant document, by
    `assistant_document_id` (D-214), or none; and its export document, by `ei_export_document_id`,
    or the reasons EHOS refused it, `ei_export_refusal`, or neither (D-EI).
  - From GitHub's token, when a pipeline registered it: `repository_id`, `repository`, `ref`,
    `commit`, `event`, `workflow` (`job_workflow_ref`), `run_id` and `run_attempt`, taken from the
    exchange that issued the credential, never from the request. A person's build has none.
  - `stated`: what the run or the person stated, each field in its form, never its truth
    (`Ehos.Builds.Stated`).
  - Observed by EHOS: `registered_by` and `registered_at`.
  """

  use Ecto.Schema

  alias Ehos.Accounts.Person
  alias Ehos.Applications.Application
  alias Ehos.Authority.Principal

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "application_builds" do
    belongs_to :application, Application
    field :image, :string
    field :image_digest, :string
    # Up to 1 MiB, read only by what deploys it: a listing never loads it.
    field :manifest, :binary, load_in_query: false
    field :manifest_digest, :string
    field :bundle_digest, :string
    # D-175: up to 1 MiB, read only by its download.
    field :openapi, :binary, load_in_query: false
    field :openapi_path, :string
    # D-214: an application's assistant document, kept once per application (`Ehos.Assistants`).
    field :assistant_document_id, :binary_id
    # D-EI: its export document, kept once per application (`Ehos.EiExport`), or the reasons EHOS
    # refused it, which a deployment of the build pauses its export with.
    field :ei_export_document_id, :binary_id
    field :ei_export_refusal, {:array, :string}
    field :graph_skipped_versions, {:array, :integer}, default: []
    field :repository_id, :integer
    field :repository, :string
    field :ref, :string
    field :commit, :string
    field :event, :string
    field :workflow, :string
    field :run_id, :integer
    field :run_attempt, :integer
    field :stated, :map, default: %{}
    belongs_to :registered_by, Principal
    # D-37: a person's id is their principal's, so the one who registered it is read as a person.
    belongs_to :registered_by_person, Person, foreign_key: :registered_by_id, define_field: false
    field :registered_at, :utc_datetime_usec, read_after_writes: true
  end
end
