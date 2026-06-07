from fastapi import FastAPI

app = FastAPI(title="@APP_SLUG@", version="0.1.0")


@app.get("/")
def root() -> dict[str, str]:
    return {"app": "@APP_SLUG@", "status": "ok"}


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "healthy"}
