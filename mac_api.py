"""Local Mac integrations used only by converted Python clients."""
import atexit
import os
import signal
import subprocess
import sys
import threading
from pathlib import Path


def finder_arguments(path):
    folder = Path(os.fspath(path)).resolve(strict=True)
    if not folder.is_dir() or folder.suffix.lower() in (".app", ".pkg", ".workflow"):
        raise NotADirectoryError("只允许在访达中打开普通文件夹")
    return ["/usr/bin/open", "-a", "Finder", "--", str(folder)]


def open_folder(path):
    subprocess.run(finder_arguments(path), check=True)


def copy(text, *, pasteboard=None):
    try:
        from AppKit import NSPasteboard, NSPasteboardTypeString
    except ImportError:
        if pasteboard is not None:
            raise
        subprocess.run(["/usr/bin/pbcopy"], input=str(text).encode("utf-8"), check=True)
        return
    board = pasteboard if pasteboard is not None else NSPasteboard.generalPasteboard()
    board.clearContents()
    if not board.setString_forType_(str(text), NSPasteboardTypeString):
        raise OSError("Mac 剪贴板写入失败")


def check_for_updates():
    # Send only an update request. The Mac app owns the feed, key, and opt-in.
    event = os.environ.get("WINBRIDGE_UPDATE_EVENT")
    if event:
        from Foundation import NSDistributedNotificationCenter
        NSDistributedNotificationCenter.defaultCenter().postNotificationName_object_userInfo_deliverImmediately_(
            event, None, None, True)


class _Task:
    """One foreground-session job. Never look up a process by name or by external PID."""
    def __init__(self):
        self.lock = threading.RLock()
        self.schedule = self.child = self.name = None

    def start(self):
        if self.child is None or self.child.poll() is not None:
            self.child = subprocess.Popen([sys.executable, self.worker], stdin=subprocess.DEVNULL,
                                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def stop(self):
        if self.child is not None and self.child.poll() is None:
            self.child.terminate()
            try:
                self.child.wait(3)
            except subprocess.TimeoutExpired:
                self.child.kill()
                self.child.wait()
        self.child = None

    def clear(self):
        with self.lock:
            if self.schedule is not None:
                self.schedule.invalidate()
            self.schedule = self.name = None
            self.stop()

    def handle(self, action, name, worker, seconds, force):
        from Foundation import NSBackgroundActivityScheduler, NSBackgroundActivityResultFinished
        with self.lock:
            if action == "create":
                if self.name and (self.name != name or not force):
                    return 1, "Task already exists"
                self.clear()
                scheduler = NSBackgroundActivityScheduler.alloc().initWithIdentifier_("local.winbridge.job." + str(os.getpid()))
                scheduler.setInterval_(seconds)
                scheduler.setRepeats_(True)

                def perform(done):
                    try:
                        with self.lock:
                            if self.schedule is scheduler:
                                self.start()
                    finally:
                        done(NSBackgroundActivityResultFinished)

                self.worker = str(Path(os.environ["WINBRIDGE_ENTRY_DIR"]) / worker)
                scheduler.scheduleWithBlock_(perform)
                self.schedule, self.name = scheduler, name
            elif self.name != name:
                return 1, "No such task"
            elif action == "run":
                self.start()
            elif action == "end":
                self.stop()
            elif action == "delete":
                self.clear()
            elif action == "query":
                state = "Running" if self.child is not None and self.child.poll() is None else "Ready"
                return 0, name + " " + state
            else:
                return 1, "Unsupported operation"
            return 0, "SUCCESS"


_task = _Task()
atexit.register(_task.clear)


def scheduled(spec, *, check=False, capture_output=False, text=False, encoding=None):
    if threading.current_thread() is threading.main_thread() and signal.getsignal(signal.SIGTERM) == signal.SIG_DFL:
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    code, message = _task.handle(*spec)
    stdout = stderr = None
    if capture_output:
        formatted = message + "\n"
        value = formatted if text or encoding else formatted.encode("utf-8")
        empty = value[:0]
        stdout, stderr = (empty, value) if code else (value, empty)
    else:
        print(message, file=sys.stderr if code else sys.stdout)
    result = subprocess.CompletedProcess(spec, code, stdout, stderr)
    if check:
        result.check_returncode()
    return result
