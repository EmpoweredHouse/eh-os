# The credo checks' tests (test/credo/) run in Credo's own services. Started here, once: two
# async modules starting it in their setup_all race, and one gets `already_started` (#1363).
{:ok, _apps} = Application.ensure_all_started(:credo)
ExUnit.start()
