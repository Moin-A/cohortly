import time

import jwt
import pytest

from app import config
from test_search_endpoint import QUERY, client, embedder, generator  # noqa: F401 (fixtures)

SECRET = "a-secret-only-for-tests-0123456789abcdef"


@pytest.fixture(autouse=True)
def secret(monkeypatch):
    monkeypatch.setattr(config, "JWT_SECRET", SECRET)


def token(secret=SECRET, algorithm="HS256", **changes) -> str:
    """A token like Rails' AccessToken.encode makes. Pass name=None to leave a field out."""
    now = int(time.time())
    payload = {"sub": "5", "email": "s@example.com", "iat": now, "exp": now + 900} | changes
    return jwt.encode({k: v for k, v in payload.items() if v is not None}, secret, algorithm=algorithm)


async def search(client, authorization=None):
    headers = {"Authorization": authorization} if authorization else {}
    return await client.post("/media_files/3/search", json={"query": QUERY}, headers=headers)


@pytest.fixture
def real_auth(client):
    # The shared client skips signing in; these tests are about signing in.
    from app.auth import current_user_id
    from app.main import app

    app.dependency_overrides.pop(current_user_id)


async def test_a_signed_in_user_can_search(client, real_auth):
    response = await search(client, f"Bearer {token()}")

    assert response.status_code == 200


@pytest.mark.parametrize(
    "authorization",
    [
        None,
        "Bearer not-a-token",
        f"Basic {token()}",
        f"Bearer {token(secret='someone-elses-secret-0123456789abcdef')}",
        f"Bearer {token(exp=int(time.time()) - 1)}",
        f"Bearer {token(exp=None)}",
        f"Bearer {token(sub=None)}",
        f"Bearer {token(secret='', algorithm='none')}",
    ],
    ids=["no token", "garbage", "not bearer", "wrong secret", "expired", "never expires", "no user", "unsigned"],
)
async def test_anyone_else_is_refused_before_anything_is_embedded(client, real_auth, embedder, authorization):
    response = await search(client, authorization)

    assert response.status_code == 401
    assert response.headers["WWW-Authenticate"] == "Bearer"
    assert embedder.calls == []


async def test_nobody_gets_in_when_the_server_has_no_secret(client, real_auth, embedder, monkeypatch):
    monkeypatch.setattr(config, "JWT_SECRET", None)

    response = await search(client, f"Bearer {token()}")

    assert response.status_code == 503
    assert embedder.calls == []


async def test_the_health_check_needs_no_token(client, real_auth):
    assert (await client.get("/health")).status_code == 200
