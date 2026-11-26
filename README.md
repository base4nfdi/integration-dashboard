<div align="center">

# Base4NFDI Integration Dashboard

**One overview of every incubator and use case integrating the NFDI Basic Services.**

[![Zola](https://img.shields.io/badge/Zola-0.23.6-1f2937?logo=rust&logoColor=white)](https://www.getzola.org/)
[![Node.js](https://img.shields.io/badge/Node.js-22-339933?logo=nodedotjs&logoColor=white)](https://nodejs.org/)
[![nginx](https://img.shields.io/badge/nginx-1.27-009639?logo=nginx&logoColor=white)](https://nginx.org/)
[![Docker Compose](https://img.shields.io/badge/Docker-Compose-2496ED?logo=docker&logoColor=white)](https://docs.docker.com/compose/)
[![Data: NocoDB](https://img.shields.io/badge/data-NocoDB-7c3aed)](https://nocodb.nfdi.de)

[How it works](#how-it-works) ·
[Quick start](#quick-start) ·
[Configuration](#configuration) ·
[Operations](#operating-the-deployment) ·
[NocoDB](#working-with-nocodb) ·
[Local development](#local-development) ·
[Scripts reference](scripts/README.md)

</div>

---

The dashboard is a static website built with [Zola](https://www.getzola.org/). It tracks how consortia adopt the four Basic Services: **IAM4NFDI**, **TS4NFDI**, **DMP4NFDI** and **PID4NFDI**. Every page is generated when the Docker image is built, from the services' public pages, NFDI news, and the dashboard tables in [NocoDB](https://nocodb.nfdi.de). The running container is a plain nginx server that never contacts NocoDB.

> [!IMPORTANT]
> **The live site only changes when you rebuild the image.** Editing NocoDB, or new entries appearing on the public service pages, has no effect until the next [refresh](#refresh-the-data).

## How it works

```mermaid
flowchart LR
    subgraph sources["Sources"]
        direction TB
        S1["Public service pages<br/>IAM · TS · DMP · PID"]
        S2["NFDI news &amp;<br/>success stories"]
    end

    subgraph build["docker compose build · ./build.sh"]
        direction TB
        B1["fetch + parse<br/>data/parsed/*.json"]
        B2["sync with NocoDB<br/>(token only)"]
        B3["static/data.json<br/>+ logos, fonts"]
        B4["generate pages<br/>content/integrations/"]
        B5["zola build<br/>public/"]
        B1 --> B2 --> B3 --> B4 --> B5
    end

    DB[("NocoDB<br/>Incubators · User_Stories<br/>REF_Partners · REF_Entities")]
    WEB["nginx container<br/>:PORT"]

    S1 --> B1
    S2 --> B1
    B2 <-->|"read + write"| DB
    B5 --> WEB
```

Without a NocoDB token, the NocoDB step is skipped. If `static/data.json` is already present locally, the site is built from it. If it is missing, incubator pages and partner logos are skipped; set `NOCODB_API_TOKEN` to fill them. A data refresh needs **outbound internet access** to fetch source pages, news, logos and fonts. A later rebuild that only changes pages, templates, or styles reuses the data layer and does not fetch again.

The full list of steps is in [scripts/README.md](scripts/README.md#when-the-dashboard-updates).

### What a build writes to NocoDB

> [!WARNING]
> With `NOCODB_API_TOKEN` set, **every build writes to NocoDB**. It runs these steps with `--apply`, without a dry-run first:

| Step | Effect on NocoDB |
| --- | --- |
| `ensure-incubators-schema` | Adds missing columns to the Incubators table |
| `push-source-pages-to-nocodb` | Creates incubators listed on public pages but missing in NocoDB |
| `push-pid-use-cases-to-nocodb` | Creates missing PID use cases in User_Stories |
| `patch-published-integrations` | Overwrites cells that **differ** from the public source, copies `inc_status`, sets *Finished* after `inc_end` |

The dashboard mirrors the service websites: a build **overwrites source-backed cells** (dates, cycle, description, goals, results, service type, status, …) with the published values. It **never deletes rows**, and keeps cells the source leaves empty, titles written in NocoDB, page slugs (`key_article`), and existing partner sets. To preview the patch before it runs, use the dry-run workflow in [scripts/README.md](scripts/README.md#update-already-published-incubators-and-use-cases).

## Quick start

**Prerequisites:** Docker with Docker Compose, a checkout of this repository, and a [NocoDB API token](https://nocodb.nfdi.de/dashboard/#/account/tokens) (optional, but needed for live data).

```bash
cp .env.example .env               # then set NOCODB_API_TOKEN, BASE_URL, PORT
# First build on this machine (no base4nfdi-dashboard image yet):
PREV_IMAGE=empty-prev docker compose up -d --build
# Later rebuilds, including a content-only deploy:
docker compose up -d --build
# Weekly data refresh (also after NocoDB or public source changes):
# CACHE_BUST=$(date +%s) docker compose up -d --build
docker compose ps                  # wait for "healthy"
```

The site is now available at `http://localhost:8080`, or whatever `PORT` you set.

## Configuration

All settings live in `.env` in the repository root. Start from [`.env.example`](.env.example), and **never commit `.env`**.

| Variable | Required | Rebuild needed | Purpose |
| --- | :---: | :---: | --- |
| `NOCODB_API_TOKEN` | ✅ for live data | ✅ | NocoDB access. Leave empty to build from `static/data.json` |
| `BASE_URL` | ✅ | ✅ | Public address as typed in the browser, e.g. `https://dashboard.example.org`. Every internal link is built from it, so a wrong value breaks navigation |
| `PORT` | — | ❌ | Host port for nginx (default `8080`). `docker compose up -d` is enough after changing it |
| `NOCODB_*_TABLE_ID`, `NOCODB_*_VIEW_ID`, `NOCODB_BASE_URL`, `NOCODB_PAGE_SIZE` | — | ✅ | Point the build at other tables or views. The defaults match the dashboard tables |
| `FETCH_TIMEOUT_MS`, `FETCH_RETRIES` | — | ✅ | Network tuning for downloads during the build |
| `REFRESH_LOGOS` | — | ✅ | Set to `1` on rebuild to re-download every partner and institution logo. Default: reuse logos already in the current image |
| `PREV_IMAGE` | — | ✅ | Image to copy logos from. Default `base4nfdi-dashboard:latest`. On a machine with no image yet, set `empty-prev` |

Variables in the *Host-only* block of `.env.example` (such as `ZENODO_COMMUNITIES_CSV`) only apply when you run maintenance scripts directly with `node scripts/…`. They are not passed to the Docker build.

> [!NOTE]
> Values reach the Docker build as **build arguments**, not through the `.env` file, which `.dockerignore` excludes. That is why any change to them needs a rebuild.

## Operating the deployment

All commands run from the repository root.

### Refresh the data

This is the command to run after reviewers edit NocoDB, or whenever the site should pick up new entries from the public sources. Schedule it on the host that serves the site; see [Schedule the weekly refresh](#schedule-the-weekly-refresh).

```bash
CACHE_BUST=$(date +%s) docker compose up -d --build
```

> [!TIP]
> **Why `CACHE_BUST`?** The fetch is its own image layer. It reruns when `scripts/`, `build.sh`, or a pipeline build argument changes, or when `CACHE_BUST` is a new value. Edits under `content/`, `templates/`, `sass/`, and tracked `static/` (except `static/fonts/`) rebuild the site only and keep the previous `fetched_at`. The Node and Zola toolchain stays cached either way. In the build log, a skipped fetch is a pipeline step marked `CACHED` with no script output. The line `pipeline run id:` is printed only when that step runs. `pipeline run id: none` means it ran without `CACHE_BUST`. Pruning the BuildKit cache (`docker builder prune`) drops the fetch layer, so the next build fetches again.

> [!TIP]
> **Logo downloads.** A `CACHE_BUST` rebuild still fetches NocoDB and source data. Partner and institution logo **files** are copied out of the image already on the machine (`base4nfdi-dashboard:latest`) and reused. A logo is downloaded when its URL is new, the file is missing, or you set `REFRESH_LOGOS=1`. The build log should show `downloaded=0` and no per-logo `[refresh]` lines. To force a full logo re-download (the image at the same URL was replaced), run `CACHE_BUST=$(date +%s) REFRESH_LOGOS=1 docker compose up -d --build`.

### Schedule the weekly refresh

Run the weekly fetch on the host that serves the site, as the account that owns the checkout and can run Docker without `sudo` (`docker` listed in `groups`). Monday at 08:00 in that host's timezone matches the index label "Refreshed every week".

Cron starts with a minimal `PATH` and treats `%` as a newline, so keep the command in a script. Paths below use `/path/to/dashboard` for the checkout directory. Substitute the absolute path on that host. The script itself finds the checkout from its own location.

```bash
timedatectl          # 08:00 follows this timezone
groups               # must include docker
docker compose version
```

From the checkout:

```bash
cat > refresh-data.sh << 'EOF'
#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export CACHE_BUST="$(date +%s)"
docker compose up -d --build
EOF
chmod 755 refresh-data.sh
```

Run it once from a login shell and wait until it finishes. The log should contain `pipeline run id:` and a number, and `docker compose ps` should report **healthy**.

```bash
./refresh-data.sh
```

Cron does not start in the checkout, so the crontab entry uses absolute paths. Install it with `crontab -e` for the same account:

```
0 8 * * 1 flock -n /tmp/zola-dashboard-refresh.lock /path/to/dashboard/refresh-data.sh >> /path/to/dashboard/refresh-data.log 2>&1
```

`flock` skips the run when a build is still going. Build output, including fetch errors, goes to `refresh-data.log` in the checkout and does not appear in `docker compose logs`. Confirm with `crontab -l`.

`refresh-data.sh` and `refresh-data.log` stay on the host. Do not commit them. A content deploy does not replace this job. `docker builder prune` still drops the cached fetch, so the next Monday run (or the next content build) fetches again.

### Which command when

| Situation | Command |
| --- | --- |
| Hand-written page, template, or style changed | `docker compose up -d --build` |
| NocoDB edited, or public sources changed | `CACHE_BUST=$(date +%s) docker compose up -d --build` |
| Weekly refresh on the server | [Monday 08:00 crontab](#schedule-the-weekly-refresh) |
| Partner or institution logo replaced at the same URL | `CACHE_BUST=$(date +%s) REFRESH_LOGOS=1 docker compose up -d --build` |
| `scripts/` or `build.sh` changed | `docker compose up -d --build` (the fetch reruns because those files are its inputs) |
| Token or another pipeline variable changed (`NOCODB_*`, `FETCH_*`, `REFRESH_LOGOS`) | `docker compose up -d --build` |
| `BASE_URL` changed | `docker compose up -d --build` (site layer only) |
| `PORT` changed, or the container was stopped | `docker compose up -d` |
| Toolchain looks broken; rebuild everything from scratch | `docker compose build --no-cache && docker compose up -d` |

### Status and logs

```bash
docker compose ps            # container state; "healthy" once nginx answers
docker compose logs -f web   # nginx access and error logs
```

> [!NOTE]
> Build errors, such as a failing script or an unreachable NocoDB, are printed **during** `docker compose up --build` or `docker compose build`. They do not appear in `docker compose logs`. If a build fails, the previous container keeps running unchanged.

### Stop, start, remove

```bash
docker compose stop          # stop, keep container and image
docker compose start         # start again without rebuilding

docker compose down          # remove container and network; the image stays
docker compose down --rmi all  # also remove the base4nfdi-dashboard:latest image
```

The stack has no volumes: the generated HTML lives inside the image, so removing the container loses nothing that a rebuild can't recreate.

<details>
<summary><b>What the <code>up -d --build</code> flags mean</b></summary>

| Part | Meaning |
| --- | --- |
| `up` | Create and start the `web` service |
| `-d` | Detached: nginx keeps running in the background |
| `--build` | Rebuild the image first. Steps whose inputs are unchanged are taken from the cache |

</details>

## Working with NocoDB

Reviewers maintain content directly in the NocoDB UI, in the **Incubators**, **User_Stories**, **REF_Partners** and **REF_Entities** tables. Changes go live with the next [refresh](#refresh-the-data).

| Task | Handled by the build? | How |
| --- | :---: | --- |
| Reviewer edits a row | ✅ | [Refresh](#refresh-the-data). Source-backed fields are reset to the public page on the next build, so fix those on the service website |
| A new incubator appears on a DMP, IAM or TS public page | ✅ | Created in NocoDB automatically on the next build |
| A new PID use case appears upstream | ✅ | Created in User_Stories automatically on the next build |
| A value changes or appears on the public page | ✅ | Written to NocoDB automatically on the next build |
| Review patches **before** they reach NocoDB | ❌ | Dry-run workflow in [scripts/README.md](scripts/README.md#update-already-published-incubators-and-use-cases), **before** the next build |
| An incubator was withdrawn or never started | ❌ | Delete or archive the row in NocoDB, and remove its page under `content/integrations/` |
| Backfill partner logos and websites, or sync REF_Entities from Wikidata | ❌ | Maintenance scripts in [scripts/README.md](scripts/README.md#scripts) |

## Local development

You need **Node.js 22** and **[Zola 0.23.6](https://www.getzola.org/documentation/getting-started/installation/)**. No `npm install` is required, because the scripts only use the Node standard library.

```bash
./build.sh                   # full pipeline + zola build into public/
zola serve                   # live-reloading preview at http://127.0.0.1:1111
```

- `./build.sh` reads `NOCODB_API_TOKEN` from the environment or from `.env`. **If a token is found, the [NocoDB writes](#what-a-build-writes-to-nocodb) happen locally too.** If you only want to work on templates or styles, leave the token empty.
- Pipeline output under `data/sources/`, `data/parsed/`, `static/data.json`, `static/ref-directory.json`, `static/img/partner-logos/`, `static/img/ref-logos/`, and generated pages in `content/integrations/` (except the section indexes) is local build output. It is gitignored and must not be committed.
- Extra arguments are passed to Zola, for example `./build.sh --base-url https://dashboard.example.org`. `--pipeline-only` is the exception: it stops before Zola so the image can rebuild the site from the previous fetch.

<details>
<summary><b>Repository layout</b></summary>

| Path | Contents |
| --- | --- |
| `content/` | Zola pages. Generated pages under `content/integrations/{dmp,iam,pid,ts}/` are local build output and are not tracked; other pages are written by hand |
| `templates/`, `sass/` | Zola templates and styles |
| `static/` | Fonts, site marks, and `theme.js`. `data.json`, `ref-directory.json`, and cached partner and reference logos are local pipeline output and are not tracked |
| `scripts/` | Data pipeline and NocoDB maintenance tools; see [scripts/README.md](scripts/README.md) |
| `data/sources/`, `data/parsed/` | Local pipeline output: downloaded source pages, parsed JSON, and comparison and patch reports. Not tracked |
| `docker/nginx.conf` | nginx config for the runtime image |
| `build.sh` | The pipeline entry point, used by Docker and locally |
| `zola.toml` | Site configuration, including the `preview` flag |

</details>

## Publishing checklist

- [ ] `BASE_URL` in `.env` matches the public address exactly (scheme, host, no trailing path)
- [ ] `NOCODB_API_TOKEN` is set, so the build uses live data
- [ ] `preview = false` in `zola.toml`. While it is `true`, the header shows a *Preview* badge and search engines are asked not to index the site
- [ ] Data refreshed with `CACHE_BUST=$(date +%s) docker compose up -d --build`, and `docker compose ps` reports **healthy**
- [ ] The Monday 08:00 refresh is installed for the account that runs Docker ([schedule](#schedule-the-weekly-refresh))

## Safety

- 🔑 Keep `NOCODB_API_TOKEN` in `.env` or in deployment secrets, **never in git**.
- ✍️ Builds with a token write to NocoDB ([details](#what-a-build-writes-to-nocodb)). Maintenance scripts run by hand default to **dry-run**; pass `--apply` only after reviewing their output.
- 🛡️ `fetch-nocodb-data` refuses to overwrite `static/data.json` when NocoDB returns zero incubators, so an empty API response cannot wipe the site.

## License

The code in this repository — scripts, templates, styles, and the build and runtime configuration — is licensed under the [MIT License](LICENSE.md). Copyright (c) 2026 Base4NFDI.

Hand-written pages are licensed under Creative Commons [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

Incubator descriptions, downloaded source pages, parsed records, and third-party logos are not covered by either licence. They are produced locally by the pipeline, are not tracked in git, and remain with their respective owners. Names and logos of organisations, products, and services are trademarks of their respective owners.
