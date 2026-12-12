#!/bin/sh
# Re-adds the MAL plugin hooks to ani-cli after an update and copies the plugin files next to it.
# Usage: sh ani-cli-mal-install.sh [path/to/ani-cli]   (default: the scoop install)
target="${1:-$HOME/scoop/apps/ani-cli/current/ani-cli}"
src="$(dirname "$0")"
dir="$(dirname "$target")"
[ -f "$target" ] || { echo "ani-cli not found at $target" && exit 1; }

for f in ani-cli-mal.sh ani-cli-mal.lua ani-cli-mal-install.sh ani-cli-mal.test.sh .env; do
    [ "$src/$f" -ef "$dir/$f" ] || cp "$src/$f" "$dir/$f" || exit 1
done

grep -q 'mal_pick_episode' "$target" && echo "hooks already present in $target" && exit 0
cp "$target" "$target.bak" || exit 1

# sync hooks, skipped when an ani-cli patched by an older plugin version already has them
last_done=$(grep -n '^done$' "$target" | tail -n 1 | cut -d : -f 1)
grep -q 'ani-cli-mal.sh' "$target" || sed -i \
    -e '/^\[ ! -f "\$histfile" \] && : >"\$histfile"$/a\
\
# optional MyAnimeList sync plugin, the no-ops stay when it is missing or has no .env\
mal_sync() { :; }\
mal_mpv_flags() { :; }\
[ -f "$(dirname "$0")/ani-cli-mal.sh" ] \&\& . "$(dirname "$0")/ani-cli-mal.sh"' \
    -e '/^    wait$/a\
    mal_sync\
    mal_flags="$(mal_mpv_flags)"' \
    -e '/player_function --referrer=/s/\$skip_flag \$player_extra_flags/$skip_flag $mal_flags $player_extra_flags/' \
    -e '/^ *mpv_exitcode=\$?$/a\
                mal_sync' \
    -e '/nth "Playing episode .*; do$/a\
    mal_sync # mpv is usually closed by the time a menu entry is picked' \
    -e "${last_done}a\
mal_sync" \
    "$target"

# menu hooks: the anime and episode menus go through the plugin to show the MAL status
sed -i \
    -e '/^mal_mpv_flags() { :; }$/a\
mal_pick_anime() { nth "$@"; }\
mal_pick_episode() { nth "$@"; }' \
    -e 's/| nth "Select \(anime\|episode\): "/| mal_pick_\1 "Select \1: "/' \
    "$target"

# every hook must have landed, otherwise ani-cli changed too much: restore and report
hooks=$(grep -c 'mal_sync\|mal_mpv_flags\|\$mal_flags\|mal_pick_' "$target")
sh -n "$target" && [ "$hooks" -ge 15 ] || { mv "$target.bak" "$target" && echo "patch failed ($hooks/15 hooks), ani-cli restored" && exit 1; }
rm -f "$target.bak"
echo "MAL hooks added to $target"
