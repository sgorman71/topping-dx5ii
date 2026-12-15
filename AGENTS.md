# Topping DX5 II

Read README.md for the macOS build and Python 3.12 HID dependencies. Keep the app name, hardware controls and third-party notices intact. Keep build output and credentials out of Git.

From the repository root, run `zsh -n build-native-app.sh` and `clang -fobjc-arc -fsyntax-only NativeMain.m`. With the documented build environment ready, run `PYTHONPATH=. .build-venv/bin/python tests/test-volume-keys.py`. The tests use a mock device. Hardware playback checks are separate.
