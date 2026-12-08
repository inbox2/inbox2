# The inbox2.com site for Cloudflare Pages, deployed by Pushleft (.pl.yaml):
# the release runs `wrangler pages deploy /site` once from this image.
FROM node:24-slim AS build
WORKDIR /app
RUN corepack enable
COPY package.json yarn.lock ./
RUN yarn install --frozen-lockfile --ignore-scripts
COPY . .
RUN yarn lint && yarn build

# node:24-slim with upgraded packages: the production image scan blocks older bases.
FROM node:24-slim
RUN apt-get update && apt-get upgrade -y && rm -rf /var/lib/apt/lists/* \
 && npm install -g wrangler@4 && npm cache clean --force
COPY --from=build /app/build/client /site
