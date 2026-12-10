# Web script tests

These check the JavaScript that DeviceLab injects into pages (emulation shim,
simulated location, error capture, metrics, network list) in a real browser.

    python3 extract.py   # pulls the scripts out of WebScripts.swift into build/
    node run.js          # needs Node and Playwright with Chromium
