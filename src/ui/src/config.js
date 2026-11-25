// Runtime configuration for the UI, loaded from /config.json served by
// the same origin as the app (nginx in the container, Vite dev server
// locally, S3/CloudFront on Lambda).
//
// One UI image works in every environment: the values are rendered
// into config.json at deploy time — by docker-entrypoint.sh from
// container env in Docker/k8s, by the deploy-lambda workflow from the
// Function URL — never baked into the bundle. Nothing here is a
// secret: the issuer, client id, and audience are public identifiers
// (the same values the API carries in its ConfigMap); no token or key
// ever appears in this file.
//
// Shape: { issuer, clientId, audience, apiUrl, authDisabled }.
// `apiUrl` is the API origin for deployments where the UI cannot call
// relative /api/* (Lambda behind CloudFront); empty means relative.
// `authDisabled` is the dev-only no-auth shortcut, rendered by the
// deployment that serves the file — a build cannot turn it on: the
// shipped public/config.json has it false, and the container
// entrypoint overwrites the file at startup.

export function emptyRuntimeConfig() {
  return {
    issuer: "",
    clientId: "",
    audience: "",
    apiUrl: "",
    authDisabled: false,
  };
}

// Coerce an unknown /config.json body into the shape above: missing
// or mistyped fields fall back to empty, and trailing slashes are
// stripped so "https://api.example.com/" does not produce
// "//api/health" (the old m-47 normalization, now at load time).
export function normalizeRuntimeConfig(raw) {
  const cfg = emptyRuntimeConfig();
  if (!raw || typeof raw !== "object") return cfg;
  if (typeof raw.issuer === "string") {
    cfg.issuer = raw.issuer.replace(/\/+$/, "");
  }
  if (typeof raw.clientId === "string") cfg.clientId = raw.clientId;
  if (typeof raw.audience === "string") cfg.audience = raw.audience;
  if (typeof raw.apiUrl === "string") {
    cfg.apiUrl = raw.apiUrl.replace(/\/+$/, "");
  }
  cfg.authDisabled = raw.authDisabled === true;
  return cfg;
}

let cachedPromise = null;
let loaded = null;

/**
 * Fetch /config.json once (module-scope cache, per page load) and
 * resolve to the normalized config. Any failure — non-OK response,
 * unreadable body, fetch throwing — resolves to the empty config,
 * so the app shows "Sign-in isn't configured" instead of crashing:
 * a UI that loaded but cannot read its own config has no settings.
 * `fetchFn` is a parameter so tests can pass a stub; production code
 * never passes it.
 */
export function loadRuntimeConfig(fetchFn = globalThis.fetch) {
  if (!cachedPromise) {
    cachedPromise = (async () => {
      let cfg = emptyRuntimeConfig();
      try {
        const res = await fetchFn("/config.json", {
          headers: { Accept: "application/json" },
        });
        if (res?.ok) {
          const raw = await res.json().catch(() => null);
          cfg = normalizeRuntimeConfig(raw);
        }
      } catch {
        cfg = emptyRuntimeConfig();
      }
      loaded = cfg;
      return cfg;
    })();
  }
  return cachedPromise;
}

/**
 * The loaded config, or the empty config when loadRuntimeConfig has
 * not run yet — synchronous call sites (api.js, getAuthConfig) never
 * crash on an unloaded config; App loads it before authenticating.
 */
export function getRuntimeConfig() {
  return loaded ?? emptyRuntimeConfig();
}

/** Test-only: drop the cached load so the next load fetches again. */
export function resetRuntimeConfig() {
  cachedPromise = null;
  loaded = null;
}
