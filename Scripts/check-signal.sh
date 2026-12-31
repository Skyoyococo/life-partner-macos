#!/bin/bash
# Test the actual event helper with a disposable home, never a real client's configuration.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
helper="$PWD/.build/PartnerSignalCheck"
if [[ $# == 1 ]]; then
    helper="$1"
else
    xcrun swiftc -O -parse-as-library -target "$(uname -m)-apple-macosx14.0" \
        Sources/BuddyCore/Duty.swift Sources/BuddyCore/Quota.swift Scripts/PartnerSignal.swift -o "$helper"
fi
/usr/bin/python3 - "$helper" <<'PYCHECK'
from pathlib import Path
import json, os, select, subprocess, sys, tempfile, time, uuid
with tempfile.TemporaryDirectory() as home:
    folder = Path(home) / "Library/Application Support/WKbuddy"
    folder.mkdir(mode=0o700, parents=True)
    channel = folder / "duty-v1.fifo"
    os.mkfifo(channel, 0o600)
    pipe = os.open(channel, os.O_RDWR | os.O_NONBLOCK)
    env = dict(os.environ, HOME=home, CFFIXED_USER_HOME=home)
    def send(args, payload):
        result = subprocess.run([sys.argv[1]]+args, input=payload, capture_output=True,
                                env=env, check=True, timeout=3)
        assert not result.stdout and not result.stderr
    def pulse():
        assert select.select([pipe], [], [], 1)[0], "no event"
        return json.loads(os.read(pipe, 4096))
    for agent in ["codex", "claude"]:
        token = str(uuid.uuid4())
        for event, phase in [("UserPromptSubmit", "thinking"), ("PreToolUse", "working"),
                             ("PermissionRequest", "waiting"), ("Stop", "complete")]:
            send([agent], json.dumps(dict(hook_event_name=event, session_id=token, prompt="PRIVATE",
                                          tool_input="PRIVATE", cwd="/private/example")).encode())
            assert pulse() == dict(agent=agent, session=token, phase=phase)
    send(["build", "compile", "failed"], b"")
    assert pulse() == dict(agent="build", session="compile", phase="failed")
    send(["codex"], b"{}")
    send(["build", "/private/path", "failed"], b"")
    assert not select.select([pipe], [], [], 0.1)[0], "unexpected event"
    os.close(pipe)
    send(["build", "compile", "failed"], b"")
    channel.unlink()
    send(["claude"], b"{}")
    quota = folder / "quota-claude-v1.fifo"
    os.mkfifo(quota, 0o600)
    sample = dict(five_hour=dict(used_percentage=31,resets_at=1800000000),
                  seven_day=dict(used_percentage=20,resets_at=1810000000))
    data = json.dumps(dict(rate_limits=sample, prompt="PRIVATE", cwd="/private/example",
                           session_id="PRIVATE", context_window={"extra":91})).encode()
    send(["quota"],data)
    pipe = os.open(quota, os.O_RDWR | os.O_NONBLOCK)
    result = subprocess.run([sys.argv[1],"quota"],input=data,capture_output=True,env=env,check=True,timeout=3)
    assert not result.stderr and result.stdout.decode().strip()=="Claude · 剩余 5h 69% · 7d 80%"
    assert pulse() == sample
    send(["quota"], b'{"rate_limits":{}}')
    send(["quota"], b'{"prompt":"PRIVATE"}')
    assert not select.select([pipe], [], [], 0.1)[0], "unexpected quota"
    os.close(pipe)
    quota.unlink()
    send(["quota"],data)
print("PASS PartnerSignal · Claude status line, quota-only fields, inactive channel")
print("PASS PartnerSignal · isolated FIFO, phases, field filtering, offline exit")
PYCHECK
