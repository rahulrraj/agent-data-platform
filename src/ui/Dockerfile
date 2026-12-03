# Build the React UI, serve the static bundle with nginx.
# Build from the repo root: docker build -f src/ui/Dockerfile -t agent-ui:latest .
# Bases are minor-pinned (node 20-slim; nginx-unprivileged 1.28-alpine).
# Digest pinning is deferred: digests are per-architecture and could not
# be resolved without docker here.
# Bases come from ECR Public, not Docker Hub (Docker Hub 429s on
# rate-limited networks).
#
# Runtime config, not build args: the UI loads its OIDC/API settings
# from /config.json at startup (see src/ui/src/config.js). The image
# ships the empty default (src/ui/public/config.json); the entrypoint
# renders the real values from container env before nginx starts, so
# one image works in every environment — changing a value needs a
# container restart, never a rebuild. No VITE_* build args: the
# 2026-11-25 ARG-before-FROM fix they needed is moot now that the
# values are not baked in at all.
FROM public.ecr.aws/docker/library/node:20-slim AS build
WORKDIR /app
COPY src/ui/package.json src/ui/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY src/ui/ ./
RUN npm run build

# nginx-unprivileged (m-27): runs as the nginx user (UID 101) and
# listens on 8080 — the stock nginx:alpine image runs as root on port
# 80, and merely adding USER nginx to it breaks on its root-owned
# cache/run paths. Keep nginx.conf's listen and the k8s Service
# targetPort on 8080 to match.
FROM public.ecr.aws/nginx/nginx-unprivileged:1.28-alpine
COPY --from=build /app/dist /usr/share/nginx/html
COPY src/ui/nginx.conf /etc/nginx/conf.d/default.conf
COPY src/ui/docker-entrypoint.sh /docker-entrypoint.sh
# The entrypoint runs as the nginx user (USER nginx below) and rewrites
# config.json at startup, so it must own the html directory.
# nginx-unprivileged already runs as the nginx user, so this step needs
# root (as nginx it fails: "chmod: Operation not permitted"); back to
# nginx right after.
USER root
RUN chmod +x /docker-entrypoint.sh \
    && chown -R nginx:nginx /usr/share/nginx/html
USER nginx
ENTRYPOINT ["/docker-entrypoint.sh"]
# Setting ENTRYPOINT clears the base image's CMD (the image then has
# Cmd=null, the entrypoint's `exec "$@"` runs nothing and the container
# exits at once), so it is restated here.
CMD ["nginx", "-g", "daemon off;"]
EXPOSE 8080
