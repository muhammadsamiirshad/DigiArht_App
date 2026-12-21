import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))          # tests can import each other (test_api_rest uses test_api)
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))   # the app package
