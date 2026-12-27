#!/usr/bin/env python3
"""Phase 6: does splitting one GPU between several model servers cost speed, and does MPS help?

  exclusive    1 server with the whole GPU (control)
  timeslicing  N servers; the GPU switches between them, one at a time (the CUDA default)
  mps          N servers; NVIDIA MPS lets them run on the GPU at the same moment

The total number of users and request slots is the same in every mode. Only the sharing differs.
Runs on Kaggle (sent there by scripts/run-kaggle-sharing.sh) or locally with --local, which has no
MPS and only checks the script's logic. Setup and server settings come from gpu-bench.py.
"""
import importlib.util
import json
import os
import subprocess
import sys
import time
from pathlib import Path

EMBEDDED = None  # replaced by run-kaggle-sharing.sh

TOTAL_SLOTS = 64  # as in Phase 4, divided between the servers
FIRST_PORT = 8101


def load_bench(path: Path):
    """Import gpu-bench.py (the "-" in the filename rules out a normal import)."""
    spec = importlib.util.spec_from_file_location("gpu_bench", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def mps_control(command: str, env: dict) -> str:
    result = subprocess.run(["nvidia-cuda-mps-control"], input=command + "\n", env=env,
                            capture_output=True, text=True, timeout=60, check=False)
    if result.returncode != 0:
        raise SystemExit(f"MPS command '{command}' failed: {result.stdout}{result.stderr}")
    return result.stdout.strip()


def start_mps(env: dict, servers: int, work: Path) -> dict:
    """Start the MPS daemon with the limits the Kubernetes device plugin sets: an equal share each."""
    pipe, logs = work / "mps-pipe", work / "mps-log"
    pipe.mkdir(parents=True, exist_ok=True)
    logs.mkdir(parents=True, exist_ok=True)
    env = {**env, "CUDA_MPS_PIPE_DIRECTORY": str(pipe), "CUDA_MPS_LOG_DIRECTORY": str(logs)}
    try:
        subprocess.run(["nvidia-cuda-mps-control", "-d"], env=env, check=True, timeout=60)
    except (FileNotFoundError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"MPS is not available on this machine: {error}")
    total = int(subprocess.run(["nvidia-smi", "--id=0", "--query-gpu=memory.total",
                                "--format=csv,noheader,nounits"],
                               capture_output=True, text=True, check=True).stdout)
    mps_control(f"set_default_device_pinned_mem_limit 0 {total // servers}M", env)
    mps_control(f"set_default_active_thread_percentage {100 // servers}", env)
    return env


def check_mps_clients(env: dict, expected: int) -> None:
    """Prove that every server uses MPS. Without this, a failed setup would look like time-slicing."""
    clients = set()
    for server_pid in mps_control("get_server_list", env).split():
        clients |= set(mps_control(f"get_client_list {server_pid}", env).split())
    if len(clients) < expected:
        raise SystemExit(f"Only {len(clients)} of {expected} servers are connected to MPS")


def run_level(k6: str, script: Path, urls: list, users: int, duration: str) -> list:
    """Load every server at the same time with an equal share of the users. Returns k6 outputs."""
    runs = [subprocess.Popen([str(k6), "run", "-q", "-e", f"BASE_URL={url}", "-e", f"VUS={users // len(urls)}",
                              "-e", f"DURATION={duration}", str(script)],
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True) for url in urls]
    outputs = [run.communicate()[0] for run in runs]
    for run, output in zip(runs, outputs):
        if run.returncode != 0:
            raise SystemExit(f"k6 failed:\n{output}")
    return outputs


def main() -> None:
    local = "--local" in sys.argv
    if local:
        root = Path(__file__).resolve().parent.parent
        bench = load_bench(root / "benchmarks/gpu-bench.py")
        config = {"mode": os.environ.get("MODE", "timeslicing"), "servers": int(os.environ.get("SERVERS", "2")),
                  "quant": "q4", "duration": os.environ.get("DURATION", "5s"),
                  "levels": [int(n) for n in os.environ.get("LEVELS", "2").split()]}
        out = work = Path(os.environ["OUT"])
        tests, env = root / "load-tests", dict(os.environ)
        binary, k6, model = "llama-server", "k6", root / "models" / bench.GGUF["q4"][0]
    else:
        config = EMBEDDED["config"]
        out, work = Path("/kaggle/working"), Path("/tmp/bench")
        tests = work / "load-tests"
        for name, text in EMBEDDED["files"].items():
            path = work / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
        bench = load_bench(work / "gpu-bench.py")
        subprocess.run(["nvidia-smi"], check=True)  # fail early if the session has no GPU
        binary, k6, model, env = bench.setup_kaggle(work, "llamacpp", config["quant"])
    out.mkdir(parents=True, exist_ok=True)

    count = 1 if config["mode"] == "exclusive" else config["servers"]
    if any(users % count for users in config["levels"]):
        raise SystemExit(f"Every user count must be divisible by {count} servers")
    config["servers"] = count
    bench.MAX_USERS = TOTAL_SLOTS // count
    urls = [f"http://127.0.0.1:{FIRST_PORT + i}" for i in range(count)]
    info = {**config, "server": "llamacpp", "slots_per_server": bench.MAX_USERS, "local": local}

    mps_env, servers, logs = None, [], []
    try:
        if config["mode"] == "mps":
            env = mps_env = start_mps(env, count, work)
        bench.log(f"Starting {count} server(s), mode: {config['mode']}")
        start = time.time()
        for i in range(count):
            bench.PORT = FIRST_PORT + i
            args = bench.server_args("llamacpp", config["quant"], model, local)
            logs.append((out / f"server-{i}.log").open("w"))
            servers.append(subprocess.Popen([str(binary), *args], env=env, stdout=logs[i],
                                            stderr=subprocess.STDOUT, start_new_session=True))
        for server, url in zip(servers, urls):
            bench.URL = url
            bench.wait_until_healthy(server)
            sample = bench.ask("What is the capital of France?", 32)["answer"]  # is the text sane?
            bench.log(f"{url} answered: {sample}")
        info["all_ready_seconds"] = round(time.time() - start, 1)
        if mps_env:
            check_mps_clients(mps_env, count)

        bench.log("Warm-up (not recorded)")
        run_level(k6, tests / "steady.js", urls, count, "2s" if local else "10s")
        info["gpu_memory_mib"] = {}
        for users in config["levels"]:
            bench.log(f"{users} users in total for {config['duration']}")
            for i, text in enumerate(run_level(k6, tests / "steady.js", urls, users, config["duration"])):
                (out / f"steady-{users}vu-s{i}.txt").write_text(text)
            info["gpu_memory_mib"][str(users)] = bench.gpu_memory_mib()
            if any(server.poll() is not None for server in servers):
                raise SystemExit("A server stopped during the test, see server-*.log")
    finally:
        for server in servers:
            bench.stop(server)
        for log_file in logs:
            log_file.close()
        if mps_env:
            subprocess.run(["nvidia-cuda-mps-control"], input="quit\n", env=mps_env, text=True, timeout=60,
                           check=False)
        (out / "run-info.json").write_text(json.dumps(info, indent=2) + "\n")
    bench.log("Done")


if __name__ == "__main__":
    main()
