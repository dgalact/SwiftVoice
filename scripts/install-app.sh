#!/bin/zsh
set -euo pipefail

project_dir=${0:A:h:h}
source_app="$project_dir/dist/SwiftVoice.app"
applications_dir="/Applications"
installed_app="$applications_dir/SwiftVoice.app"
user_local_app="$HOME/Applications/SwiftVoice.app"

if [[ ! -d "$source_app" ]]; then
  echo "Build the application first: ./scripts/build-app.sh" >&2
  exit 1
fi

if [[ -d "$user_local_app" ]]; then
  mkdir -p "$HOME/.Trash"
  backup="$HOME/.Trash/SwiftVoice-user-local-backup-$(date +%Y%m%d-%H%M%S).app"
  mv "$user_local_app" "$backup"
  echo "Removed legacy copy from $HOME/Applications, backed up to: $backup"
fi

# A running copy would keep its event tap and keep running from the Trash.
if pgrep -xq SwiftVoice; then
  osascript -e 'tell application id "org.swiftvoice.mac" to quit' >/dev/null 2>&1 || true
  for _ in {1..50}; do
    pgrep -xq SwiftVoice || break
    sleep 0.1
  done
  if pgrep -xq SwiftVoice; then
    pkill -x SwiftVoice || true
    sleep 0.5
  fi
fi

if [[ -d "$installed_app" ]]; then
  mkdir -p "$HOME/.Trash"
  backup="$HOME/.Trash/SwiftVoice-before-update-$(date +%Y%m%d-%H%M%S).app"
  mv "$installed_app" "$backup"
  echo "Previous version moved to: $backup"
fi

ditto "$source_app" "$installed_app"
codesign --verify --deep --strict "$installed_app"

# Keep a single copy: the build output in dist/ would otherwise show up in
# Spotlight, Launchpad and "Open With" next to the installed app.
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if [[ -x "$lsregister" ]]; then
  "$lsregister" -u "$source_app" >/dev/null 2>&1 || true
fi
rm -rf "$source_app"
echo "$installed_app"
