#!/usr/bin/env python3
"""Phase 4: start one LLM server on a GPU and load-test it with k6 at several user counts.

Runs on Kaggle (sent there by scripts/run-kaggle.sh) or locally with --local, which uses the
llama-server and k6 already installed, only to check the script's logic.

A Kaggle script is a single file, so run-kaggle.sh fills in EMBEDDED with the settings and the
k6 scripts from load-tests/. That way Kaggle runs exactly the same k6 code as Phases 2 and 3.
"""
import hashlib
import json
import os
import subprocess
import sys
import tarfile
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

EMBEDDED = None  # replaced by run-kaggle.sh

PORT = 8099
URL = f"http://127.0.0.1:{PORT}"

# Everything is pinned by version and sha256, so every run uses identical files.
# llama.cpp b12004 is the same build as the image in k8s/base/10-deployment.yaml.
LLAMACPP = "https://github.com/ggml-org/llama.cpp/releases/download/b12004/"
DOWNLOADS = {
    "llama": (LLAMACPP + "llama-b12004-bin-ubuntu-cuda-12.8-x64.tar.gz",
              "5a6a1d3a1aed8718016ffddc075af39197d0163f107cccb509ed227850cc1811"),
    # CUDA runtime libraries that the build above links against.
    "cudart": (LLAMACPP + "cudart-llama-b12004-bin-ubuntu-cuda-12.8-x64.tar.gz",
               "6a39ca47b6999e57fffa31f22a798e851fecd18653b97203de6273442b3125ed"),
    # Same k6 version as the local CLI and k8s/loadtest/k6-job.yaml.
    "k6": ("https://github.com/grafana/k6/releases/download/v2.4.0/k6-v2.4.0-linux-amd64.tar.gz",
           "5a5ecf23529ccf93135bc7e5b0c1cd5126ecf5f2672e22eed1556a0ab74abb87"),
}
GGUF_REPO = ("https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/"
             "91cad51170dc346986eccefdc2dd33a9da36ead9/")
GGUF = {
    "fp16": ("qwen2.5-1.5b-instruct-fp16.gguf",
             "fc89e330deb3fd8fa560f1c0f35a1e2b8da96d59e13445559ed190307a6f5649"),
    "q8": ("qwen2.5-1.5b-instruct-q8_0.gguf",
           "d7efb072e7724d25048a4fda0a3e10b04bdef5d06b1403a1c93bd9f1240a63c8"),
    "q4": ("qwen2.5-1.5b-instruct-q4_k_m.gguf",
           "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e"),
}


def log(message: str) -> None:
    print(f"==> {message}", flush=True)


def download(url: str, sha256: str, dest: Path) -> Path:
    log(f"Downloading {url.rsplit('/', 1)[1]}")
    digest = hashlib.sha256()
    with urllib.request.urlopen(url, timeout=60) as response, dest.open("wb") as out:
        while chunk := response.read(1 << 20):
            digest.update(chunk)
            out.write(chunk)
    if digest.hexdigest() != sha256:
        raise SystemExit(f"{dest.name}: checksum mismatch, got {digest.hexdigest()}")
    return dest


def find(root: Path, name: str) -> Path:
    matches = [p for p in root.rglob(name) if p.is_file()]
    if not matches:
        raise SystemExit(f"{name} not found under {root}")
    return matches[0]


def setup_kaggle(work: Path, quant: str) -> tuple:
    """Download the server, k6 and the model. Returns (llama-server, k6, model, env)."""
    def fetch_and_unpack(name: str) -> None:
        url, sha256 = DOWNLOADS[name]
        archive = download(url, sha256, work / f"{name}.tar.gz")
        with tarfile.open(archive) as tar:
            tar.extractall(work / name, filter="data")
        archive.unlink()

    filename, sha256 = GGUF[quant]
    model = work / filename
    # Download everything at once: setup time counts against the weekly GPU hours.
    with ThreadPoolExecutor() as pool:
        jobs = [pool.submit(fetch_and_unpack, name) for name in DOWNLOADS]
        jobs.append(pool.submit(download, GGUF_REPO + filename, sha256, model))
        for job in jobs:
            job.result()  # re-raises any download error
    lib_dirs = sorted({str(p.parent) for d in ("llama", "cudart") for p in (work / d).rglob("*.so*")})
    env = dict(os.environ,
               LD_LIBRARY_PATH=":".join(lib_dirs + [os.environ.get("LD_LIBRARY_PATH", "")]),
               CUDA_VISIBLE_DEVICES="0")  # Kaggle gives 2 T4s; use one so results are per GPU
    return find(work / "llama", "llama-server"), find(work / "k6", "k6"), model, env


