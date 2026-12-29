import importlib.util
import sys
from pathlib import Path

import pytest

SCRIPTS = Path(__file__).resolve().parent.parent


def load_script(name):
    if name in sys.modules:
        return sys.modules[name]
    spec = importlib.util.spec_from_file_location(name, SCRIPTS / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


@pytest.fixture(scope="session")
def aea():
    return load_script("audio_edge_analysis")


@pytest.fixture(scope="session")
def bsa():
    return load_script("audio_banter_split_analysis")


@pytest.fixture(scope="session")
def review():
    return load_script("banter_split_review")
