/// Helper executed by the local Python interpreter. It is SlideFlow code, not
/// deck code: it checks dependencies without importing them, waits for the
/// host's "go" (sent after the process is inside the Job Object), runs the
/// deck source with bounded stdout/stderr, captures matplotlib figures as PNG
/// and writes one JSON result file. The host validates that file strictly.
const pythonHostScript = r'''
import base64, io, json, os, sys, traceback

PROTOCOL = "lazec-python"
VERSION = 1


def write_result(path, payload):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as handle:
        json.dump(payload, handle, ensure_ascii=False)
    os.replace(tmp, path)


class Bounded(io.TextIOBase):
    def __init__(self, limit):
        self.parts = []
        self.size = 0
        self.limit = limit
        self.truncated = False

    def writable(self):
        return True

    def write(self, text):
        text = str(text)
        room = self.limit - self.size
        if room > 0:
            chunk = text[:room]
            self.parts.append(chunk)
            self.size += len(chunk)
        if len(text) > max(room, 0):
            self.truncated = True
        return len(text)

    def flush(self):
        pass

    def getvalue(self):
        return "".join(self.parts)


def check(result_path, options):
    import importlib.metadata as metadata
    packages = {}
    for name in options.get("dependencies", []):
        try:
            packages[name] = metadata.version(name)
        except metadata.PackageNotFoundError:
            packages[name] = None
    write_result(result_path, {
        "protocol": PROTOCOL, "version": VERSION, "kind": "check",
        "python": ".".join(str(part) for part in sys.version_info[:3]),
        "executable": sys.executable,
        "baseExecutable": getattr(sys, "_base_executable", sys.executable),
        "packages": packages,
    })


def capture_figures(limit, max_bytes):
    images, notes = [], []
    pyplot = sys.modules.get("matplotlib.pyplot")
    if pyplot is None:
        return images, notes
    for number in list(pyplot.get_fignums()):
        if len(images) >= limit:
            notes.append("Figuras além de %d foram omitidas." % limit)
            break
        buffer = io.BytesIO()
        pyplot.figure(number).savefig(buffer, format="png", dpi=100)
        data = buffer.getvalue()
        if len(data) > max_bytes:
            notes.append("Figura %d excede o limite de tamanho." % number)
            continue
        images.append(base64.b64encode(data).decode("ascii"))
    pyplot.close("all")
    return images, notes


def run(result_path, code_path, options):
    if sys.stdin.readline().strip() != "go":
        return
    with open(code_path, encoding="utf-8") as handle:
        source = handle.read()
    stdout = Bounded(options["maxStreamChars"])
    stderr = Bounded(options["maxStreamChars"])
    sys.stdout, sys.stderr = stdout, stderr
    sys.argv = ["main.py"]
    import warnings
    warnings.filterwarnings("ignore", message=".*non-interactive.*")
    status, error = "completed", None
    scope = {"__name__": "__main__", "__file__": "main.py", "__builtins__": __builtins__}
    try:
        exec(compile(source, "main.py", "exec"), scope)
    except SystemExit as exit_:
        if exit_.code not in (None, 0):
            status, error = "failed", "SystemExit: %s" % (exit_.code,)
    except BaseException as exc:
        status = "failed"
        trace = traceback.TracebackException.from_exception(exc)
        trace.stack = traceback.StackSummary.from_list(
            [frame for frame in trace.stack if frame.filename != __file__])
        error = "".join(trace.format())[-20000:]
    images, notes = [], []
    try:
        images, notes = capture_figures(options["maxImages"], options["maxImageBytes"])
    except BaseException as exc:
        notes.append("Falha ao exportar figuras: %s" % (exc,))
    for note in notes:
        stderr.write(note + "\n")
    sys.stdout, sys.stderr = sys.__stdout__, sys.__stderr__
    write_result(result_path, {
        "protocol": PROTOCOL, "version": VERSION, "kind": "run",
        "status": status, "error": error,
        "stdout": stdout.getvalue(), "stderr": stderr.getvalue(),
        "stdoutTruncated": stdout.truncated, "stderrTruncated": stderr.truncated,
        "images": images,
    })


def main():
    # Never import modules from the helper's own folder.
    if sys.path and os.path.abspath(sys.path[0] or ".") == os.path.dirname(os.path.abspath(__file__)):
        sys.path.pop(0)
    result_path, code_path, options = sys.argv[1], sys.argv[2], json.loads(sys.argv[3])
    for extra in options.get("extraSysPath", []):
        sys.path.insert(0, extra)
    if options.get("mode") == "check":
        check(result_path, options)
    else:
        run(result_path, code_path, options)


main()
''';
