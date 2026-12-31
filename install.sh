#!/usr/bin/env bash
#
# Installs oh-my-deck on a Steam Deck, started by the downloaded
# oh-my-deck-install.desktop. No password, nothing outside the home folder.
# What is installed is signed, and Flatpak checks that, not this script.
#
# It is read from a pipe, so all of it is one function: half a download runs
# nothing. It says itself what went wrong and then ends well; only a download
# that failed is left for the .desktop file to report.
set -uo pipefail

main() {
URL="${OMD_INSTALL_URL:-https://ohmydeck.thatsawl.com}"
APP=com.thatsawl.ohmydeck
# What it was called until 0.9.1. A copy of it is moved, see move_old.
OLD=de.skipnet.OhMyDeck
LOG="$(mktemp /tmp/oh-my-deck-install.XXXXXX)"
BAR=""

say()   { kdialog --title "oh-my-deck" "$@" 2>/dev/null; }
close() { [ -n "$BAR" ] && qdbus6 $BAR org.kde.kdialog.ProgressDialog.close >/dev/null 2>&1; BAR=""; }
fail()  { close; say --error "$1"; exit 0; }
running() { flatpak ps --columns=application 2>/dev/null | grep -qxF -e "$OLD" -e "$APP"; }

# What a sandboxed app keeps under its own name: the settings, and the covers
# picked by hand. Everything else lives in folders both share. The old copy's
# files are only read, and settings the new one has already are left alone, so
# this may run twice.
move_data() {
    local from="$HOME/.var/app/$OLD" to="$HOME/.var/app/$APP" d
    [ -d "$from" ] || return 0
    if [ -f "$from/config/oh-my-deck/settings.conf" ] && [ ! -e "$to/config/oh-my-deck/settings.conf" ]; then
        mkdir -p "$to/config/oh-my-deck" \
            && cp -p "$from/config/oh-my-deck/settings.conf" "$to/config/oh-my-deck/" || return 1
    fi
    while IFS= read -r d; do
        mkdir -p "$to/$d" && cp -Rp "$from/$d/." "$to/$d/" || return 1
    done < <(cd "$from" && find cache -type d -name picked 2>/dev/null)
}

# The covers picked by hand are named by their full path. Both copies read this
# file, so it is changed when the new one is sure to stay.
move_choices() {
    local f="$HOME/.local/state/oh-my-deck/art-choices.json"
    grep -qF "/.var/app/$OLD/" "$f" 2>/dev/null || return 0
    cp -p "$f" "$f.before-move" \
        && sed "s|/\.var/app/${OLD//./\\.}/|/.var/app/$APP/|g" "$f" > "$f.new" \
        && [ -s "$f.new" ] && mv -f "$f.new" "$f"
}

# The old copy goes last, and only when the new one runs and has Game Mode.
move_old() {
    local kept="Your old copy is still there and works as before."
    move_data || fail "Your settings could not be brought along. $kept"
    # Offscreen: it is to load everything it needs, not to open a window.
    timeout 60 flatpak run --user --env=QT_QPA_PLATFORM=offscreen "$APP" --version >"$LOG" 2>&1 \
        || fail "The new oh-my-deck does not start. $kept"
    # Does nothing where Game Mode was never set up.
    "$(flatpak info --user --show-location "$APP")/files/libexec/oh-my-deck/session-install" --refresh >"$LOG" 2>&1 \
        || fail "Game Mode could not be moved to the new oh-my-deck. $kept"
    move_choices || fail "The covers you picked could not be brought along. $kept"
    # Without --delete-data: its settings are the way back.
    flatpak info --user "$OLD" >/dev/null 2>&1 && flatpak uninstall --user -y "$OLD" >"$LOG" 2>&1
    if flatpak info "$OLD" >/dev/null 2>&1; then
        close
        say --sorry "oh-my-deck has moved, with all your settings. One old copy is left: remove it in Discover."
    fi
}
trap 'close; rm -f "$LOG"' EXIT

# Its messages are read below.
export LC_ALL=C LANGUAGE=C
command -v flatpak >/dev/null || fail "This works on a Steam Deck in Desktop Mode."
curl -fsI --max-time 20 "$URL/oh-my-deck.flatpakref" >/dev/null 2>&1 \
    || fail "The download server cannot be reached. Check the Wi-Fi and try again."

MOVE=""
if flatpak info "$OLD" >/dev/null 2>&1; then
    MOVE=1
    ! running || fail "oh-my-deck is running. Close it, then open this again."
fi

if ! flatpak info --user "$APP" >/dev/null 2>&1; then
    # A second copy beside one for all users: two entries in the menu, and which
    # of them Game Mode starts would be anybody's guess.
    ! flatpak info --system "$APP" >/dev/null 2>&1 \
        || fail "oh-my-deck is installed already. Discover updates and removes it."
    FREE="$(df -Pk "$HOME" 2>/dev/null | awk 'NR == 2 { print $4 }')"
    [ "${FREE:-9999999}" -ge 3000000 ] \
        || fail "There is not enough free space. oh-my-deck needs about 3 GB while it installs."
fi

BAR="$(say --progressbar "Installing oh-my-deck. The first time this takes a few minutes, about 1 GB." 0)"
flatpak install --user -y --or-update --from "$URL/oh-my-deck.flatpakref" >"$LOG" 2>&1
flatpak info --user "$APP" >/dev/null 2>&1 \
    || fail "oh-my-deck could not be installed. $(grep -i '^error' "$LOG" | tail -n1)"
# A file leaves an app that is already there as it is.
flatpak update --user -y "$APP" >"$LOG" 2>&1 \
    || fail "oh-my-deck is installed, but could not be updated. $(grep -i '^error' "$LOG" | tail -n1)"
[ -z "$MOVE" ] || move_old
close

# What is missing when it starts it cannot see afterwards, and a launcher set up
# in the first run would seem to be gone.
mkdir -p "$HOME/.local/share/oh-my-deck/runners" "$HOME/.local/share/oh-my-deck/prefixes" \
         "$HOME/Games/oh-my-deck" "$HOME/.local/state/oh-my-deck/stores" || true

# The app's own guide takes over: Game Mode, launchers, done.
if say --yes-label "Start it" --no-label "Later" \
       --yesno "oh-my-deck is installed. Start it now? It helps you set up Game Mode."; then
    if command -v systemd-run >/dev/null; then
        systemd-run --user --collect flatpak run "$APP" >/dev/null 2>&1
    else
        setsid flatpak run "$APP" >/dev/null 2>&1 &
    fi
fi
exit 0
}
main </dev/null
