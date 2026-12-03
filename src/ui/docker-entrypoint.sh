#!/bin/sh
# Render the UI's runtime config (/usr/share/nginx/html/config.json)
# from container environment at startup, then run nginx.
#
# One image works in every environment: nothing OIDC/API is baked into
# the bundle. The values are public identifiers (issuer, client id,
# audience) — no secret ever goes in this file. All default to empty,
# which renders the "Sign-in isn't configured" screen.
#
#   OIDC_ISSUER      OIDC issuer base URL (default: $AUTH_ISSUER)
#   OIDC_CLIENT_ID   SPA client id registered for this UI
#   OIDC_AUDIENCE    expected `aud` of the ID token (default: empty,
#                    which means the client id — what Okta puts there).
#                    Never the API's AUTH_AUDIENCE: that is the access
#                    token's audience, and it fails every sign-in with
#                    "the identity token was issued for a different
#                    audience".
#   API_URL          API origin; empty means relative /api/* against
#                    this origin (front door / Ingress)
#   AUTH_DISABLED    "true" renders the dev-only no-auth shortcut;
#                    anything else renders false
set -eu

CONFIG_FILE=/usr/share/nginx/html/config.json

json_escape() {
  # Escape backslash and double-quote; strip newlines (values are
  # URLs/ids and must not contain control characters).
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr -d '\n\r'
}

ISSUER="${OIDC_ISSUER:-${AUTH_ISSUER:-}}"
CLIENT_ID="${OIDC_CLIENT_ID:-}"
AUDIENCE="${OIDC_AUDIENCE:-}"
API_URL="${API_URL:-}"

case "${AUTH_DISABLED:-false}" in
  true) AUTH_DISABLED_JSON=true ;;
  *) AUTH_DISABLED_JSON=false ;;
esac

cat > "$CONFIG_FILE" <<EOF
{
  "issuer": "$(json_escape "$ISSUER")",
  "clientId": "$(json_escape "$CLIENT_ID")",
  "audience": "$(json_escape "$AUDIENCE")",
  "apiUrl": "$(json_escape "$API_URL")",
  "authDisabled": $AUTH_DISABLED_JSON
}
EOF

exec "$@"
