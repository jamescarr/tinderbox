defmodule Tinderbox.Gen.Saas.Plausible do
  @moduledoc """
  Visits counted without a cookie, by Plausible Analytics (hosted), instead of a
  visitor cookie of the application's own:

  * `assets/vendor/plausible.js`: Plausible's tracker
    (`@plausible-analytics/tracker`, MIT, vendored: `assets/js/app.js` is bundled
    without npm) and `assets/js/plausible.js`, which starts it, imported by `app.js`.
    It does nothing unless the page names a site (`PLAUSIBLE_DOMAIN`), and reports only
    the public pages it lists (`/`, `/cookies`, `/sign-in`, `/register`): other addresses
    carry ids and one-time tokens that must not leave the application,
  * `<App>Web.Layouts.plausible_domain/0` and the `plausible-domain` meta tag in
    `root.html.heex`, `PLAUSIBLE_DOMAIN` in `config/runtime.exs` (and in `fly.toml`),
  * `GET /cookies` (`<App>Web.PageController.cookies/2`, `page_html/cookies.html.heex`):
    what the browser keeps (the session cookie, and the theme in local storage) and how
    visits are counted, linked from the landing page's footer, and its test.

  The visitor cookie (`<App>Web.Plugs.Visitor`) and the Visitors metric of
  `/admin/validation` are gone with it: read visits in Plausible. Every edit is
  guarded, so applying twice changes nothing; an anchor a customized file lacks is
  reported as a warning that says what to add. `mix tinderbox.gen.plausible` brings a
  project generated before this to the same state (`upgrade/2`).
  """

  alias Tinderbox.Gen
  alias Tinderbox.Gen.Saas.Edits
  alias Tinderbox.Gen.Saas.FileDrop

  @tracker_import ~s|import "./plausible"|
  @topbar_import ~s|import topbar from "../vendor/topbar"|

  @meta ~s|<meta :if={plausible_domain()} name="plausible-domain" content={plausible_domain()} />|

  @footer """

    <footer class="mt-16 border-t border-base-300 pt-6 text-center text-sm text-base-content/60">
      <.link id="cookies-link" href={~p"/cookies"} class="link link-hover">Cookies</.link>
    </footer>
  """

  # What the generation before this wrote: the three modules, then the generated
  # tests, as `{module or path, template of that generation, template now}`.
  defp replaced(assigns) do
    web = assigns[:web]
    prefix = assigns[:prefix]

    [
      {Module.concat(web, "PageController"), "page_controller.ex.eex",
       "saas/validation/page_controller.ex.eex",
       "remove its `Analytics.track(\"landing.viewed\", …)` call by hand."},
      {Module.concat([prefix, "Analytics", "Funnel"]), "funnel.ex.eex",
       "saas/validation/funnel.ex.eex",
       "remove the `visitors` metric and the `visit_to_*` rates by hand; nothing records " <>
         "`landing.viewed` any more, so Visitors stays where it is."},
      {Module.concat([web, "Admin", "ValidationLive"]), "validation_live.ex.eex",
       "saas/admin/validation_live.ex.eex",
       "remove the Visitors stat and the two Visitor rates by hand."}
    ]
  end

  # `{paths it may be at, template of that generation, template now}`: Igniter moves a
  # new test to where its module name puts it, so a generated project has some of these
  # one directory up from where the generator wrote them.
  defp tests(assigns) do
    app = assigns[:app]

    [
      {["test/#{app}/analytics_test.exs"], "analytics_test.exs.eex",
       "saas/validation/analytics_test.exs.eex"},
      {[
         "test/#{app}_web/controllers/waitlist_controller_test.exs",
         "test/#{app}_web/waitlist_controller_test.exs"
       ], "waitlist_controller_test.exs.eex", "saas/validation/waitlist_controller_test.exs.eex"},
      {[
         "test/#{app}_web/live/admin/validation_live_test.exs",
         "test/#{app}_web/admin/validation_live_test.exs"
       ], "validation_live_test.exs.eex", "saas/validation/validation_live_test.exs.eex"}
    ]
  end

  @doc """
  Adds the tracker, the `/cookies` page and the configuration to a SaaS project that
  does not have them. Every step is idempotent; it is what a new project runs, and
  what `upgrade/2` ends with.
  """
  @spec apply(Igniter.t(), Tinderbox.Gen.Saas.assigns()) :: Igniter.t()
  def apply(igniter, assigns) do
    # The bare `remember_me` strategy sets no cookie: only a sign-in action that generates
    # its token (`MaybeGenerateTokenChange` or `…Preparation`) does.
    {igniter, remember_me?} =
      Edits.source_contains?(igniter, assigns[:user], "MaybeGenerateToken")

    assigns = Keyword.put(assigns, :remember_me?, remember_me?)

    igniter
    |> create_files(assigns)
    |> import_tracker()
    |> add_meta(assigns)
    |> add_domain_function(assigns)
    |> add_cookies_action(assigns)
    |> add_footer(assigns)
    |> add_route(assigns)
    |> Gen.append_to_runtime_exs(
      Gen.render_template("saas/plausible/runtime_config.exs.eex", assigns),
      Gen.runtime_contains?("PLAUSIBLE_DOMAIN")
    )
  end

  @doc """
  Brings a project generated with `--stack saas` before Plausible to this generation:
  what `mix tinderbox.gen.plausible` runs. Raises when the project is not a SaaS
  project, or already has the tracker.
  """
  @spec upgrade(Igniter.t(), keyword()) :: Igniter.t()
  def upgrade(igniter, opts) do
    {igniter, assigns} = Tinderbox.Gen.Saas.assigns(igniter, opts)

    igniter =
      FileDrop.require_saas!(
        igniter,
        assigns,
        "mix tinderbox.gen.plausible replaces the visitor cookie with Plausible"
      )

    if Igniter.exists?(igniter, "assets/vendor/plausible.js") do
      Mix.raise(
        "assets/vendor/plausible.js already exists: this project counts visits with Plausible."
      )
    end

    igniter
    |> remove_visitor(assigns)
    |> replace_modules(assigns)
    |> drop_anonymous_id(assigns)
    |> drop_visitors_threshold(assigns)
    |> replace_tests(assigns)
    |> __MODULE__.apply(assigns)
    |> Igniter.add_notice(notice())
  end

  @doc false
  @spec notice() :: String.t()
  def notice do
    "Visits are counted by Plausible Analytics now, without a cookie: register the site at " <>
      "plausible.io and set PLAUSIBLE_DOMAIN to it in the deployment's environment (fly.toml " <>
      "[env]); unset, nothing is counted. The visitor cookie and the Visitors metric of " <>
      "/admin/validation are gone; the `anonymous_id` columns stay. /cookies says what the " <>
      "browser keeps; adjust its list of pages together with PAGES in assets/js/plausible.js. " <>
      "fly.toml and README.md were left alone."
  end

  # -- the new files ----------------------------------------------------------------

  defp create_files(igniter, assigns) do
    app = assigns[:app]

    [
      {"assets/vendor/plausible.js", read("vendor.js")},
      {"assets/js/plausible.js", read("tracker.js")},
      {"lib/#{app}_web/controllers/page_html/cookies.html.heex",
       Gen.render_template("saas/plausible/cookies.html.heex.eex", assigns)},
      {"test/#{app}_web/cookies_page_test.exs",
       Gen.render_template("saas/plausible/cookies_page_test.exs.eex", assigns)}
    ]
    |> Enum.reduce(igniter, fn {path, content}, igniter ->
      Igniter.create_new_file(igniter, path, content, on_exists: :skip)
    end)
  end

  # Static files: no EEx, they hold braces and `<%` of their own.
  defp read(name), do: File.read!(Gen.template_path("saas/plausible/" <> name))

  # -- edits to the files the project already has ----------------------------------

  defp import_tracker(igniter) do
    Gen.update_file(igniter, "assets/js/app.js", fn content ->
      cond do
        String.contains?(content, ~s|"./plausible"|) ->
          {:ok, content}

        updated = Edits.insert_line(content, @topbar_import, @tracker_import, :after) ->
          {:ok, updated}

        true ->
          {:warning,
           "assets/js/app.js has no `#{@topbar_import}` line: add `#{@tracker_import}` to it " <>
             "by hand, or visits are not counted."}
      end
    end)
  end

  defp add_meta(igniter, assigns) do
    path = "lib/#{assigns[:app]}_web/components/layouts/root.html.heex"

    Gen.update_file(igniter, path, fn content ->
      cond do
        String.contains?(content, "plausible-domain") ->
          {:ok, content}

        updated = Edits.insert_line(content, ~s|name="csrf-token"|, @meta, :after) ->
          {:ok, updated}

        true ->
          {:warning,
           "#{path} has no csrf-token meta: add `#{@meta}` to its head by hand, or visits " <>
             "are not counted."}
      end
    end)
  end

  defp add_domain_function(igniter, assigns) do
    layouts = Module.concat(assigns[:web], "Layouts")

    Edits.unless_contains(igniter, layouts, "def plausible_domain", fn igniter ->
      Edits.append_to_module(igniter, layouts, """
      @doc "The site visits are counted for at Plausible (`PLAUSIBLE_DOMAIN`), or `nil`: nothing is counted."
      @spec plausible_domain() :: String.t() | nil
      def plausible_domain, do: Application.get_env(:#{assigns[:app]}, :plausible_domain)
      """)
    end)
  end

  defp add_cookies_action(igniter, assigns) do
    page = Module.concat(assigns[:web], "PageController")

    Edits.unless_contains(igniter, page, "def cookies", fn igniter ->
      Edits.append_to_module(igniter, page, """
      @doc "What the application keeps in the browser, and how visits are counted."
      def cookies(conn, _params), do: render(conn, :cookies, page_title: "Cookies")
      """)
    end)
  end

  defp add_footer(igniter, assigns) do
    path = "lib/#{assigns[:app]}_web/controllers/page_html/home.html.heex"
    closing = "</Layouts.app>"

    Gen.update_file(igniter, path, fn content ->
      with false <- String.contains?(content, ~s|~p"/cookies"|),
           {head, [tail]} <- content |> String.split(closing) |> Enum.split(-1),
           true <- head != [] do
        {:ok,
         Enum.join(head, closing) <>
           String.trim_trailing(@footer, "\n") <> "\n" <> closing <> tail}
      else
        true ->
          {:ok, content}

        _ ->
          {:warning,
           "#{path} has no closing </Layouts.app>: link to ~p\"/cookies\" from the landing page by hand."}
      end
    end)
  end

  defp add_route(igniter, assigns) do
    router = assigns[:router]

    Edits.unless_contains(igniter, router, "PageController, :cookies", fn igniter ->
      Igniter.Libs.Phoenix.append_to_scope(
        igniter,
        "/",
        ~s(get "/cookies", PageController, :cookies),
        with_pipelines: [:browser],
        arg2: assigns[:web],
        router: router
      )
    end)
  end

  # -- upgrade: out with the visitor cookie ----------------------------------------

  # The plug leaves the pipeline, and its module goes whether or not it was edited:
  # nothing else reads it once the three callers below have let go of `:visitor_id`.
  defp remove_visitor(igniter, assigns) do
    visitor = Module.concat([assigns[:web], "Plugs", "Visitor"])

    igniter =
      Edits.remove_call(igniter, assigns[:router], :plug, [1, 2], fn candidate ->
        Igniter.Code.Function.argument_equals?(candidate, 0, visitor)
      end)

    case Igniter.Project.Module.find_module(igniter, visitor) do
      {:ok, {igniter, source, _zipper}} -> Igniter.rm(igniter, source.path)
      {:error, igniter} -> igniter
    end
  end

  # The page controller, the funnel and the validation page: replaced while they are
  # what the generation before wrote, otherwise left alone with what to remove by hand.
  defp replace_modules(igniter, assigns) do
    assigns
    |> replaced()
    |> Enum.reduce(igniter, fn {module, v1, template, by_hand}, igniter ->
      v1_body = Gen.render_template("saas/plausible/v1/" <> v1, assigns)

      case Gen.unchanged?(igniter, module, v1_body) do
        {igniter, true} ->
          Gen.replace_module(
            igniter,
            module,
            Gen.render_template(template, assigns),
            fn _current -> true end
          )

        {igniter, :missing} ->
          igniter

        {igniter, false} ->
          Igniter.add_warning(
            igniter,
            "#{inspect(module)} was edited since it was generated, so it was left alone: " <>
              by_hand
          )
      end
    end)
  end

  # The waitlist controller and the sign-in controller passed the visitor id on; with
  # the plug gone the assign is `nil`. A call that does not look as generated is not
  # touched: it only ever stores `nil`.
  defp drop_anonymous_id(igniter, assigns) do
    web = assigns[:web]

    take =
      ~r/params\s*\|>\s*Map\.take\(~w\(email source medium campaign referrer\)\)\s*\|>\s*Map\.put\("anonymous_id", conn\.assigns\[:visitor_id\]\)/

    igniter
    |> Gen.rewrite_module(Module.concat(web, "WaitlistController"), fn content ->
      {:ok,
       Regex.replace(take, content, "Map.take(params, ~w(email source medium campaign referrer))")}
    end)
    |> Gen.rewrite_module(Module.concat(web, "MfaController"), fn content ->
      {:ok, Regex.replace(~r/,\s*anonymous_id: conn\.assigns\[:visitor_id\]/, content, "")}
    end)
  end

  # `visitors` is no longer a threshold: the project's `mix <app>.gen.concept` and its
  # template, `<App>.Concept` and `concept.exs`.
  defp drop_visitors_threshold(igniter, assigns) do
    app = assigns[:app]
    concept = Module.concat(assigns[:prefix], "Concept")

    igniter
    |> edit_if_present("lib/mix/tasks/#{app}.gen.concept.ex", fn content ->
      String.replace(content, "~w(visitors waitlist registered", "~w(waitlist registered")
    end)
    |> edit_if_present("priv/templates/#{app}.gen/concept.ex.eex", &drop_visitors_doc/1)
    |> Gen.rewrite_module(concept, fn content ->
      {:ok,
       content |> drop_visitors_doc() |> then(&Regex.replace(~r/visitors: (\d+|nil),\s*/, &1, ""))}
    end)
    |> edit_if_present("concept.exs", fn content ->
      Regex.replace(~r/^[ \t]*visitors:[ \t]*(\d+|nil),?[ \t]*\n/m, content, "")
    end)
  end

  defp drop_visitors_doc(content), do: String.replace(content, "`visitors`, ", "")

  defp edit_if_present(igniter, path, fun) do
    if Igniter.exists?(igniter, path) do
      Gen.update_file(igniter, path, &{:ok, fun.(&1)})
    else
      igniter
    end
  end

  # A generated test is replaced while it is as generated; an edited one still asserts
  # the Visitors metric, which is said once.
  defp replace_tests(igniter, assigns) do
    assigns
    |> tests()
    |> Enum.reduce(igniter, fn {paths, v1, template}, igniter ->
      case Enum.find(paths, &Igniter.exists?(igniter, &1)) do
        nil ->
          igniter

        path ->
          v1_content = Gen.render_template("saas/plausible/v1/" <> v1, assigns)

          Gen.update_file(igniter, path, fn current ->
            if Gen.same_code?(current, v1_content) do
              {:ok, Gen.render_template(template, assigns)}
            else
              {:warning,
               "#{path} was edited since it was generated, so it was left alone: it still " <>
                 "asserts the Visitors metric."}
            end
          end)
      end
    end)
  end
end
