"""
Copies the server into your Hugging Face Space's git folder, ready to commit and push.

    git clone https://huggingface.co/spaces/<you>/<space>  C:\\work\\space      (once)
    python tools/make_hf_space.py C:\\work\\space
    cd C:\\work\\space && git add -A && git commit -m "DigiArht server" && git push

What it does
  * copies app/, requirements.txt, hf_space/Dockerfile and models/outlook_model.json into the Space folder;
  * copies models/manifest.json + *.onnx too, ONLY if you pass --with-models (they become as public as the Space;
    the safer way is a private model repo + the MODELS_REPO and HF_TOKEN secrets, see docs/CORE_SETUP.md);
  * keeps the Space's README.md header (title, emoji, ...) and only makes sure it says sdk: docker and
    app_port: 7860. It stops, changing nothing, if the Space is not a Docker Space: changing the SDK of an old
    free Space could lose its free hardware.
"""
import argparse
import re
import shutil
import sys
from pathlib import Path

SERVER = Path(__file__).resolve().parent.parent


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("space_dir", type=Path)
    ap.add_argument("--with-models", action="store_true")
    a = ap.parse_args()
    space = a.space_dir.resolve()
    if not (space / ".git").exists():
        sys.exit(f"{space} is not a git clone of your Space (no .git folder)")

    readme = space / "README.md"
    text = readme.read_text(encoding="utf-8").replace("\r\n", "\n") if readme.exists() else ""
    m = re.match(r"^---\n(.*?)\n---\n?", text, re.S)
    header = m.group(1) if m else "title: DigiArht API\nemoji: 🌽\ncolorFrom: green\ncolorTo: yellow\nsdk: docker"
    sdk = re.search(r"^sdk:\s*(\S+)", header, re.M)
    if sdk and sdk.group(1) != "docker":
        sys.exit(f"This Space uses sdk: {sdk.group(1)}, not docker. Nothing was changed. Tell Claude: the server "
                 "can be mounted inside a Gradio app instead, without changing the SDK.")
    if not sdk:
        header += "\nsdk: docker"
    header = re.sub(r"^app_port:.*$", "app_port: 7860", header, flags=re.M)
    if "app_port:" not in header:
        header += "\napp_port: 7860"
    body = ("# DigiArht API\n\nGrading (v2 pipeline, ONNX) and price service for the DigiArht app. "
            "Health check: `/health`.\n")
    readme.write_text(f"---\n{header.strip()}\n---\n\n{body}", encoding="utf-8")

    for name in ("app",):
        shutil.rmtree(space / name, ignore_errors=True)
        shutil.copytree(SERVER / name, space / name, ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
    shutil.copy2(SERVER / "requirements.txt", space / "requirements.txt")
    shutil.copy2(SERVER / "hf_space" / "Dockerfile", space / "Dockerfile")
    (space / "models").mkdir(exist_ok=True)
    shutil.copy2(SERVER / "models" / "outlook_model.json", space / "models" / "outlook_model.json")
    if a.with_models:
        files = [SERVER / "models" / "manifest.json", *sorted((SERVER / "models").glob("*.onnx"))]
        missing = [f.name for f in files if not f.exists()]
        if missing or len(files) < 6:
            sys.exit(f"models missing in server/models: {missing or 'expected manifest.json + 5 .onnx'}")
        for f in files:
            shutil.copy2(f, space / "models" / f.name)
        ga = space / ".gitattributes"
        rules = ga.read_text() if ga.exists() else ""
        if "*.onnx" not in rules:
            ga.write_text(rules.rstrip() + "\n*.onnx filter=lfs diff=lfs merge=lfs -text\n")
    print(f"Space folder ready: {space}\nNext: git add -A, git commit, git push. Then set the secrets "
          "(docs/CORE_SETUP.md step 3) and open https://<you>-<space>.hf.space/health")


if __name__ == "__main__":
    main()
