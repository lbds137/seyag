"""long-job-chain-guard check: refuse `long-job run N -- a && b` chains (TASK-438 cohort 3).

The verdict core lives in hooks/lib/long_job_chain.py; bin/long-job-chain-check
shares it. The observable shape is the old --hook mode's: exit 2 with the
config wiring stderr followed by the refusing lines, silent exit 0 otherwise.
"""

import json

import long_job_chain


def check(payload_text):
    try:
        data = json.loads(payload_text)
    except Exception:
        return (0, "", "")
    if not isinstance(data, dict):
        return (0, "", "")
    tool_input = data.get("tool_input")
    if not isinstance(tool_input, dict):
        return (0, "", "")
    cmd = tool_input.get("command")
    if not isinstance(cmd, str):
        return (0, "", "")
    refusals = [m for level, m in long_job_chain.check(cmd) if level == "refuse"]
    if not refusals:
        return (0, "", "")
    return (2, "", long_job_chain.config_stderr() + "\n".join(refusals) + "\n")
