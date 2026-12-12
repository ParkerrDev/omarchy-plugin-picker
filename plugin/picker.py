"""Line-delimited picker queries. Only an explicit click starts a separate worker."""

import json
import os
import subprocess
import sys
import threading
from concurrent.futures import ThreadPoolExecutor

import catalog
import manage

output_lock = threading.Lock()


def send(**fields):
    try:
        with output_lock:
            print(json.dumps(fields, ensure_ascii=False), flush=True)
    except BrokenPipeError:
        # The desktop reload destroys the originating overlay.
        os.dup2(os.open(os.devnull, os.O_WRONLY), 1)


def notify(title, key):
    try:
        subprocess.run(["notify-send", "-a", "Plugins", title, key], timeout=4)
    except (OSError, subprocess.TimeoutExpired):
        pass


def worker(key, repo, revision):
    if not catalog.identifier(key):
        return
    try:
        manage.apply("install", key, repo, revision, lambda step: send(stage=step))
        send(done=True)
        notify("Plugin enabled · Desktop reloaded", key)
    except Exception as error:
        send(error=catalog.clean(str(error), 300))
        notify("Check plugin installation", key)


def thumbnail(path):
    send(preview=path, url=catalog.preview(path))


def serve():
    index = None
    pool = ThreadPoolExecutor(max_workers=4)
    pending = {}
    for line in sys.stdin:
        try:
            req = json.loads(line)
            if "images" in req:
                # Only keep work queued for the current viewport. In-flight
                # results are keyed by marketplace path, independent of search.
                wanted = dict.fromkeys(req["images"][:16])
                for path, task in list(pending.items()):
                    if task.done() or (path not in wanted and task.cancel()):
                        del pending[path]
                for path in wanted:
                    if path not in pending:
                        pending[path] = pool.submit(thumbnail, path)
                continue
            if req.get("install"):
                # A shell reload cannot interrupt the transaction or its verification.
                proc = subprocess.Popen(
                    [
                        sys.executable,
                        "-B",
                        __file__,
                        "worker",
                        req["install"],
                        req["repo"],
                        req["revision"],
                    ],
                    stdin=subprocess.DEVNULL,
                    start_new_session=True,
                )
                if proc.wait() != 0:
                    send(error="Installation stopped. Check installed plugins.")
                index = None
                continue
            if not index or req.get("refresh"):
                rows, stale = catalog.load(req.get("refresh", False))
                index = catalog.Search(rows, manage.inventory())
            page = index.page(req["query"], req["mode"], req["offset"])
            page["rows"] = [
                dict(row, art=catalog.preview(row["preview"], cached_only=True))
                for row in page["rows"]
            ]
            send(serial=req["serial"], stale=stale, **page)
        except Exception as error:
            send(error=catalog.clean(str(error), 300))

    pool.shutdown(wait=False, cancel_futures=True)


if __name__ == "__main__":
    if sys.argv[1] == "worker":
        worker(*sys.argv[2:])
    elif sys.argv[1] == "menu":
        serve()
