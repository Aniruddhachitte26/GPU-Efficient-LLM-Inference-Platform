#!/usr/bin/env python3
"""Phase 4: start one LLM server on a GPU and load-test it with k6 at several user counts.

Runs on Kaggle (sent there by scripts/run-kaggle.sh) or locally with --local, which uses the
llama-server or vllm (SERVER=...) and k6 already installed, only to check the script's logic.

A Kaggle script is a single file, so run-kaggle.sh fills in EMBEDDED with the settings and the
k6 scripts from load-tests/. That way Kaggle runs exactly the same k6 code as Phases 2 and 3.
"""
import hashlib
import json
import os
import re
import signal
import subprocess
import sys
import tarfile
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

EMBEDDED = None  # replaced by run-kaggle.sh

PORT = int(os.environ.get("PORT", "8099"))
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

# vLLM reads the original Hugging Face format. The revision is a git commit, which fixes the files.
VLLM_MODELS = {
    "fp16": ("Qwen/Qwen2.5-1.5B-Instruct", "989aa7980e4cf806f80c7fef2b1adb7bc71aa306"),
    "q8": ("Qwen/Qwen2.5-1.5B-Instruct-GPTQ-Int8", "a4d4d713148f198ad81770c44a6fb14426ce7479"),
    "q4": ("Qwen/Qwen2.5-1.5B-Instruct-AWQ", "3ecffa0ceb27851800f45519bab9c457a04405e1"),
}
# Quality check: ARC-Challenge test set, 1172 multiple-choice science questions.
ARC = (("https://huggingface.co/datasets/allenai/ai2_arc/resolve/210d026faf9955653af8916fad021475a3f00453/"
        "ARC-Challenge/test-00000-of-00001.parquet"),
       "62f03257e737aed263f55c6abf87c7bb0028a44a6bdd2a26eb1279eb42c1d1e9")
UV_VERSION = "0.11.28"  # installs the locked vLLM packages

# Both servers get the same limits: 64 requests at once, 512 tokens each (a request needs under 200).
MAX_USERS = 64
TOKENS_PER_USER = 512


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


def fetch_and_unpack(work: Path, name: str) -> None:
    url, sha256 = DOWNLOADS[name]
    archive = download(url, sha256, work / f"{name}.tar.gz")
    with tarfile.open(archive) as tar:
        tar.extractall(work / name, filter="data")
    archive.unlink()


def install_vllm(work: Path, requirements: str) -> None:
    """Install vLLM into its own environment, so Kaggle's own packages can't change the result."""
    log("Installing vLLM")
    (work / "requirements.txt").write_text(requirements)
    subprocess.run([sys.executable, "-m", "pip", "install", "-q", f"uv=={UV_VERSION}"], check=True)
    uv = [sys.executable, "-m", "uv"]
    subprocess.run([*uv, "venv", "-q", "--python", "3.12", str(work / "vllm")], check=True)
    subprocess.run([*uv, "pip", "install", "-q", "--python", str(work / "vllm/bin/python"),
                    "--torch-backend", "cu129", "--only-binary", ":all:",  # never compile
                    "-r", str(work / "requirements.txt")], check=True)


def setup_kaggle(work: Path, server: str, quant: str, requirements: str = "") -> tuple:
    """Download the server, k6 and the model. Returns (server binary, k6, model, env)."""
    env = dict(os.environ, CUDA_VISIBLE_DEVICES="0")  # Kaggle gives 2 T4s; results are per GPU
    # Download everything at once: setup time counts against the weekly GPU hours.
    with ThreadPoolExecutor() as pool:
        jobs = [pool.submit(fetch_and_unpack, work, "k6")]
        if server == "vllm":
            jobs.append(pool.submit(install_vllm, work, requirements))
            binary, model = work / "vllm/bin/vllm", VLLM_MODELS[quant][0]  # vLLM downloads the model
        else:
            filename, sha256 = GGUF[quant]
            model = work / filename
            jobs += [pool.submit(fetch_and_unpack, work, name) for name in ("llama", "cudart")]
            jobs.append(pool.submit(download, GGUF_REPO + filename, sha256, model))
        for job in jobs:
            job.result()  # re-raises any download error
    if server == "llamacpp":
        binary = find(work / "llama", "llama-server")
        lib_dirs = sorted({str(p.parent) for d in ("llama", "cudart") for p in (work / d).rglob("*.so*")})
        env["LD_LIBRARY_PATH"] = ":".join(lib_dirs + [os.environ.get("LD_LIBRARY_PATH", "")])
    return binary, find(work / "k6", "k6"), model, env


def server_args(server: str, quant: str, model, local: bool) -> list:
    if server == "llamacpp":
        return [
            "-m", str(model), "--host", "127.0.0.1", "--port", str(PORT),
            "-ngl", "99",                                  # put every layer on the GPU
            "--parallel", str(MAX_USERS),                  # one slot per user, so nothing queues
            "-c", str(MAX_USERS * TOKENS_PER_USER),        # shared by all slots
            "--metrics",
        ]
    args = [
        "serve", str(model), "--host", "127.0.0.1", "--port", str(PORT),
        "--dtype", "float16",                              # the T4 has no bfloat16
        "--max-num-seqs", str(MAX_USERS),
        "--max-model-len", str(TOKENS_PER_USER),
        "--no-enable-prefix-caching",                      # same as cache_prompt: false in chat.js
        "--generation-config", "vllm",                     # ignore the model's own sampling settings;
                                                           # llama.cpp doesn't read them either
    ]
    if not local:  # a local test may use a smaller model (MODEL=...)
        revision = VLLM_MODELS[quant][1]
        args += ["--revision", revision, "--tokenizer-revision", revision]
    return args


