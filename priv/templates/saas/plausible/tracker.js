// Counts visits to the public pages with Plausible Analytics, which sets no cookie
// and keeps nothing in the browser. Off unless the page names a Plausible site
// (PLAUSIBLE_DOMAIN, config/runtime.exs). Only the pages listed here are reported:
// other addresses carry ids and one-time tokens (/password-reset/<token>,
// /invitations/<token>) that must not leave the application. For the same reason a
// referrer on this site, which is the address of the page the visitor came from, is dropped.
import {init} from "../vendor/plausible"

const PAGES = new Set(["/", "/cookies", "/sign-in", "/register"])
const domain = document.querySelector("meta[name='plausible-domain']")?.content

if (domain) {
  init({
    domain,
    logging: false,
    transformRequest: payload => {
      if (!PAGES.has(new URL(payload.u).pathname)) return null
      if (payload.r && new URL(payload.r).origin === location.origin) payload.r = null
      return payload
    }
  })
}
