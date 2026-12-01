"""Small app-server peer for the backend integration tests."""
import json
import os
from pathlib import Path
import sys

assert sys.argv[1:] == ["app-server", "--listen", "stdio://"]
lane = os.environ["STRIDER_LANE"]
thread = "thread-" + lane
turn = None
turns = []
serial = 0


def emit(**packet):
    print(json.dumps(packet), flush=True)


def notify(method, **params):
    emit(method=method, params=dict(threadId=thread, **params))


def complete(text):
    item = dict(type="agentMessage", id="response", text=text)
    notify("item/agentMessage/delta", turnId=turn, itemId=item["id"], delta=text)
    notify("item/completed", turnId=turn, item=item)
    turns.append(dict(id=turn, items=[dict(type="userMessage", content=p["input"]), item]))
    notify("turn/completed", turn=dict(id=turn, status="completed"))


for line in sys.stdin:
    msg = json.loads(line)
    method, p = msg.get("method"), msg.get("params", {})
    if "id" not in msg or not method:
        continue
    with Path("wire-" + lane).open("a") as log:
        log.write(json.dumps(msg) + "\n")

    def reply(**data):
        emit(id=msg["id"], result=data)

    if method == "initialize":
        reply(userAgent="fixture")
    elif method in ("thread/start", "thread/resume"):
        thread = p.get("threadId", thread)
        prev = [dict(type="agentMessage", text="restored conversation", id="old")]
        turns = [dict(id="saved", items=prev)] if method == "thread/resume" else []
        reply(thread=dict(id=thread, turns=turns), model=p.get("model", "test-model"),
              approvalPolicy="on-request", sandbox=dict(type="workspaceWrite"))
    elif method == "thread/read":
        reply(thread=dict(id=thread, turns=turns))
    elif method == "thread/inject_items":
        if Path("reject-import").exists():
            emit(id=msg["id"], error=dict(code=-32000, message="Fixture refused the import"))
        else:
            reply()
    elif method == "turn/start":
        serial += 1
        turn = f"{lane}-turn-{serial}"
        reply(turn=dict(id=turn))
        notify("turn/started", turn=dict(id=turn))
        text = "\n".join(item["text"] for item in p["input"] if item["type"] == "text")
        if "THINK" in text:
            notify("item/reasoning/summaryTextDelta", turnId=turn, itemId="thinking", summaryIndex=0, delta="Inspecting")
            notify("item/reasoning/summaryTextDelta", turnId=turn, itemId="thinking", summaryIndex=1, delta="Reading")
            continue
        if "WAIT" in text:
            continue
        if "CRASH" in text:
            sys.exit(2)
        if lane == "review" and "outputSchema" in p:
            stop = dict(path="sample.py", startLine=1, endLine=1, firstLineText="x = 3",
                        title="Fixture", why="Test", summary="A line", explanation="Assigns x.", annotations=[])
            complete(json.dumps(dict(scope="free", base=None, stops=[stop])))
        elif lane == "flow":
            complete(f"{Path.cwd()}/sample.py:1:1,1,Assignment")
        else:
            complete("reply from " + lane)
    elif method == "turn/interrupt":
        reply()
        notify("turn/completed", turn=dict(id=turn, status="interrupted"))
    elif method == "turn/steer":
        reply(turnId=turn)
        if p["input"][0].get("text") == "finish thinking":
            notify("item/completed", turnId=turn, item=dict(type="reasoning", id="thinking", summary=["Inspecting", "Reading"]))
            complete("reply from " + lane)
    elif method == "model/list":
        reply(data=[dict(id="fixture-2", model="fixture-2", defaultReasoningEffort="low",
                         supportedReasoningEfforts=[dict(reasoningEffort=v) for v in ("low", "medium", "high")])])
    elif method == "thread/list":
        reply(data=[dict(id="saved", name="Earlier chat")])
    else:
        emit(id=msg["id"], error=dict(code=-32601, message="Unexpected method " + method))
