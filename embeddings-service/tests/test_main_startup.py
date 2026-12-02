import importlib

import pytest


def test_config_requires_google_api_key(monkeypatch):
    monkeypatch.delenv("GOOGLE_API_KEY", raising=False)

    with pytest.raises(KeyError):
        from app import config
        importlib.reload(config)


def test_config_defaults_the_vector_size_to_3072(monkeypatch):
    monkeypatch.setenv("GOOGLE_API_KEY", "test-key")
    monkeypatch.delenv("EMBEDDING_VECTOR_SIZE", raising=False)

    from app import config
    importlib.reload(config)

    assert config.VECTOR_SIZE == 3072


def test_config_defaults_captions_url_host_to_none(monkeypatch):
    monkeypatch.setenv("GOOGLE_API_KEY", "test-key")
    monkeypatch.delenv("CAPTIONS_URL_HOST", raising=False)

    from app import config
    importlib.reload(config)

    assert config.CAPTIONS_URL_HOST is None
