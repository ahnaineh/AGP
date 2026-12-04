#!/usr/bin/env python3
"""Exercise all four desktop drivers with scripted CLI peers and real evidence.

Run with the Linux bundle built with -t tool/native_subscription_chat.dart.
The peers are placed first on PATH and never contact a model provider.
"""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time


def send(stream, message):
    stream.write(json.dumps(message) + "\n")
    stream.flush()


def mcp_evidence(helper, environment):
    proc = subprocess.Popen([helper], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            text=True, env={**os.environ, **environment})
    try:
        def request(number, method, params):
            send(proc.stdin, {"jsonrpc": "2.0", "id": number, "method": method, "params": params})
            for line in proc.stdout:
                response = json.loads(line)
                if response.get("id") == number:
                    return response["result"]
            raise RuntimeError("MCP transport closed before its response")

        request(1, "initialize", {"protocolVersion": "2025-11-25", "capabilities": {},
                                   "clientInfo": {"name": "fixture", "version": "1"}})
        send(proc.stdin, {"jsonrpc": "2.0", "method": "notifications/initialized"})
        names = {tool["name"] for tool in request(2, "tools/list", {})["tools"]}
        assert "agp_read_source" in names and "agp_note_add" not in names
        def read(number, source):
            result = request(number, "tools/call", {"name": "agp_read_source", "arguments": {"source_id": source}})
            return json.loads(result["content"][0]["text"])
        assert read(3, "fixture-other-source")["error"] == "not_found"
        return read(4, "synthetic-planning-transcript")
    finally:
        proc.stdin.close()
        proc.terminate()
        proc.wait(timeout=5)


def response(evidence):
    assert "Jon: I will book the telescope room by Tuesday." in evidence["text"]
    return json.dumps({"answer": "Jon will book the telescope room by Tuesday.", "citations": [evidence["cite"]]})


def check_scoped_task(task, name):
    for included in ['"id":"synthetic-planning"', "Observatory planning", "Mira", "Selected history marker"]:
        assert included in task, "The selected meeting metadata was missing"
    for excluded in ["fixture-other", "Other meeting", "2026-10-01", "UnrelatedSpeaker",
                     "Other history marker", "Mixed history marker", "Other summary marker"]:
        assert excluded not in task, "The task included metadata from an unrelated meeting"
    assert ("Selected summary marker" in task) == (name == "pi"), "Wrong continuation for this scope"


def acp():
    def emit(message):
        send(sys.stdout, {"jsonrpc": "2.0", **message})
    assert json.loads(sys.stdin.readline())["method"] == "initialize"
    emit({"id": 1, "result": {"protocolVersion": 1}})
    session = json.loads(sys.stdin.readline())
    server = session["params"]["mcpServers"][0]
    emit({"id": 2, "result": {"sessionId": "fixture"}})
    prompt = json.loads(sys.stdin.readline())
    assert prompt["method"] == "session/prompt"
    check_scoped_task(prompt["params"]["prompt"][0]["text"], "agy")
    for name in ["run_command", "mcp_duo_agp_read_source"]:
        emit({"id": "permission", "method": "session/request_permission",
              "params": {"sessionId": "fixture", "toolCall": {"name": name},
                         "options": [{"kind": "allow_once", "optionId": "yes"}]}})
        outcome = json.loads(sys.stdin.readline())["result"]["outcome"]
        assert outcome == ({"outcome": "selected", "optionId": "yes"} if name.startswith("mcp_duo_")
                           else {"outcome": "cancelled"})
    evidence = mcp_evidence(server["command"], {v["name"]: v["value"] for v in server["env"]})
    emit({"method": "session/update", "params": {"sessionId": "fixture", "update": {
        "sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": response(evidence)}}}})
    emit({"id": 3, "result": {"stopReason": "end_turn"}})


