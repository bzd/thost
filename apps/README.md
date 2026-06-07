# apps/

FastAPI applications live here, one directory per app slug:

```
apps/<slug>/
  app/main.py        # FastAPI entrypoint (uvicorn app.main:app)
  requirements.txt
  .venv/             # created on install (gitignored)
```

The repo ships **no apps** by default. `scripts/install-app.sh <slug>` scaffolds a new app from
`config/templates/` (a generic hello + `/health` service), then installs it. Scaffolded app
directories are **gitignored** — they exist on the host only. Edit `apps/<slug>/` to build the real
app and re-run `./scripts/install-app.sh <slug>` to redeploy.
