#!/bin/bash
# Sets up R.E.P.O. (Steam app 3241660) on an Apple silicon Mac: Hadron, the game, BepInEx and mods.
# Every step checks whether it is already done, so running it again is safe. See AGENTS.md.
set -euo pipefail

APPID=3241660
HADRON_REPO=Broyojo/hadron
HADRON_TEAM=3288VRMQE7            # Apple Developer team that signs Hadron
VALVE_TEAM=MXGJJ98X76
HERE=$(cd "$(dirname "$0")" && pwd)
LOCK="$HERE/mods/packages.lock.json"
JQ=/usr/bin/jq

# These can be overridden to test against a copy.
APPS_DIR=${APPS_DIR:-/Applications}
STEAM_DIR=${STEAM_DIR:-$HOME/Library/Application Support/Steam}
HADRON_SUPPORT=${HADRON_SUPPORT:-$HOME/Library/Application Support/Hadron}
STATE_DIR=${STATE_DIR:-$HOME/Library/Application Support/repo-mac}
HADRON="$APPS_DIR/Hadron.app/Contents/MacOS/Hadron"

WANTED="core potions price"
RESET_SETTINGS=0
LAUNCH=1
TMP=""
cleanup() { [ -z "$TMP" ] || rm -rf "${TMP:?}"; }
trap cleanup EXIT

say()  { printf '\n==> %s\n' "$*"; }
ok()   { printf '    ok: %s\n' "$*"; }
die()  { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

# Something only a person can do. With a terminal: wait for Return. Without one (an agent, a
# pipe): print it and exit 10; run the script again once it is done.
need_person() {
    printf '\nACTION NEEDED: %s\n' "$*"
    if [ -t 0 ]; then
        printf 'Press Return when done (Ctrl-C to stop). '
        read -r _
    else
        echo "Then run this script again. It continues from here."
        exit 10
    fi
}

usage() {
    cat <<'U'
usage: ./setup.sh [command] [options]

commands
  install       everything: Hadron, the game, BepInEx and the mods (default)
  mods          only BepInEx and the mods; the game must have been started once
  check         say what is set up; changes nothing
  remove-mods   move BepInEx and the mods out of the game folder, into a backup

options
  --no-potions        leave out Unique Potions and REPO Alchemy
  --vanilla-prices    leave out NoShopInflation
  --reset-settings    put the pack's mod settings back over your own
  --no-launch         do not start the game at the end to test the mods
U
}

# --- where things are ------------------------------------------------------------------------

# The Steam library that holds the game (it can be on another drive); fails if not installed.
game_library() {
    local lib
    while IFS= read -r lib; do
        [ -f "$lib/steamapps/appmanifest_$APPID.acf" ] && { printf '%s\n' "$lib"; return 0; }
    done < <(printf '%s\n' "$STEAM_DIR"
             sed -nE 's/^[[:space:]]*"path"[[:space:]]+"(.*)"$/\1/p' \
                 "$STEAM_DIR/steamapps/libraryfolders.vdf" 2>/dev/null || true)
    return 1
}
# StateFlags 4 is "fully installed".
game_installed() {
    local lib
    lib=$(game_library) || return 1
    grep -Eq '"StateFlags"[[:space:]]+"4"' "$lib/steamapps/appmanifest_$APPID.acf" &&
        [ -f "$lib/steamapps/common/REPO/REPO.exe" ]
}
set_game_paths() {
    local lib
    lib=$(game_library) || die "R.E.P.O. is not installed in Steam. Run: ./setup.sh install"
    GAME="$lib/steamapps/common/REPO"
    COMPAT="$lib/steamapps/compatdata/$APPID"
    PFX="$COMPAT/pfx"
}
# The game itself, or Hadron's launcher for it (which is still busy for a moment after it quits).
game_running() {
    ps -axo command= | awk '/^[A-Za-z]:\\.*\\REPO[.]exe/ || /steam-run .*REPO[.]exe/ {f=1} END {exit !f}'
}
signed_by() { codesign -dv "$1" 2>&1 | grep "TeamIdentifier=$2" >/dev/null; }
steam_ready() {
    [ -d "$STEAM_DIR/Steam.AppBundle" ] &&
        grep -q AccountName "$STEAM_DIR/config/loginusers.vdf" 2>/dev/null
}
hadron_ready() { [ -x "$HADRON" ] && "$HADRON" status 2>/dev/null | grep 'is set up (' >/dev/null; }
prefix_ready() { [ -f "$PFX/user.reg" ] && grep -q 'starting the game' "$COMPAT/hadron-run.log" 2>/dev/null; }
override_set() {
    awk '/^\[/ {s = index($0, "AppDefaults\\\\REPO.exe\\\\DllOverrides]") > 0}
         s && /^"winhttp"="native,builtin"/ {f=1} END {exit !f}' "$PFX/user.reg" 2>/dev/null
}

# --- steps -----------------------------------------------------------------------------------

preflight() {
    say "Checking this Mac"
    [ "$(uname -m)" = arm64 ] || die "This needs an Apple silicon Mac."
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 27 ] || die "Hadron needs macOS 27 or later. Update macOS first."
    [ -x "$JQ" ] || die "$JQ is missing; it is part of macOS."
    ok "Apple silicon, macOS $(sw_vers -productVersion)"
}

