defmodule Tinderbox.Gen.SaasHandoverTest do
  # The Ash domain list is read from the application env, which is global.
  use ExUnit.Case, async: false

  import Igniter.Test
  import Tinderbox.Test.SaasFixtures
  import Tinderbox.Test.SourceHelpers

  alias Tinderbox.Gen.Saas
  alias Tinderbox.Gen.Saas.Handover

  @application "lib/test/application.ex"

  @kill_timeout_block """
  # A stopping machine gives Oban 15 seconds for its running jobs, then drains its
  # sockets and requests. Fly's default of 5 seconds would kill it before that.
  kill_timeout = 60
  """

  setup_all do
    Application.put_env(:test, :ash_domains, [Test.Accounts])
    on_exit(fn -> Application.delete_env(:test, :ash_domains) end)

    fresh = Saas.apply(saas_project(), [])

    # A project generated before the handover: the fixture, which still has Oban before
    # the endpoint, with the file that makes it a SaaS project and a fly.toml without
    # the new line.
    organization = %{
      "lib/test_web/live_organization.ex" => "defmodule TestWeb.LiveOrganization do\nend\n"
    }

    old =
      saas_project(
        files:
          Map.put(
            organization,
            "fly.toml",
            String.replace(source(fresh, "fly.toml"), @kill_timeout_block, "")
          )
      )

    {:ok, fresh: fresh, old: old, organization: organization}
  end

  defp assert_started_in_order(igniter) do
    application = source(igniter, @application)

    assert order(application, "Test.Repo") < order(application, "ObanHandover,")
    assert order(application, "ObanHandover,") < order(application, "TestWeb.Endpoint,")
    assert order(application, "TestWeb.Endpoint,") < order(application, "{Oban,")
  end

  test "a new project starts ObanHandover before Oban, and Oban after the endpoint", %{
    fresh: fresh
  } do
    assert_started_in_order(fresh)

    application = source(fresh, @application)

    assert application =~
             "# Before Oban, so it stops after Oban and writes what Oban's stop hands it."

    assert application =~
             "# Children stop in reverse order, so a stopping machine stops fetching jobs,"

    # The comments sit on the children they explain, not above the repo.
    assert order(application, "# Before Oban, so it stops") > order(application, "Test.Repo")

    assert order(application, "# Children stop in reverse order") >
             order(application, "TestWeb.Endpoint,")
  end

  test "a new project's fly.toml gives a stopping machine 60 seconds", %{fresh: fresh} do
    fly = source(fresh, "fly.toml")

    assert fly =~ "kill_timeout = 60"
    assert order(fly, "kill_timeout = 60") < order(fly, "[build]")
  end

  test "the saas task adds the library as a dependency" do
    assert {:oban_handover, [github: "jamescarr/oban_handover", tag: "v0.1.1"]} in Mix.Tasks.Tinderbox.Gen.Saas.info(
             [],
             nil
           ).adds_deps
  end

  test "applying it again leaves the application alone", %{fresh: fresh} do
    again = Handover.apply(fresh, Saas.assigns(fresh, []) |> elem(1))

    assert source(again, @application) == source(fresh, @application)
  end

  describe "mix tinderbox.gen.handover" do
    test "refuses a project that is not a SaaS project" do
      assert_raise Mix.Error, ~r/--stack saas/, fn ->
        Igniter.compose_task(saas_project(), Mix.Tasks.Tinderbox.Gen.Handover, [])
      end
    end

    test "refuses a project that has it", %{fresh: fresh} do
      assert_raise Mix.Error, ~r/already starts ObanHandover/, fn ->
        Igniter.compose_task(fresh, Mix.Tasks.Tinderbox.Gen.Handover, [])
      end
    end

    test "brings the previous generation up to date", %{fresh: fresh, old: old} do
      igniter = Igniter.compose_task(old, Mix.Tasks.Tinderbox.Gen.Handover, [])

      assert_started_in_order(igniter)

      assert source(igniter, "mix.exs") =~
               ~r/\{:oban_handover, \[?github: "jamescarr\/oban_handover", tag: "v0\.1\.1"\]?\}/

      assert source(igniter, "fly.toml") == source(fresh, "fly.toml")
      assert igniter.warnings == []
      assert Enum.any?(igniter.notices, &(&1 =~ "ObanHandover"))
    end

    test "leaves a kill_timeout the project chose", %{fresh: fresh, organization: organization} do
      fly = String.replace(source(fresh, "fly.toml"), @kill_timeout_block, "kill_timeout = 120\n")
      project = saas_project(files: Map.put(organization, "fly.toml", fly))

      igniter = Igniter.compose_task(project, Mix.Tasks.Tinderbox.Gen.Handover, [])

      assert source(igniter, "fly.toml") == fly
    end

    test "does not mind a project without a fly.toml", %{organization: organization} do
      igniter =
        Igniter.compose_task(
          saas_project(files: organization),
          Mix.Tasks.Tinderbox.Gen.Handover,
          []
        )

      assert igniter.warnings == []
      refute_creates(igniter, "fly.toml")
    end
  end
end
