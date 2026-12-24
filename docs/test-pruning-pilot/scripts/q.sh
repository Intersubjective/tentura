#!/usr/bin/env bash
# low priority, alloy slice, no credentials in the environment
exec systemd-run --user --scope -q --slice=alloy.slice nice -n 19 \
 env -i HOME="$HOME" USER="$USER" LANG=C.UTF-8 PATH="$PATH" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" \
 DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-}" TENTURA_TEST_LANE="${TENTURA_TEST_LANE-cpu}" "$@"
