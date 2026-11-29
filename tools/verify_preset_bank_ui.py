#!/usr/bin/env python3
"""Exercise preset learning and overwrite confirmation with the isolated in-memory BCR2000."""

import json
import os
from pathlib import Path

from mcp_smoke import Client
from native_ui import NativeUI


def main():
    if os.environ.get("BCR_CONNECTION_FIXTURE") != "1":
        raise RuntimeError("Run through mcp_integration.py --connection-fixture")

    ui = NativeUI(os.environ["BCR_INTEGRATION_APP_PID"])
    client = Client(os.environ["BCR_MCP_URL"], os.environ["BCR_MCP_TOKEN"])
    directory = Path(os.environ["BCR_INTEGRATION_DIRECTORY"])
    target = directory / "preset-slots/slot-2.json"

    def writes():
        state = json.loads((directory / "connection-fixture.json").read_text())
        assert state["fixture"] is True
        return state["presetWrites"]

    def press(identifier):
        ui.wait(lambda: ui.enabled(identifier), f"{identifier} did not become available")
        ui.press(identifier)

    press("connection.decline")
    press("preset.bank.open")
    press("preset.bank.slot.1")
    press("preset.bank.learn")
    ui.wait(lambda: ui.enabled("preset.bank.export"), "P1 was not learned")
    assert writes() == 0
    press("preset.bank.slot.2")
    press("preset.bank.copy")
    press("preset.bank.cancel")
    assert writes() == 0 and not target.exists()
    press("preset.bank.copy")
    press("preset.bank.confirm")
    ui.wait(lambda: client.call("get_status")["source"] == "hardware", "P2 activation failed", timeout=55)
    ui.wait(lambda: not ui.exists("preset.bank.slot.2"), "Preset Manager did not close after activation")
    assert target.is_file() and (directory / "preset-slots/slot-1.json").is_file()
    assert writes() == 4  # Recall destination, load its working copy, store, recall.
    assert json.loads((directory / "connection-fixture.json").read_text())["activeSlot"] == 2
    print("Passed P1 learning, cancel without writing, and verified P2 activation.")


if __name__ == "__main__":
    main()
