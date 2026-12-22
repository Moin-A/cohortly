"""Checks who is calling, with the same access token the React app sends Rails.

Rails signs the token (app/services/access_token.rb) and this service checks
the signature with the same JWT_SECRET, so it doesn't have to ask Rails.
"""

import jwt
from fastapi import Depends, HTTPException
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from app import config

ALGORITHM = "HS256"  # must match Globals::ACCESS_TOKEN_ALGORITHM in Rails

# Reads "Authorization: Bearer <token>". auto_error=False: a missing header
# gives None, so every refusal below is the same 401.
bearer = HTTPBearer(auto_error=False)


def current_user_id(credentials: HTTPAuthorizationCredentials | None = Depends(bearer)) -> int:
    """The signed-in user's id. Put Depends(current_user_id) on a route to require signing in."""
    # Without a secret nothing can be checked, so nobody gets in.
    if not config.JWT_SECRET:
        raise HTTPException(status_code=503, detail="Sign-in isn't set up on this server.")
    if credentials is None:
        raise _unauthorized()

    try:
        # Naming the algorithm matters: the token must not get to choose it.
        payload = jwt.decode(
            credentials.credentials, config.JWT_SECRET, algorithms=[ALGORITHM], options={"require": ["exp", "sub"]}
        )
        return int(payload["sub"])
    except (jwt.InvalidTokenError, ValueError):
        raise _unauthorized() from None


def _unauthorized() -> HTTPException:
    return HTTPException(status_code=401, detail="Sign in first.", headers={"WWW-Authenticate": "Bearer"})
