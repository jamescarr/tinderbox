defmodule Tinderbox.Gen.SaasPlausibleTest do
  # The Ash domain list is read from the application env, which is global.
  use ExUnit.Case, async: false

  import Igniter.Test
  import Tinderbox.Test.SaasFixtures
  import Tinderbox.Test.SourceHelpers

  alias Tinderbox.Gen.Saas

  @page "lib/test_web/controllers/page_controller.ex"
  @funnel "lib/test/analytics/funnel.ex"
  @validation "lib/test_web/admin/validation_live.ex"
  @waitlist "lib/test_web/waitlist_controller.ex"
  @mfa "lib/test_web/mfa_controller.ex"
  @layouts "lib/test_web/components/layouts.ex"
  @concept "lib/test/concept.ex"
  @router "lib/test_web/router.ex"
  @visitor "lib/test_web/plugs/visitor.ex"
  @user "lib/test/accounts/user.ex"
  @app_js "assets/js/app.js"
  @root "lib/test_web/components/layouts/root.html.heex"
  @home "lib/test_web/controllers/page_html/home.html.heex"
  @cookies "lib/test_web/controllers/page_html/cookies.html.heex"

  @created ~w(
    assets/vendor/plausible.js
    assets/js/plausible.js
    lib/test_web/controllers/page_html/cookies.html.heex
    test/test_web/cookies_page_test.exs
  )

  setup_all do
    Application.put_env(:test, :ash_domains, [Test.Accounts])
    on_exit(fn -> Application.delete_env(:test, :ash_domains) end)

    fresh = Saas.apply(saas_project(), [])
    {:ok, fresh: fresh, old: previous(fresh)}
  end

  test "previous/1 builds the generation with the visitor cookie", %{old: old} do
    assert_has(source(old, @router), "plug TestWeb.Plugs.Visitor")
    refute_has(source(old, @router), "PageController, :cookies")
    assert_has(source(old, @page), ~s|"landing.viewed"|)
    assert_has(source(old, @funnel), "defp visitors do")
    assert_has(source(old, @validation), ~s|label="Visitors"|)
    assert_has(source(old, @waitlist), ~s|Map.put("anonymous_id", conn.assigns[:visitor_id])|)
    assert_has(source(old, @mfa), "anonymous_id: conn.assigns[:visitor_id]")
    assert_has(source(old, @concept), "within_days: 30, visitors: nil, waitlist: nil")
    assert_has(source(old, "concept.exs"), "visitors: 500,")
    refute source(old, @app_js) =~ "./plausible"
    refute source(old, @root) =~ "plausible-domain"
    refute source(old, @home) =~ "cookies-link"
    refute source(old, "config/runtime.exs") =~ "PLAUSIBLE_DOMAIN"
    refute_has(source(old, @layouts), "plausible_domain")

    for path <- @created, do: refute_creates(old, path)
  end

  describe "mix tinderbox.gen.plausible" do
    test "refuses a project that is not a SaaS project" do
      assert_raise Mix.Error, ~r/--stack saas/, fn ->
        Igniter.compose_task(saas_project(), Mix.Tasks.Tinderbox.Gen.Plausible, [])
      end
    end

    test "refuses a project that has it", %{fresh: fresh} do
      assert_raise Mix.Error,
                   ~r/already exists: this project counts visits with Plausible/,
                   fn -> Igniter.compose_task(fresh, Mix.Tasks.Tinderbox.Gen.Plausible, []) end
    end

    test "upgrades the previous generation", %{fresh: fresh, old: old} do
      igniter = Igniter.compose_task(old, Mix.Tasks.Tinderbox.Gen.Plausible, [])

      for path <- [@page, @funnel, @validation, @waitlist, @mfa, @concept] do
        assert Tinderbox.Gen.same_code?(source(igniter, path), source(fresh, path)),
               "#{path} is not what a new project has"
      end

      for path <- [@app_js, @root, @home, "concept.exs"] do
        assert source(igniter, path) == source(fresh, path),
               "#{path} is not what a new project has"
      end

      assert_has(source(igniter, @layouts), "def plausible_domain")

      for path <- [
            "test/test/analytics_test.exs",
            "test/test_web/controllers/waitlist_controller_test.exs",
            "test/test_web/live/admin/validation_live_test.exs"
          ] do
        assert source(igniter, path) == source(fresh, path),
               "#{path} is not what a new project has"
      end

      refute_has(source(igniter, @router), "Plugs.Visitor")
      assert_has(source(igniter, @router), ~s|get "/cookies", PageController, :cookies|)
      assert @visitor in igniter.rms

      for path <- @created, do: assert_creates(igniter, path)
      assert source(igniter, "config/runtime.exs") =~ "PLAUSIBLE_DOMAIN"

      assert_has_notice(igniter, &(&1 =~ "counted by Plausible"))
      refute Enum.any?(igniter.warnings, &(&1 =~ ~r/left alone|by hand/))
    end

    test "a test Igniter moved to where its module name puts it is still upgraded",
         %{fresh: fresh, old: old} do
      from = "test/test_web/live/admin/validation_live_test.exs"
      to = "test/test_web/admin/validation_live_test.exs"
      moved = Igniter.move_file(old, from, to)

      igniter = Igniter.compose_task(moved, Mix.Tasks.Tinderbox.Gen.Plausible, [])

      assert source(igniter, to) == source(fresh, from)
      refute Enum.any?(igniter.warnings, &(&1 =~ ~r/left alone|by hand/))
    end

    test "an edited funnel is left alone, the rest is upgraded", %{old: old} do
      edited = rewrite(old, @funnel, &String.replace(&1, "@weeks 8", "@weeks 9"))

      igniter = Igniter.compose_task(edited, Mix.Tasks.Tinderbox.Gen.Plausible, [])

      assert source(igniter, @funnel) == source(edited, @funnel)

      assert [warning] = Enum.filter(igniter.warnings, &(&1 =~ ~r/left alone/))
      assert warning =~ "Test.Analytics.Funnel"
      assert warning =~ "remove the `visitors` metric"

      refute_has(source(igniter, @router), "Plugs.Visitor")
      assert @visitor in igniter.rms
      for path <- @created, do: assert_creates(igniter, path)
    end

    test "a project that signs in with remember-me lists its cookie, one that does not does not",
         %{old: old} do
      without = Igniter.compose_task(old, Mix.Tasks.Tinderbox.Gen.Plausible, [])
      page = source(without, @cookies)
      assert page =~ ~s|label="_test_key"|
      refute page =~ "remember_me"
      assert page =~ "It exists to keep you signed in"

      wired =
        rewrite(
          old,
          @user,
          &String.replace(
            &1,
            "prepare(AshAuthentication.Strategy.Password.SignInPreparation)",
            "prepare(AshAuthentication.Strategy.Password.SignInPreparation)\n" <>
              "change({AshAuthentication.Strategy.RememberMe.MaybeGenerateTokenChange, strategy_name: :remember_me})"
          )
        )

      assert source(wired, @user) =~ "MaybeGenerateTokenChange"

      igniter = Igniter.compose_task(wired, Mix.Tasks.Tinderbox.Gen.Plausible, [])
      page = source(igniter, @cookies)
      assert page =~ ~s|label="remember_me"|
      assert page =~ "Both exist to keep you signed in"
    end
  end

  # The project as the generation before Plausible left it: the visitor cookie, the
  # Visitors metric, and none of what Plausible adds.
  defp previous(igniter) do
    {_igniter, assigns} = Saas.assigns(igniter, [])

    v1 = fn module, template ->
      "defmodule #{inspect(module)} do\n" <>
        Tinderbox.Gen.render_template("saas/plausible/v1/" <> template, assigns) <> "\nend\n"
    end

    v1_test = &Tinderbox.Gen.render_template("saas/plausible/v1/" <> &1, assigns)

    visitor = """
    defmodule TestWeb.Plugs.Visitor do
      @behaviour Plug
      import Plug.Conn
      def init(opts), do: opts
      def call(conn, _opts), do: assign(conn, :visitor_id, "visitor")
    end
    """

    igniter
    |> rewrite(@page, fn _ -> v1.(TestWeb.PageController, "page_controller.ex.eex") end)
    |> rewrite(@funnel, fn _ -> v1.(Test.Analytics.Funnel, "funnel.ex.eex") end)
    |> rewrite(@validation, fn _ ->
      v1.(TestWeb.Admin.ValidationLive, "validation_live.ex.eex")
    end)
    |> rewrite(
      @waitlist,
      &String.replace(
        &1,
        "params = Map.take(params, ~w(email source medium campaign referrer))",
        "params = params |> Map.take(~w(email source medium campaign referrer)) |> Map.put(\"anonymous_id\", conn.assigns[:visitor_id])"
      )
    )
    |> rewrite(
      @mfa,
      &String.replace(
        &1,
        ~s|Test.Analytics.track("user.signed_in", %{user: user})|,
        "Test.Analytics.track(\"user.signed_in\", %{user: user, anonymous_id: conn.assigns[:visitor_id]})"
      )
    )
    |> rewrite(
      @concept,
      &(&1
        |> String.replace(
          "within_days: 30, waitlist: nil",
          "within_days: 30, visitors: nil, waitlist: nil"
        )
        |> String.replace("visit: `waitlist`", "visit: `visitors`, `waitlist`"))
    )
    |> rewrite(
      "concept.exs",
      &String.replace(
        &1,
        "within_days: 30,\n    waitlist: 50,",
        "within_days: 30,\n    visitors: 500,\n    waitlist: 50,"
      )
    )
    |> rewrite(
      "lib/mix/tasks/test.gen.concept.ex",
      &String.replace(&1, "~w(waitlist registered", "~w(visitors waitlist registered")
    )
    |> rewrite(
      "priv/templates/test.gen/concept.ex.eex",
      &String.replace(&1, "visit: `waitlist`", "visit: `visitors`, `waitlist`")
    )
    |> rewrite(@app_js, &String.replace(&1, ~s|import "./plausible"\n|, ""))
    |> rewrite(
      @root,
      &Regex.replace(~r/^[ \t]*<meta :if=\{plausible_domain\(\)\}[^\n]*\n/m, &1, "")
    )
    |> rewrite(
      @layouts,
      &Regex.replace(
        ~r/[ \t]*@doc "The site visits[^\n]*\n[ \t]*@spec plausible_domain[^\n]*\n[ \t]*def plausible_domain[^\n]*\n\n?/,
        &1,
        ""
      )
    )
    |> rewrite(@home, &Regex.replace(~r/\n  <footer.*?<\/footer>\n/s, &1, ""))
    |> rewrite(
      "config/runtime.exs",
      &Regex.replace(~r/\n?# Visits to the public pages.*?\nend\n/s, &1, "")
    )
    |> rewrite(@router, fn router ->
      router
      |> String.replace(~r/^[ \t]*get\(?"\/cookies", PageController, :cookies\)?\n/m, "")
      |> then(
        &Regex.replace(
          ~r/plug\(?:load_from_session\)?\n/,
          &1,
          "\\0    plug(TestWeb.Plugs.Visitor)\n",
          global: false
        )
      )
    end)
    |> rewrite("test/test/analytics_test.exs", fn _ -> v1_test.("analytics_test.exs.eex") end)
    |> rewrite("test/test_web/controllers/waitlist_controller_test.exs", fn _ ->
      v1_test.("waitlist_controller_test.exs.eex")
    end)
    |> rewrite("test/test_web/live/admin/validation_live_test.exs", fn _ ->
      v1_test.("validation_live_test.exs.eex")
    end)
    |> Igniter.create_new_file(@visitor, visitor)
    |> then(fn igniter -> Enum.reduce(@created, igniter, &Igniter.rm(&2, &1)) end)
  end

  defp rewrite(igniter, path, fun) do
    igniter = Igniter.include_existing_file(igniter, path)

    Igniter.update_file(igniter, path, fn source ->
      Rewrite.Source.update(source, :content, fun.(Rewrite.Source.get(source, :content)))
    end)
  end
end