def peer(name):
    args = sys.argv[1:]
    if args == ["login", "status"]:
        print("Logged in using ChatGPT")
        return
    if args == ["auth", "status", "--json"]:
        print(json.dumps({"loggedIn": True, "authMethod": "claude.ai"}))
        return
    assert "OPENAI_API_KEY" not in os.environ and "ANTHROPIC_API_KEY" not in os.environ
    assert args[args.index("--model") + 1] == "fixture-selected-model", "Reconnect changed the selected model"
    if name == "agy":
        return acp()
    task = sys.stdin.read()
    check_scoped_task(task, name)
    if name == "codex":
        directory = Path(sys.argv[0]).parent
        scenario = (directory / "scenario").read_text()
        if scenario == "cancel":
            child = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)"])
            (directory / "started").write_text(f"{os.getpid()} {child.pid}")
            time.sleep(60)
            raise RuntimeError("Cancellation failed to stop the process")
        helper = next(json.loads(v.partition("=")[2]) for v in args if v.startswith("mcp_servers.duo.command="))
        text = (json.dumps({"answer": "fabricated", "citations": ["S999"]}) if scenario == "forged"
                else response(mcp_evidence(helper, {})))
        send(sys.stdout, {"type": "item.completed", "item": {"type": "agent_message", "text": text}})
        send(sys.stdout, {"type": "turn.completed", "usage": {"input_tokens": 5, "output_tokens": 12}})
    elif name == "claude":
        config = json.loads(args[args.index("--mcp-config") + 1])["mcpServers"]["duo"]
        env = {k: os.path.expandvars(v) for k, v in config["env"].items()}
        send(sys.stdout, {"type": "result", "subtype": "success",
                          "result": response(mcp_evidence(config["command"], env))})
    elif name == "pi":
        assert args[args.index("--provider") + 1] == "openai-codex"
        module = Path(args[args.index("-e") + 1]).as_uri()
        # Load the actual packaged extension, including its request-scoped bridge.
        code = """
          const tools = new Map();
          await (await import(process.argv[1])).default({registerTool(t){tools.set(t.name,t);}});
          const tool = tools.get('agp_read_source');
          async function read(source_id) {
            return JSON.parse((await tool.execute('call',{source_id})).content[0].text);
          }
          if ((await read('fixture-other-source')).error !== 'not_found') process.exit(2);
          console.log(JSON.stringify(await read('synthetic-planning-transcript')));
        """
        evidence = json.loads(subprocess.check_output(["node", "--input-type=module", "-e", code, module], text=True))
        send(sys.stdout, {"type": "message_end", "message": {"role": "assistant", "stopReason": "stop",
                            "content": [{"type": "text", "text": response(evidence)}]}})
        send(sys.stdout, {"type": "agent_end"})


def verify(binary):
    binary = Path(binary).resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="duo-scripted-peers-") as folder:
        for name in ["codex", "claude", "agy", "pi"]:
            script = Path(folder) / name
            shutil.copyfile(__file__, script)
            script.chmod(0o700)
        for provider, control in [("codex", ""), ("claudeCode", ""), ("antigravity", ""), ("pi", ""),
                                  ("codex", "forged"), ("codex", "cancel")]:
            (Path(folder) / "scenario").write_text(control)
            env = {**os.environ, "PATH": folder + os.pathsep + os.environ["PATH"],
                   "DUO_TEST_CONNECTION": provider, "DUO_TEST_CONTROL": control,
                   "DUO_TEST_STARTED": str(Path(folder) / "started"), "DUO_TEST_SCOPE_CONTROL": "1",
                   "DUO_TEST_HISTORY_CONTROL": "1", "DUO_TEST_RECONNECT_MODEL": "fixture-selected-model",
                   "OPENAI_API_KEY": "fixture-key-must-stay-outside-child",
                   "ANTHROPIC_API_KEY": "fixture-key-must-stay-outside-child"}
            result = subprocess.run(["xvfb-run", "-a", str(binary)], env=env, text=True,
                                    capture_output=True, timeout=90)
            for line in (result.stdout + result.stderr).splitlines():
                if line.startswith("DUO_TEST"):
                    print(line, flush=True)
            result.check_returncode()
            if control == "cancel":
                for pid in (Path(folder) / "started").read_text().split():
                    stat = Path("/proc") / pid / "stat"
                    assert not stat.exists() or stat.read_text().split()[2] == "Z", "agent descendant survived Stop"


if __name__ == "__main__":
    command = Path(sys.argv[0]).name
    if command in {"codex", "claude", "agy", "pi"}:
        peer(command)
    else:
        verify(sys.argv[1])
