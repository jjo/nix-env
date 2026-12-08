#!/bin/bash
set -euo pipefail

# Bootstrap home-manager on a fresh box, or switch on an already-initialized one.
#
# Chicken-and-egg: home.nix sets `programs.home-manager.enable = true`, so
# activation installs `home-manager` into the profile itself — which means a
# home-manager installed with `nix profile install` makes the first switch abort
# with "An existing package already provides the following file". The CLI never
# needs to be installed: `nix run` executes it straight from the store, leaving
# the profile empty for HM to fill. After the first switch the profile owns
# `home-manager-path` and hm-switch.sh works on its own.

case "$(uname -s)" in
  Darwin) key=jjo@mac ;;
  *)      key=jjo@linux ;;
esac

flake="${FLAKE:-$HOME/nix-env}"

# Determinate Nix multi-user installs don't set NIX_REMOTE in nix-daemon.sh →
# nix commands silently bypass the daemon and try to write /nix/store/*.lock as
# the client uid (no group access to /nix/store, which is root:nixbld 1775) →
# EACCES. Only set it when a daemon socket is present (multi-user install);
# single-user installs (e.g. o.jjo.us.to: /nix/store = jjo:jjo 755, no daemon)
# must stay unset or nix commands fail to connect.
if [ -z "${NIX_REMOTE:-}" ] && [ -S /nix/var/nix/daemon-socket/socket ]; then
  export NIX_REMOTE=daemon
fi

# A profile-installed home-manager (as opposed to HM's own home-manager-path)
# is exactly what blocks activation: drop it so the switch can install its own.
if nix profile list 2>/dev/null | awk '/^Name:/{print $2}' | grep -qx 'home-manager'; then
  echo "removing profile-installed home-manager (it conflicts with activation)" >&2
  nix profile remove home-manager
fi

# Already initialized: the profile owns the CLI, so just switch.
if [ -x "$HOME/.nix-profile/bin/home-manager" ]; then
  exec "$(dirname "$0")/hm-switch.sh"
fi

# Fresh box: run the CLI from the store instead of installing it. `nix run
# home-manager` resolves through the flake registry, which calls the GitHub API
# to turn the branch into a rev — unauthenticated requests from a shared IP hit
# that rate limit fast. Use the rev already pinned in flake.lock and fetch it as
# a tarball (no API involved); the config is evaluated against that same locked
# input, so CLI and modules match by construction.
rev=$(nix eval --raw --impure --expr \
  "(builtins.fromJSON (builtins.readFile \"$flake/flake.lock\")).nodes.home-manager.locked.rev" 2>/dev/null || true)
if [ -n "${rev:-}" ]; then
  nix run "https://github.com/nix-community/home-manager/archive/${rev}.tar.gz" \
    -- switch --flake "$flake#$key"
else
  nix run home-manager -- switch --flake "$flake#$key"
fi