def gpu_memory_mib():
    """Memory used on GPU 0, or None on a machine without an NVIDIA GPU."""
    try:
        out = subprocess.run(["nvidia-smi", "--id=0", "--query-gpu=memory.used",
                              "--format=csv,noheader,nounits"], capture_output=True, text=True, check=True)
        return int(out.stdout.strip())
    except (FileNotFoundError, subprocess.CalledProcessError):
        return None


def wait_until_healthy(server: subprocess.Popen, timeout_s: int = 600) -> float:
    start = time.time()
    while time.time() - start < timeout_s:
        if server.poll() is not None:
            raise SystemExit(f"Server exited with code {server.returncode}, see server.log")
        try:
            with urllib.request.urlopen(f"{URL}/health", timeout=3) as response:
                if response.status == 200:
                    return time.time() - start
        except OSError:  # not listening yet, or 503 while the model loads
            pass
        time.sleep(1)
    raise SystemExit(f"Server not healthy after {timeout_s}s, see server.log")


def main() -> None:
    local = "--local" in sys.argv
    if local:
        root = Path(__file__).resolve().parent.parent
        config = {"server": "llamacpp", "quant": "q4", "duration": os.environ.get("DURATION", "10s"),
                  "levels": [int(n) for n in os.environ.get("LEVELS", "1 4").split()]}
        out, tests = Path(os.environ["OUT"]), root / "load-tests"
        server_bin, k6, env = "llama-server", "k6", dict(os.environ)
        model = root / "models" / GGUF["q4"][0]
    else:
        config = EMBEDDED["config"]
        out, work = Path("/kaggle/working"), Path("/tmp/bench")
        tests = work / "load-tests"
        for name, text in EMBEDDED["load_tests"].items():
            path = tests / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
        subprocess.run(["nvidia-smi"], check=True)  # fail early if the session has no GPU
        server_bin, k6, model, env = setup_kaggle(work, config["quant"])
    out.mkdir(parents=True, exist_ok=True)

    command = [
        str(server_bin), "-m", str(model), "--host", "127.0.0.1", "--port", str(PORT),
        "-ngl", "99",         # put every layer on the GPU
        "--parallel", "64",   # one slot per user at the highest level, so nothing waits in a queue
        "-c", "32768",        # shared by all slots: 512 tokens each (a request needs under 200)
        "--metrics",
    ]
    info = {**config, "command": [Path(command[0]).name, "-m", model.name, *command[3:]], "local": local}
    if not local:
        gpu = subprocess.run(["nvidia-smi", "--id=0", "--query-gpu=name,driver_version,memory.total",
                              "--format=csv,noheader"], capture_output=True, text=True, check=True)
        info["gpu"] = gpu.stdout.strip()

    log(f"Starting {config['server']} {config['quant']}")
    with (out / "server.log").open("w") as server_log:
        server = subprocess.Popen(command, env=env, stdout=server_log, stderr=subprocess.STDOUT)
        try:
            info["load_seconds"] = round(wait_until_healthy(server), 1)
            log(f"Server ready after {info['load_seconds']}s")

            def k6_run(vus: int, duration: str) -> str:
                result = subprocess.run(
                    [str(k6), "run", "-q", "-e", f"BASE_URL={URL}", "-e", f"VUS={vus}",
                     "-e", f"DURATION={duration}", str(tests / "steady.js")],
                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
                if result.returncode != 0:
                    raise SystemExit(f"k6 failed:\n{result.stdout}")
                return result.stdout

            log("Warm-up (not recorded)")  # the first GPU requests are slower
            k6_run(1, "10s")
            info["gpu_memory_mib"] = {}
            for vus in config["levels"]:
                log(f"Steady load: {vus} users for {config['duration']}")
                text = k6_run(vus, config["duration"])
                (out / f"steady-{vus}vu.txt").write_text(text)
                info["gpu_memory_mib"][str(vus)] = gpu_memory_mib()
                print(text, flush=True)
        finally:
            server.terminate()
            server.wait(timeout=30)
            (out / "run-info.json").write_text(json.dumps(info, indent=2) + "\n")
    log("Done")


if __name__ == "__main__":
    main()
