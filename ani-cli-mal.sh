#!/bin/sh
# MyAnimeList sync plugin for ani-cli (mpv only). Sourced by ani-cli; reads ClientID, ClientSecret
# and AppRedirectURL from the .env next to this file. An episode counts as watched above 75%.

mal_dir="$(dirname "$0")"
mal_env() { sed -n "s/^$1=//p" "$mal_dir/.env" 2>/dev/null | tr -d '\r"' | head -n 1; }
mal_client_id="$(mal_env ClientID)"
mal_client_secret="$(mal_env ClientSecret)"
mal_redirect="$(mal_env AppRedirectURL | cut -d ';' -f 1)"
[ -n "$mal_client_id" ] || return 0

mal_token_file="$hist_dir/mal-token"
mal_progress_dir="$hist_dir/mal-progress"
mal_threshold=75

# $@ = extra curl args for the token endpoint; stores access token, refresh token and expiry
mal_token_request() {
    _resp="$(curl -s https://myanimelist.net/v1/oauth2/token -d client_id="$mal_client_id" -d client_secret="$mal_client_secret" "$@")"
    _access="$(printf "%s" "$_resp" | sed -nE 's/.*"access_token":"([^"]*)".*/\1/p')"
    _refresh="$(printf "%s" "$_resp" | sed -nE 's/.*"refresh_token":"([^"]*)".*/\1/p')"
    _expires="$(printf "%s" "$_resp" | sed -nE 's/.*"expires_in":([0-9]+).*/\1/p')"
    [ -n "$_access" ] || { printf "MAL auth failed: %s\n" "$_resp" >&2 && return 1; }
    (umask 077 && printf "%s\n%s\n%s\n" "$_access" "$_refresh" "$(($(date +%s) + ${_expires:-0} - 60))" >"$mal_token_file")
}

mal_login() {
    _verifier="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 64)"
    _enc_redirect="$(printf "%s" "$mal_redirect" | sed 's/:/%3A/g; s|/|%2F|g')"
    info "MyAnimeList login: open this URL, allow access, then paste the URL you get redirected to:"
    printf "https://myanimelist.net/v1/oauth2/authorize?response_type=code&client_id=%s&code_challenge=%s&code_challenge_method=plain&redirect_uri=%s\n> " \
        "$mal_client_id" "$_verifier" "$_enc_redirect"
    read -r _answer </dev/tty
    _code="$(printf "%s" "$_answer" | sed -nE 's/.*[?&]code=([^&]*).*/\1/p')"
    mal_token_request -d grant_type=authorization_code -d code="${_code:-$_answer}" -d code_verifier="$_verifier" \
        --data-urlencode redirect_uri="$mal_redirect"
}

# sets mal_token, logging in or refreshing when needed
mal_auth() {
    [ -s "$mal_token_file" ] || mal_login || return 1
    { read -r mal_token && read -r _refresh && read -r _exp; } <"$mal_token_file"
    [ "$(date +%s)" -lt "${_exp:-0}" ] && return 0
    mal_token_request -d grant_type=refresh_token -d refresh_token="$_refresh" || mal_login || return 1
    read -r mal_token <"$mal_token_file"
}

mal_api() { curl -s -H "Authorization: Bearer $mal_token" "$@"; }

# $1 = mal id, $2 = watched episode. Only moves progress forward; asks for a score when the season is completed.
mal_update() {
    _info="$(mal_api "https://api.myanimelist.net/v2/anime/$1?fields=num_episodes,my_list_status")"
    _title="$(printf "%s" "$_info" | sed -nE 's/.*"title":"([^"]*)".*/\1/p')"
    [ -n "$_title" ] || { printf "MAL: could not fetch anime %s: %s\n" "$1" "$_info" >&2 && return 1; }
    _total="$(printf "%s" "$_info" | sed -nE 's/.*"num_episodes":([0-9]+).*/\1/p')"
    _watched="$(printf "%s" "$_info" | sed -nE 's/.*"num_episodes_watched":([0-9]+).*/\1/p')"
    _total="${_total:-0}" _watched="${_watched:-0}" _ep="$2"
    # shortcut: providers that number a later season continuously get clamped to the last MAL episode
    [ "$_total" -gt 0 ] && [ "$_ep" -gt "$_total" ] && _ep="$_total"
    [ "$_ep" -le "$_watched" ] && return 0
    _status=watching
    [ "$_ep" -eq "$_total" ] && _status=completed
    _resp="$(mal_api -X PATCH "https://api.myanimelist.net/v2/anime/$1/my_list_status" -d status="$_status" -d num_watched_episodes="$_ep")"
    printf "%s" "$_resp" | grep -q '"num_episodes_watched"' || { printf "MAL: update failed: %s\n" "$_resp" >&2 && return 1; }
    info "MAL: $_title -> episode $_ep/$_total ($_status)"
    [ "$_status" = completed ] || return 0
    _score="$(printf "10\n9\n8\n7\n6\n5\n4\n3\n2\n1\nskip\n" | menu "Completed $_title! Your rating (1-10): " "" "$menu_extra_flags")"
    case "$_score" in
        [1-9] | 10) mal_api -X PATCH "https://api.myanimelist.net/v2/anime/$1/my_list_status" -d score="$_score" | grep -q '"score"' &&
            info "MAL: rated $_title $_score/10" ;;
    esac
    return 0
}

# pushes every episode mpv reported above the threshold; files below it stay in case mpv is still playing
mal_sync() {
    for _f in "$mal_progress_dir"/*-*; do
        [ -f "$_f" ] || continue
        [ "$(cat "$_f")" -gt "$mal_threshold" ] 2>/dev/null || continue
        _name="${_f##*/}"
        case "${_name#*-}" in
            *[!0-9]*) rm -f "$_f" && continue ;; # MAL only counts whole episodes, skip specials like 12.5
        esac
        mal_auth || return 0
        mal_update "${_name%%-*}" "${_name#*-}" && rm -f "$_f"
    done
}

# the list labels only show once logged in; mal_auth talks on stderr since these run inside $(...)
mal_ready() { [ -s "$mal_token_file" ] && mal_auth >&2; }

# replaces nth for "Select anime": stdin is (number \t anime_id \t title), the MAL status is shown after each title
# shortcut: reads the first 1000 list entries only, page through "next" if your list is bigger
mal_pick_anime() {
    _map="$(mal_ready && mal_api "https://api.myanimelist.net/v2/users/@me/animelist?fields=list_status&limit=1000&nsfw=true" |
        sed 's/{"node":{"id":/\n/g' | sed -nE 's/^([0-9]+),.*"list_status":\{"status":"([a-z_]+)".*/\1 \2/p' |
        sed 's/ watching$/ Watching/; s/ completed$/ Completed/; s/ on_hold$/ On Hold/; s/ dropped$/ Dropped/; s/ plan_to_watch$/ Plan to Watch/')"
    MAL_MAP="$_map" awk -F '\t' 'BEGIN { OFS = FS; n = split(ENVIRON["MAL_MAP"], l, "\n")
            for (i = 1; i <= n; i++) { k = l[i]; sub(/ .*/, "", k); s[k] = substr(l[i], length(k) + 2) } }
        { id = $2; sub(/.*:/, "", id); if (id in s) $3 = $3 " (" s[id] ")"; print }' |
        nth "$@" | sed -E 's/ \((Watching|Completed|On Hold|Dropped|Plan to Watch)\)$//'
}

# replaces nth for "Select episode": marks the episodes watched on MAL and the next one, returns plain numbers
mal_pick_episode() {
    _eps="$(cat)"
    _watched="$(mal_ready && mal_api "https://api.myanimelist.net/v2/anime/${anime_id##*:}?fields=my_list_status" |
        sed -nE 's/.*"num_episodes_watched":([0-9]+).*/\1/p')"
    # not on the list, no login or a single episode: ani-cli's own menu
    if [ -z "$_watched" ] || [ "$(printf "%s\n" "$_eps" | wc -l)" -eq 1 ]; then
        printf "%s" "$_eps" | nth "$@"
        return
    fi
    # several picked lines become a range in ani-cli's play(), like nth's own multi select
    printf "%s\n" "$_eps" | awk -v w="$_watched" 'w > 0 && $1 <= w { $0 = $0 " (Watched)" } $1 == w + 1 { $0 = $0 " (Next)" } 1' |
        menu "$1" "$2" "$menu_extra_flags" | cut -d ' ' -f 1
}

# shortcut: printed flags are word-split by ani-cli like $skip_flag, so a hist dir with spaces breaks this
mal_mpv_flags() {
    [ -n "$mal_id" ] || return 0
    mkdir -p "$mal_progress_dir"
    _lua="$mal_dir/ani-cli-mal.lua" _out="$mal_progress_dir/$mal_id-$ep_no"
    command -v cygpath >/dev/null && _lua="$(cygpath -m "$_lua")" && _out="$(cygpath -m "$_out")"
    printf -- "--script=%s --script-opts-append=aniclimal-file=%s" "$_lua" "$_out"
}
