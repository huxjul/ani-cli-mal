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

# shortcut: printed flags are word-split by ani-cli like $skip_flag, so a hist dir with spaces breaks this
mal_mpv_flags() {
    [ -n "$mal_id" ] || return 0
    mkdir -p "$mal_progress_dir"
    _lua="$mal_dir/ani-cli-mal.lua" _out="$mal_progress_dir/$mal_id-$ep_no"
    command -v cygpath >/dev/null && _lua="$(cygpath -m "$_lua")" && _out="$(cygpath -m "$_out")"
    printf -- "--script=%s --script-opts-append=aniclimal-file=%s" "$_lua" "$_out"
}
