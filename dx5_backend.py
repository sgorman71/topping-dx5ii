"""Small DX5 II adapter for the menu-bar prototype.

The protocol implementation is kept in the vendored, hardware-confirmed
``toppingctl`` checkout.  This file only exposes the controls the UI needs.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
LOCAL_UPSTREAM = Path(__file__).resolve().parent / "toppingctl_upstream"
UPSTREAM = LOCAL_UPSTREAM if LOCAL_UPSTREAM.exists() else ROOT / "work" / "toppingctl-upstream"
if str(UPSTREAM) not in sys.path:
    sys.path.insert(0, str(UPSTREAM))


def _install_hidapi_compat() -> None:
    """Bridge hidapi's lowercase class to the upstream tool's API."""
    import hid

    if hasattr(hid, "Device") or not hasattr(hid, "device"):
        return

    class Device:
        def __init__(self, vid=None, pid=None, path=None):
            self._device = hid.device()
            if path is not None:
                self._device.open_path(path)
            else:
                self._device.open(vid, pid)

        def __getattr__(self, name):
            return getattr(self._device, name)

    hid.Device = Device

class DX5Backend:
    def __init__(self, mock: bool = False):
        self.mock = mock
        self.mock_volume = -32.0
        self.mock_muted = False
        self.volume_step = 0.5
        self.devstate = None
        self.toppingctl = None
        if not mock:
            _install_hidapi_compat()
            import devstate  # noqa: PLC0415
            import toppingctl  # noqa: PLC0415

            self.devstate = devstate
            self.toppingctl = toppingctl

    @property
    def software_mute_path(self) -> Path:
        return Path.home() / "Library" / "Application Support" / "Topping DX5 II Menu Bar" / "mute-state.json"

    def _software_mute_volume(self) -> float | None:
        try:
            return float(json.loads(self.software_mute_path.read_text())["volume"])
        except (FileNotFoundError, KeyError, TypeError, ValueError, json.JSONDecodeError):
            return None

    def _save_software_mute_volume(self, volume: float) -> None:
        path = self.software_mute_path
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps({"volume": volume}))

    def _clear_software_mute(self) -> None:
        try:
            self.software_mute_path.unlink()
        except FileNotFoundError:
            pass

    def read(self, *, required_fields=()) -> tuple[float, bool]:
        if self.mock:
            return self.mock_volume, self.mock_muted

        record = self.devstate.read_settings("dx5ii", required_fields=required_fields)
        step = 1.0 if record.get(32) == 1 else 0.5
        self.volume_step = step
        # Field 9 is the device's non-negative attenuation count.
        volume = -float(record[9]) * step
        return volume, bool(record.get(10, 0)) or volume <= -99.0

    def _write_volume(self, db: float, step: float | None = None) -> float:
        step = step or self.volume_step
        steps = int(round(-db / step))
        actual = -steps * step
        device = self.toppingctl.Device(key="dx5ii")
        try:
            device.send(
                self.toppingctl.frame(
                    self.toppingctl.REG_CTRL, self.toppingctl.SUB_VOLUME, steps
                ),
                "menu-bar volume",
            )
            device.commit()
        finally:
            device.close()
        return actual

    def set_volume(self, db: float) -> tuple[float, bool]:
        db = max(-99.0, min(0.0, float(db)))
        if self.mock:
            self.mock_volume = round(db * 2) / 2
            self.mock_muted = False
            return self.read()

        # Confirm the device's current step size before quantizing the request.
        # DX5 II units can be configured for different increments; assuming
        # 0.5 dB made the UI report values the hardware had rounded differently.
        record = self.devstate.read_settings("dx5ii", secs=0.6)
        self.volume_step = 1.0 if record.get(32) == 1 else 0.5
        actual = self._write_volume(db)
        return actual, actual <= -99.0

    def step_volume(
        self, *directions: str, db_per_tap: float | None = None
    ) -> tuple[float, bool]:
        if not 1 <= len(directions) <= 4 or any(
            direction not in ("up", "down") for direction in directions
        ):
            raise ValueError("expected one to four volume steps, each up or down")

        if db_per_tap is not None and db_per_tap not in (0.5, 1, 2, 3, 4, 5):
            raise ValueError("unsupported dB per tap")
        if db_per_tap and db_per_tap > 1 and "up" in directions and len(directions) > 1:
            raise ValueError("a larger upward step must be sent on its own")

        # A relative write needs a fresh volume, mute state, and step size.
        volume, muted = self.read(required_fields=(9, 10, 32))
        if not -99.0 <= volume <= 0.0:
            raise ValueError(f"unexpected DX5 II volume: {volume}")
        if muted:
            return volume, muted

        step = max(db_per_tap or self.volume_step, self.volume_step)
        target = volume
        for direction in directions:
            delta = step if direction == "up" else -step
            target = max(-99.0, min(0.0, target + delta))
            if target <= -99.0:
                # A later step must respect the same mute as a separate keypress.
                break
        if target == volume:
            return volume, muted
        if self.mock:
            self.mock_volume = target
            self.mock_muted = target <= -99.0
            return self.read()

        actual = self._write_volume(target)
        return actual, actual <= -99.0

    def set_mute(self, muted: bool, current_db: float | None = None) -> tuple[float, bool]:
        """Use fixed, predictable levels for mute and unmute."""
        if self.mock:
            self.mock_muted = bool(muted)
            return self.read()

        record = self.devstate.read_settings("dx5ii", secs=0.6)
        self.volume_step = 1.0 if record.get(32) == 1 else 0.5
        actual = self._write_volume(-99.0 if muted else -55.0)
        return actual, muted