ensure_steam() {
    say "Steam"
    if [ ! -d "$APPS_DIR/Steam.app" ]; then
        open https://store.steampowered.com/about/ || true
        need_person "Install Steam for Mac from store.steampowered.com/about, and put it in Applications."
        [ -d "$APPS_DIR/Steam.app" ] || die "Steam is still not in $APPS_DIR."
    fi
    if ! steam_ready; then
        open "$APPS_DIR/Steam.app" || true
        need_person "Sign in to Steam with the account that owns R.E.P.O., and wait until your library shows."
        steam_ready || die "Steam does not look signed in yet. Sign in, then run this again."
    fi
    ok "installed and signed in"
}

install_hadron_app() {
    local rel url digest name mnt="$TMP/mnt" dmg="$TMP/hadron.dmg"
    rel=$(curl -fsSL --max-time 30 "https://api.github.com/repos/$HADRON_REPO/releases/latest") ||
        die "Could not ask GitHub for the latest Hadron."
    name=$($JQ -r '.tag_name' <<<"$rel")
    url=$($JQ -r '[.assets[] | select(.name | endswith(".dmg"))][0].browser_download_url // empty' <<<"$rel")
    digest=$($JQ -r '[.assets[] | select(.name | endswith(".dmg"))][0].digest // empty' <<<"$rel")
    [ -n "$url" ] && [ -n "$digest" ] || die "Hadron $name has no disk image with a checksum."
    echo "    downloading Hadron $name (about 285 MB)"
    curl -fL --progress-bar -o "$dmg" "$url"
    [ "sha256:$(shasum -a 256 "$dmg" | cut -d' ' -f1)" = "$digest" ] || die "Hadron's checksum does not match."
    mkdir -p "$mnt"
    hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mnt" "$dmg"
    # Only what Hadron's developer signed and Apple notarized goes into Applications.
    if codesign --verify --deep --strict "$mnt/Hadron.app" &&
       signed_by "$mnt/Hadron.app" "$HADRON_TEAM" && spctl -a "$mnt/Hadron.app"; then
        ditto "$mnt/Hadron.app" "$APPS_DIR/Hadron.app"
        hdiutil detach -quiet "$mnt"
    else
        hdiutil detach -quiet "$mnt"
        die "Hadron's signature is not the expected one. Nothing was installed."
    fi
}

ensure_hadron() {
    say "Hadron (runs Windows games from the Mac Steam client)"
    [ -x "$HADRON" ] || install_hadron_app
    if ! hadron_ready; then
        game_running && die "Quit R.E.P.O. first."
        local bk="$STATE_DIR/Steam-original.app" out="$TMP/hadron-setup.log"
        # Hadron re-signs Steam.app, so keep Valve's original.
        if [ ! -d "$bk" ] && signed_by "$APPS_DIR/Steam.app" "$VALVE_TEAM"; then
            mkdir -p "$STATE_DIR"
            ditto "$APPS_DIR/Steam.app" "$bk"
        fi
        echo "    adding Hadron to Steam (this closes Steam)"
        "$HADRON" setup 2>&1 | tee "$out" || true
        if ! hadron_ready; then
            if grep -Eqi 'not permitted|did not let|App Management' "$out"; then
                open 'x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles' || true
                need_person "macOS blocked the change to Steam. In System Settings, Privacy & Security, App Management, allow the app this script runs in (such as Terminal) and Hadron."
                "$HADRON" setup || true
            fi
            hadron_ready || die "Hadron could not set up Steam. Its message is above; see Troubleshooting in AGENTS.md."
        fi
    fi
    ok "$("$HADRON" status)"
}

ensure_game() {
    say "R.E.P.O."
    if ! game_installed; then
        open "$APPS_DIR/Steam.app" || true
        sleep 5
        open "steam://install/$APPID" || true
        need_person "In Steam, install R.E.P.O. (about 1 GB to download) and wait until its button says Play."
        game_installed || die "Steam has not finished installing R.E.P.O. Run this again when it has."
    fi
    set_game_paths
    ok "installed in $GAME"
}

