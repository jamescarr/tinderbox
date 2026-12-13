defmodule Mix.Tasks.Tinderbox.Gen.Plausible do
  @shortdoc "Replaces the visitor cookie of a project generated with --stack saas with Plausible Analytics"

  @moduledoc """
  Brings a project generated with `--stack saas` before Plausible to the generation a new
  `--stack saas` project has: visits are counted by Plausible Analytics without a
  cookie, and nothing else of the browser needs consent.

  * the visitor cookie is gone: `<App>Web.Plugs.Visitor` leaves the `:browser` pipeline and
    is deleted, the landing page no longer records `landing.viewed`, and the waitlist
    and sign-in code stop passing the visitor id on,
  * the Visitors metric is gone from the funnel (`<App>.Analytics.Funnel`), from
    `/admin/validation` and from the concept's `thresholds` (`concept.exs`,
    `<App>.Concept`, `mix <app>.gen.concept`), with the tests that asserted it,
  * Plausible's tracker (`assets/vendor/plausible.js`, started by
    `assets/js/plausible.js`, imported by `assets/js/app.js`) reports the public pages when
    `PLAUSIBLE_DOMAIN` names a site, as it is registered at plausible.io; unset, nothing is
    counted,
  * `/cookies` says what the browser keeps and how visits are counted, linked from the
    landing page, with its test.

  The page controller, the funnel and the validation page are replaced only while they
  are as generated; an edited one is left alone with a warning that says what to remove
  by hand, and so is an edited test. The `anonymous_id` columns stay: they hold history.
  No migration.

  Run it in the project, after adding the tinderbox path dependency back (the install
  notice of `--stack saas` says how), then remove the dependency again:

  ```sh
  mix tinderbox.gen.plausible
  ```

  It leaves `fly.toml` and `README.md` alone: set `PLAUSIBLE_DOMAIN` in the deployment's
  environment. It refuses a project that is not a `--stack saas` project, and one that has
  `assets/vendor/plausible.js` already.
  """

  use Igniter.Mix.Task

  @impl Igniter.Mix.Task
  def info(_argv, _source) do
    %Igniter.Mix.Task.Info{
      group: :tinderbox,
      example: "mix tinderbox.gen.plausible",
      schema: [yes: :boolean]
    }
  end

  @impl Igniter.Mix.Task
  def igniter(igniter) do
    Tinderbox.Gen.Saas.Plausible.upgrade(igniter, igniter.args.options)
  end
end
