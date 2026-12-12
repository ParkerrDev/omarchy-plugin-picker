"""Line-delimited picker queries. Only an explicit click starts a separate worker."""

import json
import os
import subprocess
import sys

import catalog
import manage


def send(**fields):
    try:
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


def serve():
    index = None
    for line in sys.stdin:
        try:
            req = json.loads(line)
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
            send(
                serial=req["serial"],
                stale=stale,
                **index.page(req["query"], req["mode"], req["offset"]),
            )
        except Exception as error:
            send(error=catalog.clean(str(error), 300))


if __name__ == "__main__":
    if sys.argv[1] == "worker":
        worker(*sys.argv[2:])
    elif sys.argv[1] == "preview":
        try:
            send(path=sys.argv[2], url=catalog.preview(sys.argv[2]))
        except (OSError, ValueError, subprocess.TimeoutExpired):
            pass
    elif sys.argv[1] == "menu":
        serve()