# Hadron makes the game's Windows folder (its "prefix") the first time Steam starts the game.
ensure_prefix() {
    say "First start of the game"
    if ! prefix_ready; then
        open "$APPS_DIR/Steam.app" || true
        need_person "In Steam, press Play on R.E.P.O. The first start is slow. Once the main menu shows, quit the game."
        prefix_ready || die "The game has not been started through Hadron yet. Press Play in Steam, then run this again."
    fi
    ok "the game's Windows folder exists"
}

require_game_closed() {
    game_running || return 0
    need_person "Quit R.E.P.O. and wait a few seconds."
    sleep 3
    if game_running; then die "R.E.P.O. is still running."; fi
}

# BepInEx starts from its own winhttp.dll, which Wine only prefers when told to. This goes in the
# prefix's registry, for REPO.exe alone. Setting WINEDLLOVERRIDES in Steam's launch options instead
# would replace the overrides Hadron needs.
ensure_override() {
    say "Letting BepInEx load"
    if ! override_set; then
        local rt="$HADRON_SUPPORT/runtime/dist"
        [ -x "$rt/bin/wine" ] || die "Hadron's Wine is missing at $rt."
        (
            export WINEPREFIX="$PFX" USER=steamuser WINEDEBUG=-all WINEDLLOVERRIDES='mshtml=' WINEMSYNC=1
            export DYLD_FALLBACK_LIBRARY_PATH="$rt/ext/lib"
            "$rt/bin/wine" reg add 'HKCU\Software\Wine\AppDefaults\REPO.exe\DllOverrides' \
                /v winhttp /d native,builtin /f >/dev/null
            "$rt/bin/wineserver" -w      # wineserver writes the registry to disk as it exits
        )
        override_set || die "The winhttp override was not saved."
    fi
    ok "winhttp override is set for REPO.exe"
}

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

fetch_package() {  # <package> <url> <sha256>
    local f="$STATE_DIR/downloads/$1.zip" want
    want=$(printf '%s' "$3" | tr 'A-F' 'a-f')
    [ -f "$f" ] && [ "$(sha "$f")" = "$want" ] && return 0
    curl -fsSL --retry 3 --max-time 120 -o "$f.part" "$2" || { echo "could not download $1" >&2; return 1; }
    [ "$(sha "$f.part")" = "$want" ] || { echo "checksum mismatch: $1" >&2; return 1; }
    mv "$f.part" "$f"
}

back_up_mods() {  # <cp or mv> <folder>
    local f
    mkdir -p "$2"
    for f in BepInEx winhttp.dll doorstop_config.ini .doorstop_version; do
        [ ! -e "$GAME/$f" ] || if [ "$1" = mv ]; then mv "$GAME/$f" "$2/"; else cp -R "$GAME/$f" "$2/"; fi
    done
}

