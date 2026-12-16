#!/usr/bin/env python3
"""Runs the real NOCTIS bridge's phone side (the same as `noctis_bridge.py --app-test`) against a relay of your choice,
and prints the link code. Needs the bridge's folder in NOCTIS_BRIDGE_DIR and the relay's address in NOCTIS_RELAY
(for example http://127.0.0.1:8099/). Nothing else of the bridge runs: no board, no Google, no voice service.
"""
import os
import sys
import tempfile
import time

sys.path.insert(0, os.environ["NOCTIS_BRIDGE_DIR"])
os.environ.setdefault("NOCTIS_APP_STATE", os.path.join(tempfile.mkdtemp(), "app_state.json"))
import noctis_bridge as bridge  # noqa: E402

bridge.NTFY = os.environ["NOCTIS_RELAY"]
board = {"name": "app-test", "display_name": "Test NOCTIS", "user_id": "noctis-app-test", "agent_id": 0}
bridge.start_app([board], None)
print("CODE", bridge.new_code(board), flush=True)
while True:
    time.sleep(3600)
