"""Stream-json peer; never calls a provider or executes model tools."""
import json
import os
from pathlib import Path
import sys
import time
import uuid

args = sys.argv[1:]
lane = os.environ["STRIDER_LANE"]
session_id = next(a.split("=", 1)[1] for a in args if a.startswith(("--session-id=", "--resume=")))
directory = Path(os.environ["CLAUDE_CONFIG_DIR"]) / "projects" / "".join(c if c.isalnum() else "-" for c in str(Path.cwd()))
directory.mkdir(parents=True, exist_ok=True)
session_file = directory / (session_id + ".jsonl")
persist = "--no-session-persistence" not in args
model = args[args.index("--model") + 1] if "--model" in args else "default"
parent = None
if session_file.exists():
    parent = json.loads(session_file.read_text().splitlines()[-1])["uuid"]
with Path("launches-" + lane).open("a") as log:
    log.write(json.dumps(args) + "\n")


def emit(**packet):
    print(json.dumps(packet), flush=True)


def event(**packet):
    emit(session_id=session_id, **packet)


def save(kind, content):
    global parent
    row = dict(type=kind, uuid=str(uuid.uuid4()), parentUuid=parent, sessionId=session_id,
               cwd=str(Path.cwd()), message=dict(role=kind, content=content))
    parent = row["uuid"]
    if persist:
        with session_file.open("a") as f:
            f.write(json.dumps(row) + "\n")
    return row


def assistant(content, **extra):
    row = save("assistant", content)
    event(type="assistant", message=row["message"], **extra)


def result(text="", **extra):
    event(type="result", subtype="success", is_error=False, result=text, **extra)


for line in sys.stdin:
    packet = json.loads(line)
    with Path("wire-" + lane).open("a") as log:
        log.write(json.dumps(packet) + "\n")
    if packet["type"] == "control_request":
        request = packet["request"]
        kind = request["subtype"]
        data = {}
        if kind == "initialize":
            if Path("delay-initialize").exists():
                time.sleep(0.3)
            if Path("reject-initialize").exists():
                emit(type="control_response", response=dict(subtype="error", request_id=packet["request_id"], error="Fixture refused startup"))
                continue
            data = dict(models=[dict(value=v, displayName=v, supportedEffortLevels=["low", "medium", "high"])
                                for v in ("default", "fixture-2")])
        elif kind == "set_model":
            model = request["model"]
        emit(type="control_response", response=dict(subtype="success", request_id=packet["request_id"], response=data))
        if kind == "interrupt":
            result()
        continue
    if packet["type"] != "user":
        continue
    content = packet["message"]["content"]
    save("user", content)
    text = content if isinstance(content, str) else next((p["text"] for p in reversed(content) if "text" in p), "")
    event(type="system", subtype="init", model=model)
    if text.startswith("/compact"):
        result()
        continue
    if "CRASH" in text:
        sys.exit(2)
    if text == "WAIT_AFTER_BACKGROUND":
        event(type="system", subtype="task_notification", task_id="background-1", status="completed")
        assistant([dict(type="text", text="Waiting after the old background task completed")])
        continue
    if "WAIT" in text:
        continue
    if "RESULT_ERROR" in text:
        event(type="result", subtype="error_during_execution", is_error=True, result="", errors=["Fixture result failure"])
        continue
    if "ERROR" in text:
        assistant([dict(type="text", text="Fixture provider rejected the request")], isApiErrorMessage=True)
        event(type="result", subtype="error_during_execution", is_error=True, errors=["Fixture error"])
        continue
    if "THINK" in text:
        event(type="stream_event", event=dict(type="content_block_delta", index=0,
              delta=dict(type="thinking_delta", thinking="Inspecting fixture")))
        assistant([dict(type="thinking", thinking="Inspecting fixture")])
    if "TOOLS" in text:
        assistant([dict(type="tool_use", id="read-1", name="Read", input=dict(file_path="sample.py"))])
        output = [dict(type="tool_result", tool_use_id="read-1", content="x = 3")]
        save("user", output)
        event(type="user", message=dict(role="user", content=output))
    if "--json-schema" in args:
        stop = dict(path=str(Path.cwd() / "sample.py"), startLine=1, endLine=1, firstLineText="x = 3",
                    title="Fixture", why="Test", summary="A line", explanation="Assigns x.", annotations=[])
        result(structured_output=dict(scope="free", base=None, stops=[stop]))
        continue
    reply = f"{Path.cwd()}/sample.py:1:1,1,Assignment" if lane == "flow" else "reply from " + lane
    event(type="stream_event", event=dict(type="content_block_delta", index=0, delta=dict(type="text_delta", text=reply)))
    assistant([dict(type="text", text=reply)])
    if "BACKGROUND" in text:
        event(type="system", subtype="task_started", task_id="background-1")
        while Path("hold-background-result").exists():
            time.sleep(0.01)
        # A preview server can stay alive indefinitely after the turn's result.
    result(reply)