install_mods() {
    say "BepInEx and mods"
    local stage="$TMP/stage" list="$TMP/packages.tsv" files="$TMP/files.tsv" new="$TMP/installed.txt"
    local record="$GAME/BepInEx/repo-mac-files.txt"
    local pick='.packages[] | select(.group as $x | $g | split(" ") | index($x))'
    local pkg ver url sum src dst size pids="" pid failed=0 bk f n
    mkdir -p "$stage" "$STATE_DIR/downloads"

    $JQ -r --arg g "$WANTED" "$pick"' | [.package, .version, .url, .sha256] | @tsv' "$LOCK" > "$list"
    while IFS=$'\t' read -r pkg ver url sum; do
        case "$url" in https://thunderstore.io/package/download/*) ;; *) die "unexpected address for $pkg" ;; esac
        fetch_package "$pkg" "$url" "$sum" & pids="$pids $!"
    done < "$list"
    for pid in $pids; do wait "$pid" || failed=1; done
    [ "$failed" = 0 ] || die "Not every mod could be downloaded and verified. Nothing was changed."

    $JQ -r --arg g "$WANTED" "$pick"' | .package as $p | .entries[]
        | [$p, .source, .destination, .size] | @tsv' "$LOCK" > "$files"
    while IFS=$'\t' read -r pkg src dst size; do
        case "/$dst/" in *"/../"*|//*) die "unsafe path in $pkg: $dst" ;; esac
        # Settings are handled below, so that your own are kept.
        case "$dst" in BepInEx/config/*) continue ;; esac
        mkdir -p "$(dirname "$stage/$dst")"
        unzip -p "$STATE_DIR/downloads/$pkg.zip" "$src" > "$stage/$dst"
        [ "$(stat -f %z "$stage/$dst")" = "$size" ] || die "$pkg: $src has an unexpected size"
        printf '%s\n' "$dst" >> "$new"
    done < "$files"

    if [ -d "$GAME/BepInEx" ]; then
        bk="$STATE_DIR/backups/$(date +%Y%m%d-%H%M%S)"
        back_up_mods cp "$bk"
        echo "    backed up the current mods to $bk"
    fi
    # Files an earlier run installed that this pack no longer has (a renamed DLL would load twice).
    if [ -f "$record" ]; then
        while IFS= read -r f; do
            case "/$f/" in //*|*"/../"*) continue ;; esac
            grep -qxF "$f" "$new" || rm -f "${GAME:?}/${f:?}"
        done < "$record"
    fi
    ditto "$stage" "$GAME"
    cp "$new" "$record"
    mkdir -p "$GAME/BepInEx/config"
    for f in "$HERE"/mods/config/*.cfg; do
        n=$(basename "$f")
        case "$n:$WANTED" in
            UniquePotions.cfg:*potions*|com.kuziletki.noshopinflation.cfg:*price*) ;;
            UniquePotions.cfg:*|com.kuziletki.noshopinflation.cfg:*) continue ;;
        esac
        if [ "$RESET_SETTINGS" = 1 ] || [ ! -f "$GAME/BepInEx/config/$n" ]; then
            cp "$f" "$GAME/BepInEx/config/$n"
        fi
    done
    while IFS=$'\t' read -r pkg ver url sum; do ok "$pkg $ver"; done < "$list"
}

# How many mods BepInEx loaded at the last start, against how many this script installed.
mods_loaded() {
    local log="$GAME/BepInEx/LogOutput.log" record="$GAME/BepInEx/repo-mac-files.txt" got want=1
    grep -q 'Chainloader startup complete' "$log" 2>/dev/null || return 1
    got=$(grep -cE 'BepInEx\] Loading \[' "$log" || true)
    [ ! -f "$record" ] || want=$(grep -c '^BepInEx/plugins/.*\.dll$' "$record")
    echo "    $got mods loaded at the last start"
    [ "$got" -ge "$want" ]
}

test_launch() {
    say "Starting the game to test the mods"
    local log="$GAME/BepInEx/LogOutput.log" i
    [ ! -f "$log" ] || mv "$log" "$log.previous"
    open "$APPS_DIR/Steam.app" || true
    open "steam://rungameid/$APPID"
    for i in $(seq 1 90); do
        grep -q 'Chainloader startup complete' "$log" 2>/dev/null && break
        sleep 1
    done
    mods_loaded || die "BepInEx did not load all the mods. See Troubleshooting in AGENTS.md."
}

bepinex_there() { [ -f "$GAME/winhttp.dll" ] && [ -f "$GAME/BepInEx/core/BepInEx.dll" ]; }

check() {
    local bad=0
    line() { if "$2"; then echo "    yes  $1"; else echo "    NO   $1"; bad=1; fi; }
    say "R.E.P.O. on this Mac"
    line "Steam installed and signed in" steam_ready
    line "Hadron set up in Steam" hadron_ready
    line "game installed" game_installed
    if game_installed; then
        set_game_paths
        line "game started once through Hadron" prefix_ready
        line "winhttp override set" override_set
        line "BepInEx files in place" bepinex_there
        line "all mods loaded" mods_loaded
    fi
    return $bad
}

remove_mods() {
    set_game_paths
    require_game_closed
    [ -d "$GAME/BepInEx" ] || { ok "no mods are installed"; return 0; }
    local bk
    bk="$STATE_DIR/backups/removed-$(date +%Y%m%d-%H%M%S)"
    back_up_mods mv "$bk"
    ok "moved BepInEx and the mods to $bk"
}

# --- main ------------------------------------------------------------------------------------

cmd=install
case "${1:-}" in install|mods|check|remove-mods) cmd=$1; shift ;; esac
for arg in "$@"; do
    case "$arg" in
        --no-potions)     WANTED=${WANTED/ potions/} ;;
        --vanilla-prices) WANTED=${WANTED/ price/} ;;
        --reset-settings) RESET_SETTINGS=1 ;;
        --no-launch)      LAUNCH=0 ;;
        -h|--help|help)   usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done
TMP=$(mktemp -d)

case "$cmd" in
    check)       check ;;
    remove-mods) remove_mods ;;
    install|mods)
        preflight
        caffeinate -i -w $$ &          # a sleeping Mac stalls downloads
        if [ "$cmd" = install ]; then ensure_steam; ensure_hadron; ensure_game; else set_game_paths; fi
        ensure_prefix
        require_game_closed
        ensure_override
        install_mods
        [ "$LAUNCH" = 0 ] || test_launch
        say "Done. Play R.E.P.O. from Steam as usual."
        ;;
esac
