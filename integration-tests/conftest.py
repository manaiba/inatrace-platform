import sys
from pathlib import Path

# The harness lives beside the tests, not in the `inatrace` package: pytest's
# importlib mode does not put this directory on sys.path by itself.
sys.path.insert(0, str(Path(__file__).resolve().parent))
