defmodule Mix.Tasks.Tinderbox.Gen.Handover do
  @shortdoc "Hands the jobs a stopping machine could not finish to the machines that stay, in a project generated with --stack saas"

  @moduledoc """
  Hands the jobs a stopping machine could not finish to the machines that stay, in a
  project generated with `--stack saas` before that stack did (a new `--stack saas`
  project does it already). Without it, a job cut off by a deploy stays `executing`
  until Lifeline rescues it two hours later.

  * adds `oban_handover` (`jamescarr/oban_handover`) to `mix.exs` and starts
    `ObanHandover` in `<App>.Application`, right after the repo,
  * moves `Oban` after the endpoint, so a stopping machine stops fetching jobs, waits
    15 seconds for the running ones while its pages are still connected, hands the
    rest over, and only then drains its sockets,
  * adds `kill_timeout = 60` to `fly.toml`, under `kill_signal`: Fly's default of
    5 seconds is shorter than Oban's 15-second grace, so the shutdown the handover
    listens for would never happen. A project that deploys elsewhere needs the same
    60 seconds from its platform.

  For the moment between the endpoint and Oban starting at boot, a request that
  enqueues a job raises.

  Run it in the project, after adding the tinderbox path dependency back (the
  install notice of `--stack saas` says how), then remove the dependency again:

  ```sh
  mix tinderbox.gen.handover
  mix deps.get
  ```

  There is nothing to migrate. It refuses a project that is not a `--stack saas`
  project, and one whose `<App>.Application` starts `ObanHandover` already.
  """

  use Igniter.Mix.Task

  @impl Igniter.Mix.Task
  def info(_argv, _source) do
    %Igniter.Mix.Task.Info{
      group: :tinderbox,
      example: "mix tinderbox.gen.handover",
      schema: [yes: :boolean],
      # Run directly, a task's adds_deps is not installed; Handover.upgrade/2 adds them to mix.exs.
      adds_deps: Tinderbox.Gen.Saas.Handover.deps()
    }
  end

  @impl Igniter.Mix.Task
  def igniter(igniter) do
    Tinderbox.Gen.Saas.Handover.upgrade(igniter, igniter.args.options)
  end
end