def ask(question: str, max_tokens: int) -> dict:
    body = {"messages": [{"role": "user", "content": question}], "max_tokens": max_tokens, "temperature": 0}
    request = urllib.request.Request(f"{URL}/v1/chat/completions", json.dumps(body).encode(),
                                     {"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=300) as response:
        reply = json.load(response)
    return {"prompt_tokens": reply["usage"]["prompt_tokens"],
            "answer": reply["choices"][0]["message"]["content"]}


def quality_check(work: Path, limit=None) -> dict:
    """Share of ARC-Challenge questions answered correctly: does a smaller model answer worse?"""
    import pyarrow.parquet  # already installed on Kaggle
    rows = pyarrow.parquet.read_table(download(*ARC, work / "arc.parquet")).to_pylist()[:limit]

    def answer(row: dict) -> dict:
        choices = "\n".join(f"{label}. {text}" for label, text in zip(row["choices"]["label"], row["choices"]["text"]))
        reply = ask(f"{row['question']}\n{choices}\nAnswer with only the letter of the correct choice.", 8)["answer"]
        match = re.search(r"\b([A-E1-5])\b", reply)
        return {"id": row["id"], "correct": row["answerKey"], "got": match.group(1) if match else None}

    with ThreadPoolExecutor(16) as pool:
        answers = list(pool.map(answer, rows))
    right = sum(a["got"] == a["correct"] for a in answers)
    return {"questions": len(answers), "right": right, "no_answer": sum(a["got"] is None for a in answers),
            "accuracy_pct": round(100 * right / len(answers), 1), "answers": answers}


def stop(server: subprocess.Popen) -> None:
    """Stop the server and its child processes (vLLM runs its engine in a separate one)."""
    server.terminate()
    try:
        server.wait(timeout=30)
    except subprocess.TimeoutExpired:
        os.killpg(server.pid, signal.SIGKILL)
        server.wait()


def gpu_memory_mib():
    """Memory used on GPU 0, or None on a machine without an NVIDIA GPU."""
    try:
        out = subprocess.run(["nvidia-smi", "--id=0", "--query-gpu=memory.used",
                              "--format=csv,noheader,nounits"], capture_output=True, text=True, check=True)
        return int(out.stdout.strip())
    except (FileNotFoundError, subprocess.CalledProcessError):
        return None


def wait_until_healthy(server: subprocess.Popen, timeout_s: int = 900) -> float:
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
        name = os.environ.get("SERVER", "llamacpp")
        config = {"server": name, "quant": "q4" if name == "llamacpp" else "fp16", "duration": os.environ.get("DURATION", "10s"),
                  "levels": [int(n) for n in os.environ.get("LEVELS", "1 4").split()]}
        out, tests = Path(os.environ["OUT"]), root / "load-tests"
        k6, env = "k6", dict(os.environ)
        if name == "vllm":
            server_bin, model = "vllm", os.environ.get("MODEL", VLLM_MODELS["fp16"][0])
        else:
            server_bin, model = "llama-server", root / "models" / GGUF["q4"][0]
    else:
        config = EMBEDDED["config"]
        out, work = Path("/kaggle/working"), Path("/tmp/bench")
        tests = work / "load-tests"
        for name, text in EMBEDDED["load_tests"].items():
            path = tests / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
        subprocess.run(["nvidia-smi"], check=True)  # fail early if the session has no GPU
        server_bin, k6, model, env = setup_kaggle(
            work, config["server"], config["quant"], EMBEDDED["vllm_requirements"])
    out.mkdir(parents=True, exist_ok=True)

    args = server_args(config["server"], config["quant"], model, local)
    command = [str(server_bin), *args]
    info = {**config, "command": " ".join([Path(server_bin).name, *(Path(a).name if a.startswith("/") else a
                                                                    for a in args)]), "local": local}
    if not local:
        gpu = subprocess.run(["nvidia-smi", "--id=0", "--query-gpu=name,driver_version,memory.total",
                              "--format=csv,noheader"], capture_output=True, text=True, check=True)
        info["gpu"] = gpu.stdout.strip()

    log(f"Starting {config['server']} {config['quant']}")
    with (out / "server.log").open("w") as server_log:
        server = subprocess.Popen(command, env=env, stdout=server_log, stderr=subprocess.STDOUT,
                                  start_new_session=True)  # own group, so stop() reaches children
        try:
            info["load_seconds"] = round(wait_until_healthy(server), 1)
            log(f"Server ready after {info['load_seconds']}s")

            info["sample"] = ask("What is the capital of France?", 32)  # is the text sane?
            log(f"Sample answer: {info['sample']}")

            def k6_run(vus: int, duration: str) -> str:
                result = subprocess.run(
                    [str(k6), "run", "-q", "-e", f"BASE_URL={URL}", "-e", f"VUS={vus}",
                     "-e", f"DURATION={duration}", str(tests / "steady.js")],
                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=False)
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

            log("Quality check: ARC-Challenge")  # last, so it can't affect the speed tests
            quality = quality_check(out if local else work, int(os.environ.get("QUESTIONS", "0")) or None)
            (out / "quality.json").write_text(json.dumps(quality) + "\n")
            log(f"Right: {quality['right']}/{quality['questions']} ({quality['accuracy_pct']}%), "
                f"no answer: {quality['no_answer']}")
        finally:
            stop(server)
            (out / "run-info.json").write_text(json.dumps(info, indent=2) + "\n")
    log("Done")


if __name__ == "__main__":
    main()
