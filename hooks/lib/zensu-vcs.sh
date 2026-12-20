#!/bin/bash

# Native Windows Node cannot reliably consume MSYS path spellings through the
# runtime's quote-sensitive automatic environment conversion (notably when a
# directory contains an apostrophe). Convert only path-valued Node inputs at
# the boundary, while callers retain their original Bash paths for cleanup and
# forge-CLI arguments.
_zensu_vcs_native_node_path() {
  local input="${1:-}" native
  [ "$#" -eq 1 ] && [ -n "$input" ] || return 1
  case "$input" in *$'\r'*|*$'\n'*) return 1 ;; esac
  case "${OSTYPE:-}" in
    msys*|cygwin*|mingw*|MSYS*|CYGWIN*|MINGW*)
      command -v cygpath >/dev/null 2>&1 || return 1
      native="$(cygpath -am "$input" 2>/dev/null)" || return 1
      case "$native" in ""|*$'\r'*|*$'\n'*) return 1 ;; esac
      case "$native" in [A-Za-z]:/*|//?*/*) ;; *) return 1 ;; esac
      printf '%s\n' "$native"
      ;;
    *) printf '%s\n' "$input" ;;
  esac
}

_zensu_vcs_remote_url() {
  if [ -n "${ZENSU_VCS_REMOTE:-}" ]; then
    printf '%s' "$ZENSU_VCS_REMOTE"
    return 0
  fi
  local repo="${1:-.}"
  command -v git >/dev/null 2>&1 || return 0
  local rn
  rn="$(git -C "$repo" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)"
  rn="${rn%%/*}"
  [ -n "$rn" ] || rn="origin"
  git -C "$repo" remote get-url "$rn" 2>/dev/null && return 0
  [ "$rn" != origin ] || return 1
  git -C "$repo" remote get-url origin 2>/dev/null
}

_zensu_vcs_split_url() {
  local url="${1:-}"
  if ! command -v node >/dev/null 2>&1; then
    printf '\t'
    return 0
  fi
  # Host capture excludes `@` so a userinfo-authority (`a@b@127.0.0.1`) cannot be smuggled past the private-IP guard (SSRF).
  U="$url" node -e '
    var u=(process.env.U||"").trim().replace(/\.git$/,"");
    var host="",path="",m;
    if(/^file:\/\//i.test(u)||/^[A-Za-z]:[\\\/]/.test(u)){u="";}
    if(m=u.match(/^[A-Za-z][A-Za-z0-9+.-]*:\/\/([^@\/]*@)?([^\/:@]+)(?::[0-9]+)?\/(.*)$/)){host=m[2];path=m[3];}
    else if(m=u.match(/^([^@\/]*@)?([^\/:@]+):(.*)$/)){host=m[2];path=m[3];}
    process.stdout.write(host+"\t"+path);
  '
}

_zensu_vcs_classify_host() {
  case "${1:-}" in
    github.com) printf 'github cloud' ;;
    gitlab.com) printf 'gitlab cloud' ;;
    *)          printf '' ;;
  esac
}

_zensu_vcs_probeable_host() {
  local h="${1:-}"
  [ -n "$h" ] || return 1
  # Normalize for the loopback denylist (bash 3.2 lacks ${h,,}): lowercase + strip trailing FQDN dots, so FOO.LOCALHOST / localhost. / localhost.. deny like localhost (DNS is case-insensitive; curl uses the original $h).
  local hl; hl="$(printf '%s' "$h" | tr '[:upper:]' '[:lower:]')"
  while [ "$hl" != "${hl%.}" ]; do hl="${hl%.}"; done
  case "$hl" in
    *:*) return 1 ;;
    localhost|localhost.localdomain|*.local|*.localhost|*.internal) return 1 ;;
    0.*|127.*|10.*|192.168.*|169.254.*|255.255.255.255) return 1 ;;
    172.1[6-9].*|172.2[0-9].*|172.3[0-1].*) return 1 ;;
  esac
  case "$hl" in
    *[!0-9.]*) : ;;
    *.*.*.*)   return 1 ;;
    *)         return 1 ;;
  esac
  case "$hl" in
    *.*) return 0 ;;
    *)   return 1 ;;
  esac
}

_zensu_vcs_safe_ip() {
  command -v node >/dev/null 2>&1 || { printf ''; return 0; }
  H="${1:-}" FAKE="${ZENSU_VCS_FAKE_RESOLVE:-}" TEST="${ZENSU_VCS_TEST:-}" node -e '
    var host=(process.env.H||"").trim().toLowerCase();
    var test=process.env.TEST==="1";
    function isPrivate(ip){
      ip=String(ip).trim().toLowerCase();
      var m=ip.match(/^::(?:ffff:)?(\d+\.\d+\.\d+\.\d+)$/);
      if(m){ip=m[1];}
      var v4=ip.match(/^(\d+)\.(\d+)\.(\d+)\.(\d+)$/);
      if(v4){
        var a=+v4[1],b=+v4[2],c=+v4[3],d=+v4[4];
        if(a>255||b>255||c>255||d>255){return true;}
        if(a===0||a===10||a===127){return true;}
        if(a===169&&b===254){return true;}
        if(a===172&&b>=16&&b<=31){return true;}
        if(a===192&&b===168){return true;}
        if(a===100&&b>=64&&b<=127){return true;}
        if(a>=224){return true;}
        return false;
      }
      if(ip.indexOf(":")<0){return true;}
      var em=ip.match(/(?:^|:)(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})$/);
      if(em){return isPrivate(em[1]);}
      if(/^64:ff9b:/.test(ip)||/^2002:/.test(ip)){return true;}
      if(/^[23]/.test(ip)){return false;}
      return true;
    }
    function pick(addrs){
      if(!addrs||!addrs.length){return "";}
      for(var i=0;i<addrs.length;i++){if(isPrivate(addrs[i])){return "";}}
      return addrs[0];
    }
    if(test){
      var map={},s=process.env.FAKE||"";
      s.split(";").forEach(function(p){var i=p.indexOf("=");if(i>0){map[p.slice(0,i).trim().toLowerCase()]=p.slice(i+1).split(",").map(function(x){return x.trim();}).filter(Boolean);}});
      process.stdout.write(pick(map[host]||[]));
    } else {
      var done=false,t=setTimeout(function(){if(!done){done=true;process.stdout.write("");process.exit(0);}},2000);
      require("dns").lookup(host,{all:true},function(e,addrs){
        if(done){return;}
        done=true;clearTimeout(t);
        if(e||!addrs){process.stdout.write("");return;}
        process.stdout.write(pick(addrs.map(function(a){return a.address;})));
      });
    }
  '
}

_zensu_vcs_http_present() {
  command -v curl >/dev/null 2>&1 || return 1
  local host="${1:-}" path="${2:-}" ip="${3:-}"
  [ -n "$ip" ] || return 1
  local code
  code="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 5 --resolve "${host}:443:${ip}" "https://${host}${path}" 2>/dev/null)"
  case "$code" in
    200|401|403) return 0 ;;
    *)           return 1 ;;
  esac
}

_zensu_vcs_probe() {
  if [ "${ZENSU_VCS_TEST:-}" = "1" ] && [ -n "${ZENSU_VCS_PROBE_RESULT:-}" ]; then
    printf '%s' "$ZENSU_VCS_PROBE_RESULT"
    return 0
  fi
  # Offline mode: skip the network probe entirely (callers that must not emit
  # outbound HTTP — e.g. /zensu:doctor — set this). Detection falls back to the
  # CI-file marker / unknown tiebreak instead of curl-ing the remote's host.
  if [ "${ZENSU_VCS_NO_PROBE:-}" = "1" ]; then
    printf 'none'
    return 0
  fi
  local host="${1:-}"
  _zensu_vcs_probeable_host "$host" || { printf 'none'; return 0; }
  # Connection-time IP pinning: resolve the host, reject if ANY address is private/loopback/link-local (defeats round-robin rebinding), then curl --resolve to the checked IP (defeats the check-vs-connect TOCTOU). Fail-closed: no safe IP (private / unresolvable / no node) -> do not probe.
  local ip; ip="$(_zensu_vcs_safe_ip "$host")"
  [ -n "$ip" ] || { printf 'none'; return 0; }
  if _zensu_vcs_http_present "$host" "/api/v4/version" "$ip"; then
    printf 'gitlab'
  elif _zensu_vcs_http_present "$host" "/api/v3/meta" "$ip"; then
    printf 'github-enterprise'
  else
    printf 'none'
  fi
}

_zensu_vcs_marker() {
  local repo="${1:-.}"
  if [ -f "$repo/.gitlab-ci.yml" ]; then
    printf 'gitlab'
  elif [ -d "$repo/.github/workflows" ]; then
    printf 'github'
  else
    printf 'none'
  fi
}

_zensu_vcs_api_base() {
  local host="${3:-}"
  case "${1:-}:${2:-}" in
    github:cloud)      printf 'https://api.github.com' ;;
    github:enterprise) [ -n "$host" ] && printf 'https://%s/api/v3' "$host" || printf '' ;;
    gitlab:cloud)      printf 'https://gitlab.com/api/v4' ;;
    gitlab:selfhosted) [ -n "$host" ] && printf 'https://%s/api/v4' "$host" || printf '' ;;
    *)                 printf '' ;;
  esac
}

_zensu_vcs_repo_id() {
  local provider="${1:-}" path="${2:-}"
  [ -n "$path" ] || { printf ''; return 0; }
  case "$provider" in
    gitlab)
      if command -v node >/dev/null 2>&1; then
        P="$path" node -e 'process.stdout.write(encodeURIComponent(process.env.P||""))'
      else
        printf ''
      fi
      ;;
    github)
      printf '%s' "$path"
      ;;
    *)
      printf ''
      ;;
  esac
}

_zensu_vcs_cli_for() {
  case "${1:-}" in
    github) printf 'gh' ;;
    gitlab) printf 'glab' ;;
    *)      printf '' ;;
  esac
}

_zensu_vcs_auth_state() {
  if [ "${ZENSU_VCS_TEST:-}" = "1" ] && [ -n "${ZENSU_VCS_FAKE_AUTH:-}" ]; then
    printf '%s' "$ZENSU_VCS_FAKE_AUTH"
    return 0
  fi
  local cli="${1:-}"
  [ -n "$cli" ] || { printf 'missing'; return 0; }
  command -v "$cli" >/dev/null 2>&1 || { printf 'missing'; return 0; }
  if "$cli" auth status >/dev/null 2>&1; then
    printf 'ready'
  else
    printf 'unauthed'
  fi
}

_zensu_vcs_detect() {
  local repo="." o_provider="${ZENSU_VCS_PROVIDER:-}" o_apibase="${ZENSU_VCS_API_BASE:-}"
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider) o_provider="${2:-}"; shift ;;
      --api-base) o_apibase="${2:-}"; shift ;;
      --repo)     repo="${2:-.}"; shift ;;
      *) ;;
    esac
    shift
  done

  local url host path pinned spelled="" probed
  url="$(_zensu_vcs_remote_url "$repo")"
  if [ -z "$url" ]; then
    url="$(CDPATH= cd -- "$repo" 2>/dev/null && _zensu_vcs_sole_remote_url --one-repository 2>/dev/null)" || url=""
  fi
  IFS="$(printf '\t')" read -r host path <<EOF
$(_zensu_vcs_split_url "$url")
EOF
  if [ -n "$host" ] && pinned="$(_zensu_vcs_pinned_host "$url" "$host" 2>/dev/null)"; then
    spelled="$(printf '%s' "$host" | tr '[:upper:]' '[:lower:]')"
    case "$spelled" in www.?*) spelled="${spelled#www.}" ;; esac
    if [ "$spelled" = "$pinned" ] || [ -n "$(_zensu_vcs_classify_host "$spelled")" ]; then
      spelled=""
    fi
    host="$pinned"
  fi

  local provider="" edition=""
  if [ -n "$o_provider" ]; then
    provider="$o_provider"
    case "$host" in
      github.com|gitlab.com|"") edition="cloud" ;;
      *) if [ "$provider" = "gitlab" ]; then edition="selfhosted"; else edition="enterprise"; fi ;;
    esac
  elif [ -z "$host" ]; then
    provider="unknown"; edition=""
  else
    read -r provider edition <<EOF
$(_zensu_vcs_classify_host "$host")
EOF
    if [ -z "$provider" ]; then
      probed="$(_zensu_vcs_probe "$host")"
      if [ "$probed" = none ] && [ -n "$spelled" ]; then
        probed="$(_zensu_vcs_probe "$spelled")"
        [ "$probed" = none ] || host="$spelled"
      fi
      case "$probed" in
        gitlab)            provider="gitlab"; edition="selfhosted" ;;
        github-enterprise) provider="github"; edition="enterprise" ;;
        *)
          case "$(_zensu_vcs_marker "$repo")" in
            gitlab) provider="gitlab"; edition="selfhosted" ;;
            github) provider="github"; edition="enterprise" ;;
            *)      provider="unknown"; edition="" ;;
          esac
          ;;
      esac
    fi
  fi

  local api_base
  if [ -n "$o_apibase" ]; then
    api_base="$o_apibase"
  else
    api_base="$(_zensu_vcs_api_base "$provider" "$edition" "$host")"
  fi

  local repo_id cli cli_state cli_ready
  repo_id="$(_zensu_vcs_repo_id "$provider" "$path")"
  cli="$(_zensu_vcs_cli_for "$provider")"
  cli_state="$(_zensu_vcs_auth_state "$cli")"
  if [ "$cli_state" = "ready" ]; then cli_ready="true"; else cli_ready="false"; fi

  printf 'provider=%s\n' "$provider"
  printf 'edition=%s\n' "$edition"
  printf 'apiBase=%s\n' "$api_base"
  printf 'repo=%s\n' "$repo_id"
  printf 'cliReady=%s\n' "$cli_ready"
  printf 'cliName=%s\n' "$cli"
  printf 'cliState=%s\n' "$cli_state"
}

_zensu_vcs_gh_host_valid() {
  local h="${1:-}" rest label
  [ -n "$h" ] && [ "${#h}" -le 253 ] || return 1
  case "$h" in *[!a-z0-9.-]*|.*|*.|*..*) return 1 ;; esac
  rest="$h"
  while [ -n "$rest" ]; do
    label="${rest%%.*}"
    case "$label" in -*|*-) return 1 ;; esac
    [ "${#label}" -le 63 ] || return 1
    if [ "$label" = "$rest" ]; then rest=""; else rest="${rest#*.}"; fi
  done
  return 0
}

_zensu_vcs_ssh_alias_valid() {
  local a="${1:-}"
  [ -n "$a" ] && [ "${#a}" -le 253 ] || return 1
  case "$a" in *[!a-z0-9._-]*|-*) return 1 ;; esac
  return 0
}

_zensu_vcs_inside_repo() {
  [ -z "${GIT_DIR:-}" ] || return 0
  local d parent ceiling rest real ceilings verbatim=0 nl
  nl='
'
  d="$(pwd -P 2>/dev/null)" || return 0
  case "$d" in /*) ;; *) return 0 ;; esac
  ceilings="$nl"
  rest="${GIT_CEILING_DIRECTORIES:-}"
  while [ -n "$rest" ]; do
    ceiling="${rest%%:*}"
    if [ "$ceiling" = "$rest" ]; then rest=""; else rest="${rest#*:}"; fi
    case "$ceiling" in
      '') verbatim=1; continue ;;
      /*) ;;
      *) continue ;;
    esac
    if [ "$verbatim" = 0 ]; then
      real="$(cd -P -- "$ceiling" 2>/dev/null && pwd -P)" || continue
      ceiling="$real"
    fi
    [ "$ceiling" = / ] || ceiling="${ceiling%/}"
    ceilings="$ceilings$ceiling$nl"
  done
  while :; do
    [ ! -e "$d/.git" ] || return 0
    if [ -f "$d/HEAD" ] && [ -d "$d/objects" ] && [ -d "$d/refs" ]; then return 0; fi
    [ "$d" != / ] || return 1
    parent="${d%/*}"
    [ -n "$parent" ] || parent=/
    case "$ceilings" in *"$nl$parent$nl"*) return 1 ;; esac
    d="$parent"
  done
}

_zensu_vcs_pinned_host() {
  local url="${1:-}" host="${2:-}" kind=other translated="" key value
  url="${url#"${url%%[![:space:]]*}"}"
  case "$url" in
    *://*)
      case "${url%%://*}" in
        [Ss][Ss][Hh]|[Gg][Ii][Tt]+[Ss][Ss][Hh]|[Ss][Ss][Hh]+[Gg][Ii][Tt]) kind=ssh ;;
        ''|*[!A-Za-z0-9+.-]*|[!A-Za-z]*) kind=ssh ;;
      esac ;;
    *) kind=ssh ;;
  esac
  host="$(printf '%s' "$host" | tr '[:upper:]' '[:lower:]')"
  if [ "$kind" = ssh ]; then
    _zensu_vcs_ssh_alias_valid "$host" || {
      printf 'zensu-vcs: the host of the remote is not a valid host name, so no gh call was made\n' >&2
      return 1
    }
    if command -v ssh >/dev/null 2>&1; then
      while IFS=' ' read -r key value; do
        if [ "$key" = hostname ]; then translated="$value"; break; fi
      done <<EOF
$(ssh -G -- "$host" </dev/null 2>/dev/null)
EOF
    fi
    if [ -n "$translated" ]; then
      translated="$(printf '%s' "$translated" | tr '[:upper:]' '[:lower:]')"
      _zensu_vcs_gh_host_valid "$translated" || {
        printf 'zensu-vcs: ssh -G translates the host of the remote to a name that is not a valid host name, so no gh call was made\n' >&2
        return 1
      }
      host="$translated"
    fi
  fi
  _zensu_vcs_gh_host_valid "$host" || {
    printf 'zensu-vcs: the host of the remote is not a valid host name, so no gh call was made\n' >&2
    return 1
  }
  if [ "$kind" = ssh ]; then
    case "$host" in
      ssh.github.com) host=github.com ;;
      altssh.gitlab.com) host=gitlab.com ;;
    esac
  fi
  case "$host" in www.?*) host="${host#www.}" ;; esac
  printf '%s' "$host"
}

_zensu_vcs_sole_remote_url() {
  local names name u h p pin diag nl first="" first_pin="" first_path="" fallback="" seen=0 mixed=0 same=1
  if ! command -v git >/dev/null 2>&1; then
    _zensu_vcs_inside_repo || return 0
    printf 'zensu-vcs: git is not installed, so the remotes of this work tree cannot be read and no gh call was made; install git, or set ZENSU_VCS_REMOTE for a verb given --repo-id\n' >&2
    return 1
  fi
  if ! names="$(git -C . remote 2>/dev/null)"; then
    _zensu_vcs_inside_repo || return 0
    nl='
'
    diag="$(LC_ALL=C git -C . remote 2>&1 >/dev/null)"
    diag="$(_zensu_vcs_clamp_diag "${diag%%"$nl"*}")"
    [ -z "$diag" ] || diag=" ($diag)"
    printf 'zensu-vcs: git cannot read the remotes of this work tree%s, so no gh call was made; repair its git configuration, or set ZENSU_VCS_REMOTE for a verb given --repo-id; if another account owns the repository, trusting it with git config --global --add safe.directory <path> changes the global git configuration and is for the user to decide, not for an agent\n' "$diag" >&2
    return 1
  fi
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    u="$(git -C . remote get-url "$name" 2>/dev/null)" || continue
    IFS="$(printf '\t')" read -r h p <<EOF_SOLE_URL
$(_zensu_vcs_split_url "$u")
EOF_SOLE_URL
    if [ -z "$h" ]; then
      [ -n "$fallback" ] || fallback="$u"
      continue
    fi
    pin="$(_zensu_vcs_pinned_host "$u" "$h" 2>/dev/null)" || pin="!$(printf '%s' "$h" | tr '[:upper:]' '[:lower:]')"
    p="$(printf '%s' "$p" | tr '[:upper:]' '[:lower:]')"
    while [ "$p" != "${p%/}" ]; do p="${p%/}"; done
    p="${p%.git}"
    while [ "$p" != "${p#/}" ]; do p="${p#/}"; done
    if [ "$seen" = 0 ]; then
      first="$u"
      first_pin="$pin"
      first_path="$p"
      seen=1
    elif [ "$pin" != "$first_pin" ]; then
      mixed=1
    elif [ "$p" != "$first_path" ]; then
      same=0
    fi
  done <<EOF_SOLE_NAMES
$names
EOF_SOLE_NAMES
  if [ "$mixed" = 1 ]; then
    printf 'zensu-vcs: the current branch tracks no remote and the remotes of this work tree name different hosts, so no gh call was made; set ZENSU_VCS_REMOTE or run git branch --set-upstream-to <remote>/<branch>\n' >&2
    return 1
  fi
  if [ "$same" = 0 ] && [ "${1:-}" = --one-repository ]; then
    return 0
  fi
  [ "$seen" = 1 ] || first="$fallback"
  printf '%s' "$first"
}

_zensu_vcs_gh_host() {
  local url host path env_host login
  command -v node >/dev/null 2>&1 || {
    printf 'zensu-vcs: node is required to read the GitHub host of the remote, so no gh call was made\n' >&2
    return 1
  }
  url="$(_zensu_vcs_remote_url .)"
  if [ -z "$url" ] && [ -z "${ZENSU_VCS_REMOTE:-}" ]; then
    url="$(_zensu_vcs_sole_remote_url)" || return 1
  fi
  IFS="$(printf '\t')" read -r host path <<EOF
$(_zensu_vcs_split_url "$url")
EOF
  if [ -z "$host" ]; then
    if [ -n "$url" ]; then
      printf 'zensu-vcs: the remote of this work tree names no GitHub host, so no gh call was made; set ZENSU_VCS_REMOTE to the URL of the GitHub remote for a verb given --repo-id, make the current branch track a remote on the GitHub host with git branch --set-upstream-to <remote>/<branch>, or spell a one-letter SSH alias as ssh://<alias>/<path>\n' >&2
      return 1
    fi
    printf 'github.com'
    return 0
  fi
  host="$(_zensu_vcs_pinned_host "$url" "$host")" || return 1
  if [ "$host" != github.com ]; then
    env_host="$(printf '%s' "${GH_HOST:-}" | tr '[:upper:]' '[:lower:]')"
    if [ "$host" != "$env_host" ]; then
      login="$(gh config get user -h "$host" </dev/null 2>/dev/null)" || login=""
      if [ -z "$login" ]; then
        printf 'zensu-vcs: gh knows no login for %s, the GitHub host of the remote, so no gh call was made; run gh auth login --hostname %s\n' "$host" "$host" >&2
        return 1
      fi
    fi
  fi
  printf '%s' "$host"
}

_zensu_vcs_gh_cmd() {
  local host="${1:-}" env_host
  env_host="$(printf '%s' "${GH_HOST:-}" | tr '[:upper:]' '[:lower:]')"
  if [ "$host" = github.com ] || [ "$host" = "$env_host" ]; then
    _zensu_vcs_gh_argv=(gh)
    _zensu_vcs_gh_ctx_argv=(env "GH_HOST=$host" GH_REPO= gh)
  else
    _zensu_vcs_gh_argv=(env GH_TOKEN= GITHUB_TOKEN= GH_ENTERPRISE_TOKEN= GITHUB_ENTERPRISE_TOKEN= gh)
    _zensu_vcs_gh_ctx_argv=(env "GH_HOST=$host" GH_REPO= GH_TOKEN= GITHUB_TOKEN= GH_ENTERPRISE_TOKEN= GITHUB_ENTERPRISE_TOKEN= gh)
  fi
}

_zensu_vcs_is_num() {
  case "${1:-}" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac
}

_zensu_vcs_is_id() {
  case "${1:-}" in ''|*[!A-Za-z0-9=_-]*) return 1 ;; *) return 0 ;; esac
}

_zensu_vcs_is_gh_repoid() {
  local repoid="${1:-}" owner name
  case "$repoid" in */*) ;; *) return 1 ;; esac
  owner="${repoid%%/*}"; name="${repoid#*/}"
  case "$name" in */*) return 1 ;; esac
  case "$owner" in ''|.|..|*[!A-Za-z0-9._-]*) return 1 ;; esac
  case "$name" in ''|.|..|*[!A-Za-z0-9._-]*) return 1 ;; esac
  return 0
}

_zensu_vcs_is_gl_repoid() {
  local repoid="${1:-}" rest tail pair lower
  case "$repoid" in ''|.|..|*..*|*[!A-Za-z0-9._%-]*) return 1 ;; esac
  rest="$repoid"
  while [ "$rest" != "${rest#*%}" ]; do
    tail="${rest#*%}"; pair="${tail:0:2}"
    [ "${#pair}" -eq 2 ] || return 1
    case "$pair" in *[!0-9A-Fa-f]*) return 1 ;; esac
    lower="$(printf '%s' "$pair" | tr '[:upper:]' '[:lower:]')"
    [ "$lower" != "2e" ] || return 1
    rest="${tail:2}"
  done
  return 0
}

_zensu_vcs_map_state() {
  command -v node >/dev/null 2>&1 || return 1
  node -e '
    var s="";process.stdin.on("data",function(c){s+=c;});process.stdin.on("end",function(){
      var st="";try{var j=JSON.parse(s);if(!j||typeof j.state!=="string")throw new Error();st=j.state;}catch(_){process.exit(1);return;}
      st=String(st).toLowerCase();
      var out="";
      if(st==="open"||st==="opened"||st==="locked")out="OPEN";
      else if(st==="merged")out="MERGED";
      else if(st==="closed")out="CLOSED";
      else{process.exit(1);return;}process.stdout.write(out);
    });'
}

_zensu_vcs_normalize_pr() {
  local provider="${1:-}"
  command -v node >/dev/null 2>&1 || return 1
  PROV="$provider" node -e '
    var s="";process.stdin.on("data",function(c){s+=c;});process.stdin.on("end",function(){
      var o={id:"",url:"",state:"",base:"",head:""},p=process.env.PROV;
      function id(v){if((Number.isSafeInteger(v)&&v>0)||(typeof v==="string"&&/^[1-9][0-9]*$/.test(v)&&Number.isSafeInteger(Number(v))))return String(v);throw new Error();}
      function text(v){if(typeof v!=="string"||!v||v.length>1024||/[\u0000-\u001f\u007f]/.test(v))throw new Error();return v;}
      function url(v){if(typeof v!=="string"||/[\s\u0000-\u001f\u007f]/.test(v))throw new Error();var u=new URL(v);if(!["http:","https:"].includes(u.protocol)||!u.hostname||u.username||u.password)throw new Error();return v;}
      try{var j=JSON.parse(s);if(!j||typeof j!=="object"||Array.isArray(j))throw new Error();
        if(p==="github"){o.id=id(j.number);o.url=url(j.url);o.state=text(j.state);o.base=text(j.baseRefName);o.head=text(j.headRefName);}
        else if(p==="gitlab"){o.id=id(j.iid);o.url=url(j.web_url);o.state=text(j.state);o.base=text(j.target_branch);o.head=text(j.source_branch);}
        else throw new Error();
      }catch(_){process.exit(1);return;}
      var st=String(o.state).toLowerCase();
      if(st==="merged")o.state="MERGED";else if(st==="closed")o.state="CLOSED";else if(st==="open"||st==="opened"||st==="locked")o.state="OPEN";else{process.exit(1);return;}
      process.stdout.write(JSON.stringify(o));
    });'
}

_zensu_vcs_normalize_threads() {
  local provider="${1:-}"
  command -v node >/dev/null 2>&1 || return 1
  PROV="$provider" node -e '
    var s="";process.stdin.on("data",function(c){s+=c;});process.stdin.on("end",function(){
      var out=[],p=process.env.PROV;
      try{var j=JSON.parse(s);
        if(p==="github"){
          var pages=Array.isArray(j)?j:[j],seen={};if(!pages.length)throw new Error("empty github pagination");
          for(var pg=0;pg<pages.length;pg++){
            if(pages[pg]&&Object.prototype.hasOwnProperty.call(pages[pg],"errors")
                && (!Array.isArray(pages[pg].errors)||pages[pg].errors.length>0))throw new Error("github graphql errors");
            var pr=pages[pg]&&pages[pg].data&&pages[pg].data.repository&&pages[pg].data.repository.pullRequest;
            var rt=pr&&pr.reviewThreads;
            if(!rt||!Array.isArray(rt.nodes)||!rt.pageInfo||typeof rt.pageInfo.hasNextPage!=="boolean"){throw new Error("invalid github thread page");}
            if(pg<pages.length-1){if(rt.pageInfo.hasNextPage!==true||typeof rt.pageInfo.endCursor!=="string"||!rt.pageInfo.endCursor)throw new Error("broken github pagination");}
            else if(rt.pageInfo.hasNextPage!==false)throw new Error("truncated github pagination");
            for(var i=0;i<rt.nodes.length;i++){var t=rt.nodes[i];
              if(!t||typeof t.id!=="string"||!t.id||typeof t.isResolved!=="boolean")throw new Error("invalid github thread");
              var cn=(t.comments&&t.comments.nodes)||[];
              if(!Array.isArray(cn)){throw new Error("invalid github thread comments");}
              var c=cn[0];
              if(!c||typeof c!=="object"||Array.isArray(c)||!Number.isSafeInteger(c.databaseId)
                  ||c.databaseId<1||typeof c.body!=="string"||typeof c.path!=="string"
                  ||!(c.line==null||(Number.isSafeInteger(c.line)&&c.line>0)))throw new Error("invalid github root comment");
              if(c.author!=null&&(!c.author||typeof c.author!=="object"||Array.isArray(c.author)
                  ||(c.author.login!=null&&typeof c.author.login!=="string")))throw new Error("invalid github comment author");
              var normalized={threadId:t.id,replyTo:String(c.databaseId),path:c.path,line:(c.line!=null?c.line:null),body:c.body,author:(c.author&&c.author.login)||""};
              var signature=JSON.stringify({resolved:t.isResolved,thread:normalized});
              if(Object.prototype.hasOwnProperty.call(seen,t.id)){
                if(seen[t.id]!==signature)throw new Error("conflicting duplicate github thread");
                continue;
              }
              seen[t.id]=signature;
              if(t.isResolved===false)out.push(normalized);
            }
          }
        } else if(p==="gitlab"){
          var raw=Array.isArray(j)?j:(j&&j.discussions);
          if(!Array.isArray(raw)){throw new Error("invalid gitlab discussions");}
          var arr2=[];for(var a=0;a<raw.length;a++){if(Array.isArray(raw[a]))arr2=arr2.concat(raw[a]);else arr2.push(raw[a]);}
          var seenNotes={},seenThreads={};
          for(var k=0;k<arr2.length;k++){var d=arr2[k];
            if(!d||typeof d!=="object"||Array.isArray(d)||typeof d.id!=="string"||!d.id
                ||/[\u0000-\u001f\u007f]/.test(d.id)||!Array.isArray(d.notes)||!d.notes.length
                ||(d.resolvable!=null&&typeof d.resolvable!=="boolean")
                ||(d.resolved!=null&&typeof d.resolved!=="boolean")){throw new Error("invalid gitlab discussion");}
            for(var q=0;q<d.notes.length;q++){var candidate=d.notes[q];
              if(!candidate||typeof candidate!=="object"||Array.isArray(candidate)
                  ||!((Number.isSafeInteger(candidate.id)&&candidate.id>0)||(typeof candidate.id==="string"&&/^[1-9][0-9]*$/.test(candidate.id)&&Number.isSafeInteger(Number(candidate.id))))
                  ||typeof candidate.body!=="string"
                  ||(candidate.resolvable!=null&&typeof candidate.resolvable!=="boolean")
                  ||(candidate.resolved!=null&&typeof candidate.resolved!=="boolean"))throw new Error("invalid gitlab note");
              var candidatePos=candidate.position;
              if(candidatePos!=null&&(!candidatePos||typeof candidatePos!=="object"||Array.isArray(candidatePos)
                  ||(candidatePos.new_path!=null&&typeof candidatePos.new_path!=="string")
                  ||(candidatePos.old_path!=null&&typeof candidatePos.old_path!=="string")
                  ||!(candidatePos.new_line==null||(Number.isSafeInteger(candidatePos.new_line)&&candidatePos.new_line>0))
                  ||!(candidatePos.old_line==null||(Number.isSafeInteger(candidatePos.old_line)&&candidatePos.old_line>0))))throw new Error("invalid gitlab note position");
              if(candidate.author!=null&&(!candidate.author||typeof candidate.author!=="object"||Array.isArray(candidate.author)
                  ||(candidate.author.username!=null&&typeof candidate.author.username!=="string")))throw new Error("invalid gitlab note author");
            }
            var discussionSignature=JSON.stringify({resolvable:d.resolvable,resolved:d.resolved,notes:d.notes.map(function(note){
              var pos=(note&&note.position)||{},author=(note&&note.author)||{};
              return {id:note&&note.id,resolvable:note&&note.resolvable,resolved:note&&note.resolved,
                body:note&&note.body,author:author.username,new_path:pos.new_path,old_path:pos.old_path,
                new_line:pos.new_line,old_line:pos.old_line};
            })});
            if(Object.prototype.hasOwnProperty.call(seenThreads,d.id)){
              if(seenThreads[d.id]!==discussionSignature)throw new Error("conflicting duplicate gitlab discussion");
              continue;
            }
            seenThreads[d.id]=discussionSignature;
            var chosen=null;
            for(var z=0;z<d.notes.length;z++){var n=d.notes[z],nid=String(n.id);
              var npos=n.position||{},nauthor=n.author||{};
              var noteSignature=JSON.stringify({body:n.body,resolvable:n.resolvable,resolved:n.resolved,
                author:nauthor.username,new_path:npos.new_path,old_path:npos.old_path,
                new_line:npos.new_line,old_line:npos.old_line});
              if(Object.prototype.hasOwnProperty.call(seenNotes,nid)){
                throw new Error("duplicate gitlab note across discussions");
              }
              seenNotes[nid]=noteSignature;
              var resolvable=n.resolvable!=null?n.resolvable:d.resolvable;
              if(typeof resolvable!=="boolean")throw new Error("incomplete gitlab resolution state");
              if(resolvable===false)continue;
              var resolved=n.resolved!=null?n.resolved:d.resolved;
              if(typeof resolved!=="boolean")throw new Error("incomplete gitlab resolution state");
              if(chosen===null&&resolved===false)chosen=n;
            }
            if(chosen){var pos=chosen.position||{};
              out.push({threadId:String(d.id),replyTo:String(d.id),path:pos.new_path||pos.old_path||"",line:(pos.new_line!=null?pos.new_line:(pos.old_line!=null?pos.old_line:null)),body:chosen.body||"",author:((chosen.author||{}).username)||""});
            }
          }
        } else {throw new Error("unknown provider");}
      }catch(_){process.exitCode=1;return;}
      process.stdout.write(JSON.stringify(out));
    });'
}

_zensu_vcs_dry() {
  [ "${ZENSU_VCS_TEST:-}" = "1" ] && [ "${ZENSU_VCS_PRINT_ARGV:-}" = "1" ]
}

_zensu_vcs_clamp_diag() {
  local text="$1"
  text="$(printf '%s' "$text" | LC_ALL=C tr -d '\000-\010\013\014\016-\037\177')"
  if [ "${#text}" -gt 4000 ]; then
    text="${text:0:4000} [truncated]"
  fi
  printf '%s' "$text"
}

_zensu_vcs_report_failure() {
  local label="$1" rc="$2" stdout_text="$3" stderr_text="$4" detail=""
  detail="$stderr_text"
  if [ -n "$stdout_text" ]; then
    if [ -n "$detail" ]; then
      detail="$detail
$stdout_text"
    else
      detail="$stdout_text"
    fi
  fi
  if [ -n "$detail" ]; then
    printf 'zensu-vcs: %s failed (rc=%s): %s\n' "$label" "$rc" "$(_zensu_vcs_clamp_diag "$detail")" >&2
  else
    printf 'zensu-vcs: %s failed (rc=%s): no output on stdout or stderr\n' "$label" "$rc" >&2
  fi
}

_zensu_vcs_run() {
  local label="$1"; shift
  local err_file out rc
  if ! err_file="$(mktemp "${TMPDIR:-/tmp}/zensu-vcs-err.XXXXXXXX" 2>/dev/null)"; then
    out="$("$@")"; rc=$?
    [ "$rc" -eq 0 ] || { _zensu_vcs_report_failure "$label" "$rc" "$out" ""; return "$rc"; }
    printf '%s' "$out"
    return 0
  fi
  out="$("$@" 2>"$err_file")"; rc=$?
  if [ "$rc" -ne 0 ]; then
    _zensu_vcs_report_failure "$label" "$rc" "$out" "$(cat "$err_file" 2>/dev/null)"
    rm -f -- "$err_file"
    return "$rc"
  fi
  rm -f -- "$err_file"
  printf '%s' "$out"
}

_zensu_vcs_pr_state() {
  local provider="" id=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider) provider="${2:-}"; shift ;;
      --*) ;;
      *) [ -z "$id" ] && id="$1" ;;
    esac
    shift
  done
  [ -n "$provider" ] || return 1
  local argv host
  case "$provider" in
    github)
      host="$(_zensu_vcs_gh_host)" || return 1
      _zensu_vcs_gh_cmd "$host"
      argv=("${_zensu_vcs_gh_ctx_argv[@]}" pr view --json state -- "$id") ;;
    gitlab) argv=(glab mr view --output json -- "$id") ;;
    *) return 1 ;;
  esac
  if _zensu_vcs_dry; then printf '%s' "${argv[*]}"; return 0; fi
  local out
  out="$("${argv[@]}" 2>/dev/null)" || return 1
  printf '%s' "$out" | _zensu_vcs_map_state "$provider"
}

_zensu_vcs_locate_pr() {
  local provider="" num="" repoid="" seen_repoid=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider) provider="${2:-}"; shift ;;
      --repo-id) [ "$seen_repoid" -eq 0 ] && [ $# -ge 2 ] || return 1; repoid="$2"; seen_repoid=1; shift ;;
      --*) ;;
      *) [ -z "$num" ] && num="$1" ;;
    esac
    shift
  done
  [ -n "$provider" ] || return 1
  local argv host
  case "$provider" in
    github)
      [ "$seen_repoid" -eq 0 ] || _zensu_vcs_is_gh_repoid "$repoid" || return 1
      host="$(_zensu_vcs_gh_host)" || return 1
      _zensu_vcs_gh_cmd "$host"
      if [ -n "$repoid" ] && _zensu_vcs_is_num "$num"; then argv=("${_zensu_vcs_gh_argv[@]}" pr view -R "$host/$repoid" --json number,url,state,headRefName,baseRefName -- "$num")
      elif [ -n "$num" ]; then argv=("${_zensu_vcs_gh_ctx_argv[@]}" pr view --json number,url,state,headRefName,baseRefName -- "$num")
      else argv=("${_zensu_vcs_gh_ctx_argv[@]}" pr view --json number,url,state,headRefName,baseRefName); fi ;;
    gitlab)
      [ "$seen_repoid" -eq 0 ] || _zensu_vcs_is_gl_repoid "$repoid" || return 1
      if [ -n "$repoid" ] && _zensu_vcs_is_num "$num"; then argv=(glab api "projects/$repoid/merge_requests/$num")
      elif [ -n "$num" ]; then argv=(glab mr view --output json -- "$num")
      else argv=(glab mr view --output json); fi ;;
    *) return 1 ;;
  esac
  if _zensu_vcs_dry; then printf '%s' "${argv[*]}"; return 0; fi
  local out rc err="" err_file
  if err_file="$(mktemp "${TMPDIR:-/tmp}/zensu-vcs-err.XXXXXXXX" 2>/dev/null)"; then
    out="$("${argv[@]}" 2>"$err_file")"; rc=$?
    err="$(cat "$err_file" 2>/dev/null)"
    rm -f -- "$err_file"
  else
    out="$("${argv[@]}" 2>/dev/null)"; rc=$?
    if [ "$rc" -ne 0 ]; then
      err="$("${argv[@]}" 2>&1 >/dev/null)"
    fi
  fi
  if [ "$rc" -ne 0 ]; then
    if [ -z "$num" ] && _zensu_vcs_no_pr_message "$provider" "$err"; then return 3; fi
    _zensu_vcs_report_failure "locate-pr" "$rc" "" "$err"
    return 1
  fi
  printf '%s' "$out" | _zensu_vcs_normalize_pr "$provider"
}

_zensu_vcs_no_pr_message() {
  local message
  message="$(printf '%s' "${2:-}" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
  case "${1:-}:$message" in
    github:*"no pull requests found for branch"*) return 0 ;;
    gitlab:*"no open merge request available for"*) return 0 ;;
  esac
  return 1
}

_zensu_vcs_review_summary() {
  local provider="" repoid="" id=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider) provider="${2:-}"; shift ;;
      --repo-id)  repoid="${2:-}"; shift ;;
      --*) ;;
      *) [ -z "$id" ] && id="$1" ;;
    esac
    shift
  done
  [ -n "$provider" ] || return 1
  _zensu_vcs_is_num "$id" || return 1
  local argv=() detail_argv=() host
  case "$provider" in
    github)
      [ -z "$repoid" ] || _zensu_vcs_is_gh_repoid "$repoid" || return 1
      host="$(_zensu_vcs_gh_host)" || return 1
      _zensu_vcs_gh_cmd "$host"
      if [ -n "$repoid" ]; then
        argv=("${_zensu_vcs_gh_argv[@]}" pr view -R "$host/$repoid" --json reviewDecision,latestReviews -- "$id")
      else
        argv=("${_zensu_vcs_gh_ctx_argv[@]}" pr view --json reviewDecision,latestReviews -- "$id")
      fi ;;
    gitlab)
      _zensu_vcs_is_gl_repoid "$repoid" || return 1
      argv=(glab api "projects/$repoid/merge_requests/$id/approvals")
      detail_argv=(glab api "projects/$repoid/merge_requests/$id") ;;
    *) return 1 ;;
  esac
  if _zensu_vcs_dry; then
    printf '%s\n' "${argv[*]}"
    [ "${#detail_argv[@]}" -gt 0 ] && printf '%s\n' "${detail_argv[*]}"
    return 0
  fi
  local out detail=""
  out="$("${argv[@]}" 2>/dev/null)" || return 1
  if [ "${#detail_argv[@]}" -gt 0 ]; then
    detail="$("${detail_argv[@]}" 2>/dev/null)" || return 1
  fi
  { printf '%s' "$out"; printf '\0'; printf '%s' "$detail"; } | _zensu_vcs_normalize_review_summary "$provider"
}

_zensu_vcs_normalize_review_summary() {
  local provider="${1:-}"
  command -v node >/dev/null 2>&1 || return 1
  PROV="$provider" node -e '
    var s="";process.stdin.on("data",function(c){s+=c;});process.stdin.on("end",function(){
      var p=process.env.PROV,cut=s.indexOf("\u0000"),head=cut<0?s:s.slice(0,cut),tail=cut<0?"":s.slice(cut+1),o;
      function obj(v){if(!v||typeof v!=="object"||Array.isArray(v))throw new Error();return v;}
      try{
        if(p==="github"){
          var j=obj(JSON.parse(head)),d=j.reviewDecision==null?"":j.reviewDecision,r=j.latestReviews==null?[]:j.latestReviews;
          if(typeof d!=="string"||!Array.isArray(r))throw new Error();
          var states=r.map(function(x){obj(x);if(typeof x.state!=="string")throw new Error();return x.state;});
          var changes=d==="CHANGES_REQUESTED"||(d!=="APPROVED"&&states.indexOf("CHANGES_REQUESTED")>=0);
          var approved=!changes&&(d==="APPROVED"||(d===""&&states.indexOf("APPROVED")>=0));
          var reviewed=approved||changes||states.some(function(x){return x==="APPROVED"||x==="CHANGES_REQUESTED"||x==="COMMENTED";});
          o={reviewed:reviewed,approved:approved,changesRequested:changes};
        } else if(p==="gitlab"){
          var a=obj(JSON.parse(head)),m=obj(JSON.parse(tail));
          if(typeof a.approved!=="boolean"||!Array.isArray(a.approved_by)
              ||(m.detailed_merge_status!=null&&typeof m.detailed_merge_status!=="string"))throw new Error();
          var asked=m.detailed_merge_status==="requested_changes",count=a.approved_by.length;
          o={reviewed:count>0||asked,approved:a.approved&&count>0&&!asked,changesRequested:asked};
        } else throw new Error();
      }catch(_){process.exit(1);return;}
      process.stdout.write(JSON.stringify(o));
    });'
}

_zensu_vcs_conventions() {
  local repo="." provider="" template="" has_template=false
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo)     repo="${2:-.}"; shift ;;
      --provider) provider="${2:-}"; shift ;;
      --template) template="${2:-}"; has_template=true; shift ;;
      *) ;;
    esac
    shift
  done
  command -v node >/dev/null 2>&1 || return 1
  [ -n "$provider" ] || provider="$(_zensu_vcs_detect --repo "$repo" | sed -n 's/^provider=//p')"
  case "$provider" in github|gitlab|unknown) ;; *) return 1 ;; esac
  local lib module native_module native_repo
  lib="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P)" || return 1
  module="$lib/repo-conventions-v1.js"
  [ -f "$module" ] || return 1
  native_module="$(_zensu_vcs_native_node_path "$module")" || return 1
  native_repo="$(_zensu_vcs_native_node_path "$repo")" || return 1
  if [ "$has_template" = true ]; then
    node "$native_module" --repo "$native_repo" --provider "$provider" --template "$template"
  else
    node "$native_module" --repo "$native_repo" --provider "$provider"
  fi
}

_zensu_vcs_fetch_threads() {
  local provider="" repoid="" id=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider) provider="${2:-}"; shift ;;
      --repo-id)  repoid="${2:-}"; shift ;;
      --*) ;;
      *) [ -z "$id" ] && id="$1" ;;
    esac
    shift
  done
  [ -n "$provider" ] || return 1
  _zensu_vcs_is_num "$id" || return 1
  local argv host
  case "$provider" in
    github)
      _zensu_vcs_is_gh_repoid "$repoid" || return 1
      host="$(_zensu_vcs_gh_host)" || return 1
      local owner="${repoid%%/*}" name="${repoid#*/}"
      local q='query($owner:String!,$name:String!,$num:Int!,$endCursor:String){repository(owner:$owner,name:$name){pullRequest(number:$num){reviewThreads(first:100,after:$endCursor){nodes{id isResolved comments(first:1){nodes{databaseId body path line author{login}}}}pageInfo{hasNextPage endCursor}}}}}'
      _zensu_vcs_gh_cmd "$host"
      argv=("${_zensu_vcs_gh_argv[@]}" api graphql --paginate --slurp -f query="$q" -f owner="$owner" -f name="$name" -F num="$id" --hostname "$host") ;;
    gitlab)
      _zensu_vcs_is_gl_repoid "$repoid" || return 1
      argv=(glab api --paginate --output json "projects/$repoid/merge_requests/$id/discussions") ;;
    *) return 1 ;;
  esac
  if _zensu_vcs_dry; then printf '%s' "${argv[*]}"; return 0; fi
  local out rc
  out="$("${argv[@]}" 2>/dev/null)"; rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  printf '%s' "$out" | _zensu_vcs_normalize_threads "$provider"
}

_zensu_vcs_resolve_thread() {
  local provider="" repoid="" reply="" id="" thread_id="" reply_to=""
  local pos=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider) provider="${2:-}"; shift ;;
      --repo-id)  repoid="${2:-}"; shift ;;
      --reply)    reply="${2:-}"; shift ;;
      --*) ;;
      *)
        case "$pos" in
          0) id="$1" ;;
          1) thread_id="$1" ;;
          2) reply_to="$1" ;;
        esac
        pos=$((pos + 1)) ;;
    esac
    shift
  done
  [ -n "$provider" ] || return 1
  [ -n "$reply_to" ] || reply_to="$thread_id"
  _zensu_vcs_is_num "$id" || return 1
  _zensu_vcs_is_id "$thread_id" || return 1
  _zensu_vcs_is_id "$reply_to" || return 1
  local reply_argv=() resolve_argv=() reply_endpoint="" host
  case "$provider" in
    github)
      _zensu_vcs_is_gh_repoid "$repoid" || return 1
      host="$(_zensu_vcs_gh_host)" || return 1
      local owner="${repoid%%/*}" name="${repoid#*/}"
      _zensu_vcs_gh_cmd "$host"
      [ -n "$reply" ] && reply_argv=("${_zensu_vcs_gh_argv[@]}" api "repos/$owner/$name/pulls/$id/comments/$reply_to/replies" -f body="$reply" --hostname "$host")
      local m='mutation($t:ID!){resolveReviewThread(input:{threadId:$t}){thread{id}}}'
      resolve_argv=("${_zensu_vcs_gh_argv[@]}" api graphql -f query="$m" -f t="$thread_id" --hostname "$host") ;;
    gitlab)
      _zensu_vcs_is_gl_repoid "$repoid" || return 1
      [ -n "$reply" ] && reply_endpoint="projects/$repoid/merge_requests/$id/discussions/$thread_id/notes"
      resolve_argv=(glab api --method PUT "projects/$repoid/merge_requests/$id/discussions/$thread_id?resolved=true") ;;
    *) return 1 ;;
  esac
  if [ -n "$reply_endpoint" ]; then
    local reply_json
    reply_json="$(REPLY_BODY="$reply" node -e 'process.stdout.write(JSON.stringify({body:process.env.REPLY_BODY}))')" || return 1
    printf '%s' "$reply_json" \
      | _zensu_vcs_gitlab_post_json 'resolve-thread reply (glab api discussion notes)' "$reply_endpoint" || return 1
  fi
  if _zensu_vcs_dry; then
    [ "${#reply_argv[@]}" -gt 0 ] && printf '%s\n' "${reply_argv[*]}"
    printf '%s\n' "${resolve_argv[*]}"
    return 0
  fi
  [ "${#reply_argv[@]}" -gt 0 ] && { "${reply_argv[@]}" >/dev/null 2>&1 || return 1; }
  "${resolve_argv[@]}" >/dev/null 2>&1
}

_zensu_vcs_json_field() {
  local field="${1:-}"
  command -v node >/dev/null 2>&1 || return 1
  FIELD="$field" node -e '
    var s="";process.stdin.on("data",function(c){s+=c;});process.stdin.on("end",function(){
      var v="";try{var j=JSON.parse(s);if(!j||typeof j!=="object"||Array.isArray(j))throw new Error();v=j[process.env.FIELD];if(v!==null&&typeof v==="object")throw new Error();}catch(_){process.exit(1);return;}
      process.stdout.write(v==null?"":String(v));
    });'
}

_zensu_vcs_json_http_url_field() {
  local field="${1:-}"
  command -v node >/dev/null 2>&1 || return 1
  FIELD="$field" node -e '
    var s="";process.stdin.on("data",function(c){s+=c;});process.stdin.on("end",function(){
      var v;try{var j=JSON.parse(s);if(!j||typeof j!=="object"||Array.isArray(j))throw new Error();v=j[process.env.FIELD];
        if(typeof v!=="string"||/[\s\u0000-\u001f\u007f]/.test(v))throw new Error();var u=new URL(v);
        if(!["http:","https:"].includes(u.protocol)||!u.hostname||u.username||u.password)throw new Error();
      }catch(_){process.exit(1);return;}process.stdout.write(v);
    });'
}

_zensu_vcs_normalize_scout() {
  local provider="${1:-}"
  command -v node >/dev/null 2>&1 || return 1
  PROV="$provider" node -e '
    var s="";process.stdin.on("data",function(c){s+=c;});process.stdin.on("end",function(){
      var o={id:"",url:"",state:"",title:"",body:"",base:"",head:"",author:"",labels:[]},p=process.env.PROV;
      function id(v){if((Number.isSafeInteger(v)&&v>0)||(typeof v==="string"&&/^[1-9][0-9]*$/.test(v)&&Number.isSafeInteger(Number(v))))return String(v);throw new Error();}
      function text(v,empty,max){if(typeof v!=="string"||(!empty&&!v)||v.length>(max||65536)||/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/.test(v))throw new Error();return v;}
      function branch(v){v=text(v,false);if(v.length>1024||/[\u0000-\u001f\u007f]/.test(v))throw new Error();return v;}
      function url(v){if(typeof v!=="string"||/[\s\u0000-\u001f\u007f]/.test(v))throw new Error();var u=new URL(v);if(!["http:","https:"].includes(u.protocol)||!u.hostname||u.username||u.password)throw new Error();return v;}
      function author(v,key){if(v==null)return "";if(!v||typeof v!=="object"||Array.isArray(v))throw new Error();if(v[key]==null)return "";return text(v[key],true);}
      function labels(v,gitlab){if(!Array.isArray(v))throw new Error();return v.map(function(l){
        if(gitlab&&typeof l==="string")return text(l,false);
        if(!l||typeof l!=="object"||Array.isArray(l))throw new Error();return text(l.name,false);
      });}
      try{var j=JSON.parse(s);if(!j||typeof j!=="object"||Array.isArray(j))throw new Error();
        if(p==="github"){
          o.id=id(j.number);o.url=url(j.url);o.state=text(j.state,false);o.title=text(j.title,false);o.body=j.body==null?"":text(j.body,true,65536);
          o.base=branch(j.baseRefName);o.head=branch(j.headRefName);o.author=author(j.author,"login");o.labels=labels(j.labels,false);
        } else if(p==="gitlab"){
          o.id=id(j.iid);o.url=url(j.web_url);o.state=text(j.state,false);o.title=text(j.title,false);o.body=j.description==null?"":text(j.description,true,1048576);
          o.base=branch(j.target_branch);o.head=branch(j.source_branch);o.author=author(j.author,"username");o.labels=labels(j.labels,true);
        }
        else throw new Error();
      }catch(_){process.exit(1);return;}
      var st=String(o.state).toLowerCase();
      if(st==="merged")o.state="MERGED";else if(st==="closed")o.state="CLOSED";else if(st==="open"||st==="opened"||st==="locked")o.state="OPEN";else{process.exit(1);return;}
      process.stdout.write(JSON.stringify(o));
    });'
}

_zensu_vcs_normalize_diff_refs() {
  local provider="${1:-}"
  command -v node >/dev/null 2>&1 || return 1
  PROV="$provider" node -e '
    var s="";process.stdin.on("data",function(c){s+=c;});process.stdin.on("end",function(){
      var o={base_sha:"",start_sha:"",head_sha:""},p=process.env.PROV;
      try{var j=JSON.parse(s);if(!j||typeof j!=="object"||Array.isArray(j))throw new Error();
        var hex=/^[0-9a-fA-F]{7,64}$/;
        if(p==="github"){if(typeof j.headRefOid!=="string"||!hex.test(j.headRefOid))throw new Error();o.head_sha=j.headRefOid.toLowerCase();}
        else if(p==="gitlab"){var d=j.diff_refs;if(!d||typeof d!=="object"||Array.isArray(d)
          ||typeof d.base_sha!=="string"||typeof d.start_sha!=="string"||typeof d.head_sha!=="string"
          ||!hex.test(d.base_sha)||!hex.test(d.start_sha)||!hex.test(d.head_sha))throw new Error();
          o.base_sha=d.base_sha.toLowerCase();o.start_sha=d.start_sha.toLowerCase();o.head_sha=d.head_sha.toLowerCase();}
        else throw new Error();
      }catch(_){process.exit(1);return;}
      process.stdout.write(JSON.stringify(o));
    });'
}

_zensu_vcs_scout_pr() {
  local provider="" num=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider) provider="${2:-}"; shift ;;
      --repo-id)  shift ;;
      --*) ;;
      *) [ -z "$num" ] && num="$1" ;;
    esac
    shift
  done
  [ -n "$provider" ] || return 1
  [ -z "$num" ] || _zensu_vcs_is_num "$num" || return 1
  local argv host
  case "$provider" in
    github)
      host="$(_zensu_vcs_gh_host)" || return 1
      _zensu_vcs_gh_cmd "$host"
      if [ -n "$num" ]; then argv=("${_zensu_vcs_gh_ctx_argv[@]}" pr view --json number,url,state,title,body,headRefName,baseRefName,author,labels -- "$num")
      else argv=("${_zensu_vcs_gh_ctx_argv[@]}" pr view --json number,url,state,title,body,headRefName,baseRefName,author,labels); fi ;;
    gitlab)
      if [ -n "$num" ]; then argv=(glab mr view --output json -- "$num")
      else argv=(glab mr view --output json); fi ;;
    *) return 1 ;;
  esac
  if _zensu_vcs_dry; then printf '%s' "${argv[*]}"; return 0; fi
  local out
  out="$("${argv[@]}" 2>/dev/null)" || return 1
  printf '%s' "$out" | _zensu_vcs_normalize_scout "$provider"
}

_zensu_vcs_fetch_pr_ref() {
  local provider="" id=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider) provider="${2:-}"; shift ;;
      --repo-id)  shift ;;
      --*) ;;
      *) [ -z "$id" ] && id="$1" ;;
    esac
    shift
  done
  [ -n "$provider" ] || return 1
  _zensu_vcs_is_num "$id" || return 1
  case "$provider" in
    github) printf 'pull/%s/head' "$id" ;;
    gitlab) printf 'merge-requests/%s/head' "$id" ;;
    *) return 1 ;;
  esac
}

_zensu_vcs_diff_refs() {
  local provider="" repoid="" id=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider) provider="${2:-}"; shift ;;
      --repo-id)  repoid="${2:-}"; shift ;;
      --*) ;;
      *) [ -z "$id" ] && id="$1" ;;
    esac
    shift
  done
  [ -n "$provider" ] || return 1
  [ -z "$id" ] || _zensu_vcs_is_num "$id" || return 1
  local argv host
  case "$provider" in
    github)
      host="$(_zensu_vcs_gh_host)" || return 1
      _zensu_vcs_gh_cmd "$host"
      if [ -n "$id" ]; then argv=("${_zensu_vcs_gh_ctx_argv[@]}" pr view --json headRefOid -- "$id")
      else argv=("${_zensu_vcs_gh_ctx_argv[@]}" pr view --json headRefOid); fi ;;
    gitlab)
      _zensu_vcs_is_num "$id" || return 1
      _zensu_vcs_is_gl_repoid "$repoid" || return 1
      argv=(glab api "projects/$repoid/merge_requests/$id") ;;
    *) return 1 ;;
  esac
  if _zensu_vcs_dry; then printf '%s' "${argv[*]}"; return 0; fi
  local out
  out="$("${argv[@]}" 2>/dev/null)" || return 1
  printf '%s' "$out" | _zensu_vcs_normalize_diff_refs "$provider"
}

_zensu_vcs_snapshot_review_payload() {
  local source_file="${1:-}" snapshot_file="${2:-}"
  command -v node >/dev/null 2>&1 || return 1
  [ -n "$source_file" ] && [ -n "$snapshot_file" ] || return 1
  local native_source_file native_snapshot_file
  native_source_file="$(_zensu_vcs_native_node_path "$source_file")" || return 1
  native_snapshot_file="$(_zensu_vcs_native_node_path "$snapshot_file")" || return 1
  SOURCE_FILE="$native_source_file" SNAPSHOT_FILE="$native_snapshot_file" node -e '
    const fs=require("fs"),crypto=require("crypto"),max=8*1024*1024;
    const source=process.env.SOURCE_FILE,snapshot=process.env.SNAPSHOT_FILE;
    const privateMode=stat=>process.platform==="win32"||(stat.mode&0o777)===0o600;
    let before,sourceFd,opened,after,data,target,targetFd,targetOpened;
    try{
      before=fs.lstatSync(source);
      if(!before.isFile()||before.isSymbolicLink()||before.nlink!==1||before.size>max)process.exit(1);
      sourceFd=fs.openSync(source,fs.constants.O_RDONLY|(process.platform!=="win32"&&Number.isInteger(fs.constants.O_NOFOLLOW)?fs.constants.O_NOFOLLOW:0));
      opened=fs.fstatSync(sourceFd);
      if(!opened.isFile()||opened.nlink!==1||opened.dev!==before.dev||opened.ino!==before.ino||opened.size>max)process.exit(1);
      data=fs.readFileSync(sourceFd);after=fs.fstatSync(sourceFd);fs.closeSync(sourceFd);sourceFd=undefined;
      if(data.length>max||after.size!==opened.size||after.mtimeMs!==opened.mtimeMs||after.ctimeMs!==opened.ctimeMs)process.exit(1);
      target=fs.lstatSync(snapshot);
      if(!target.isFile()||target.isSymbolicLink()||target.nlink!==1)process.exit(1);
      targetFd=fs.openSync(snapshot,fs.constants.O_WRONLY|(process.platform!=="win32"&&Number.isInteger(fs.constants.O_NOFOLLOW)?fs.constants.O_NOFOLLOW:0));
      targetOpened=fs.fstatSync(targetFd);
      if(!targetOpened.isFile()||targetOpened.nlink!==1||targetOpened.dev!==target.dev||targetOpened.ino!==target.ino)process.exit(1);
      fs.ftruncateSync(targetFd,0);fs.fchmodSync(targetFd,0o600);fs.writeFileSync(targetFd,data);fs.fsyncSync(targetFd);
      const targetAfter=fs.fstatSync(targetFd);fs.closeSync(targetFd);targetFd=undefined;
      const targetFinal=fs.lstatSync(snapshot);
      if(targetAfter.dev!==targetOpened.dev||targetAfter.ino!==targetOpened.ino||targetAfter.nlink!==1
          ||targetAfter.size!==data.length||targetFinal.dev!==targetOpened.dev||targetFinal.ino!==targetOpened.ino
          ||!targetFinal.isFile()||targetFinal.isSymbolicLink()||targetFinal.nlink!==1
          ||!privateMode(targetFinal)||targetFinal.size!==data.length)process.exit(1);
      process.stdout.write(crypto.createHash("sha256").update(data).digest("hex"));
    }catch(_){if(sourceFd!==undefined){try{fs.closeSync(sourceFd);}catch(__){}}if(targetFd!==undefined){try{fs.closeSync(targetFd);}catch(__){}}process.exit(1);}
  ' 2>/dev/null
}

_zensu_vcs_review_payload_meta() {
  local provider="${1:-}" payload="${2:-}" head="${3:-}" operation_key="${4:-}" \
    expected_raw_digest="${5:-}"
  command -v node >/dev/null 2>&1 || return 1
  case "$provider" in github|gitlab) ;; *) return 1 ;; esac
  [ -f "$payload" ] || return 1
  [ -n "$operation_key" ] || return 1
  [ -z "$expected_raw_digest" ] || { [ "${#expected_raw_digest}" -eq 64 ] \
    && case "$expected_raw_digest" in *[!0-9a-f]*) false ;; *) true ;; esac; } || return 1
  local native_payload
  native_payload="$(_zensu_vcs_native_node_path "$payload")" || return 1
  PROVIDER="$provider" PAYLOAD="$native_payload" HEAD_SHA="$head" OPERATION_KEY="$operation_key" \
    EXPECTED_RAW_DIGEST="$expected_raw_digest" node -e '
    var fs=require("fs"),crypto=require("crypto"),fd;
    function fail(){if(fd!==undefined){try{fs.closeSync(fd);}catch(_){}}process.exit(1);}
    function digest(s){return crypto.createHash("sha256").update(s).digest("hex");}
    function canonical(v){
      if(v===null||typeof v==="string"||typeof v==="boolean")return JSON.stringify(v);
      if(typeof v==="number")return isFinite(v)?JSON.stringify(v):fail();
      if(Array.isArray(v))return "["+v.map(canonical).join(",")+"]";
      if(typeof v==="object")return "{"+Object.keys(v).sort().map(function(k){return JSON.stringify(k)+":"+canonical(v[k]);}).join(",")+"}";
      fail();
    }
    function secureRead(path,max){
      var before,opened,after,final,data;
      try{
        before=fs.lstatSync(path);
        if(!before.isFile()||before.isSymbolicLink()||before.nlink!==1||before.size<1||before.size>max)fail();
        fd=fs.openSync(path,fs.constants.O_RDONLY|(process.platform!=="win32"&&Number.isInteger(fs.constants.O_NOFOLLOW)?fs.constants.O_NOFOLLOW:0));opened=fs.fstatSync(fd);
        if(!opened.isFile()||opened.nlink!==1||opened.dev!==before.dev||opened.ino!==before.ino||opened.size!==before.size)fail();
        data=fs.readFileSync(fd);after=fs.fstatSync(fd);fs.closeSync(fd);fd=undefined;final=fs.lstatSync(path);
        if(data.length!==opened.size||after.dev!==opened.dev||after.ino!==opened.ino||after.nlink!==1
            ||after.size!==opened.size||after.mtimeMs!==opened.mtimeMs||after.ctimeMs!==opened.ctimeMs
            ||final.dev!==opened.dev||final.ino!==opened.ino||!final.isFile()||final.isSymbolicLink()
            ||final.nlink!==1||final.size!==opened.size)fail();
        return data;
      }catch(_){fail();}
    }
    var head=String(process.env.HEAD_SHA||"").toLowerCase();
    var op=String(process.env.OPERATION_KEY||"");
    var unsafeText=/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/;
    if(!/^[0-9a-f]{7,64}$/.test(head)||!op||op.length>256||/[\u0000-\u001f\u007f]/.test(op))fail();
    var bytes=secureRead(process.env.PAYLOAD,8*1024*1024);
    if(process.env.EXPECTED_RAW_DIGEST&&digest(bytes)!==process.env.EXPECTED_RAW_DIGEST)fail();
    var p;try{p=JSON.parse(bytes.toString("utf8"));}catch(_){fail();}
    if(!p||Array.isArray(p)||typeof p!=="object")fail();
    if(!Object.keys(p).every(function(k){return ["body","event","comments","commit_id"].includes(k);}))fail();
    if(typeof p.body!=="string"||unsafeText.test(p.body)||!["COMMENT","APPROVE","REQUEST_CHANGES"].includes(p.event)||p.body.indexOf("zensu-review:v1")>=0)fail();
    if(p.commit_id!=null&&(typeof p.commit_id!=="string"||p.commit_id.toLowerCase()!==head))fail();
    var comments=p.comments==null?[]:p.comments;if(!Array.isArray(comments))fail();
    comments.forEach(function(c){
      if(!c||Array.isArray(c)||typeof c!=="object"||typeof c.body!=="string"||unsafeText.test(c.body)||c.body.indexOf("zensu-review:v1")>=0)fail();
      if(!Object.keys(c).every(function(k){return ["body","path","line","side","start_line","start_side"].includes(k);}))fail();
      if(typeof c.path!=="string"||!c.path||/[\u0000-\u001f\u007f]/.test(c.path)||c.path.indexOf("zensu-review:v1")>=0)fail();
      if(c.side!=null&&c.side!=="LEFT"&&c.side!=="RIGHT")fail();
      if(c.line!=null&&(!Number.isSafeInteger(c.line)||c.line<1))fail();
      var hasStartLine=c.start_line!=null,hasStartSide=c.start_side!=null;
      if(hasStartLine!==hasStartSide)fail();
      if(hasStartLine&&(!Number.isSafeInteger(c.start_line)||c.start_line<1||c.start_line>c.line
          ||(c.start_side!=="LEFT"&&c.start_side!=="RIGHT")||c.start_side!==c.side))fail();
      if(process.env.PROVIDER==="github"&&(!Number.isSafeInteger(c.line)||c.line<1||(c.side!=="LEFT"&&c.side!=="RIGHT")))fail();
      if(process.env.PROVIDER==="gitlab"&&(hasStartLine||hasStartSide))fail();
    });
    var n=process.env.PROVIDER==="github"?1:comments.length+1;if(n>999999)fail();
    var od=digest(op),pd=digest(canonical(p));
    var marker="<!-- zensu-review:v1:"+od+":"+pd+":"+head+":"+n+":part=1/"+n+" -->";
    process.stdout.write(JSON.stringify({opDigest:od,payloadDigest:pd,headSha:head,partCount:n,marker:marker}));
  '
}

_zensu_vcs_review_marker() {
  local op_digest="${1:-}" payload_digest="${2:-}" head="${3:-}" part_count="${4:-}" part="${5:-}"
  [ "${#op_digest}" -eq 64 ] && [ "${#payload_digest}" -eq 64 ] || return 1
  case "$op_digest$payload_digest" in *[!0-9a-f]*) return 1 ;; esac
  [ "${#head}" -ge 7 ] && [ "${#head}" -le 64 ] || return 1
  case "$head" in *[!0-9a-f]*) return 1 ;; esac
  _zensu_vcs_is_num "$part_count" || return 1
  _zensu_vcs_is_num "$part" || return 1
  [ "$part_count" -gt 0 ] && [ "$part_count" -le 999999 ] && [ "$part" -gt 0 ] && [ "$part" -le "$part_count" ] || return 1
  printf '<!-- zensu-review:v1:%s:%s:%s:%s:part=%s/%s -->' "$op_digest" "$payload_digest" "$head" "$part_count" "$part" "$part_count"
}

_zensu_vcs_review_inventory() {
  local provider="${1:-}" op_digest="${2:-}" payload_digest="${3:-}" head="${4:-}" part_count="${5:-}"
  local expected_manifest="${6:-}" publisher_id="${7:-}" expected_manifest_digest="${8:-}"
  command -v node >/dev/null 2>&1 || return 1
  case "$provider" in github|gitlab) ;; *) return 1 ;; esac
  [ -z "$expected_manifest" ] || [ -f "$expected_manifest" ] || return 1
  local native_expected_manifest=""
  if [ -n "$expected_manifest" ]; then
    native_expected_manifest="$(_zensu_vcs_native_node_path "$expected_manifest")" || return 1
  fi
  PROVIDER="$provider" OP_DIGEST="$op_digest" PAYLOAD_DIGEST="$payload_digest" HEAD_SHA="$head" PART_COUNT="$part_count" \
    EXPECTED_MANIFEST="$native_expected_manifest" PUBLISHER_ID="$publisher_id" \
    EXPECTED_MANIFEST_DIGEST="$expected_manifest_digest" node -e '
    var s="";process.stdin.on("data",function(c){s+=c;});process.stdin.on("end",function(){
      function fail(){process.exit(1);}
      function privateMode(stat){return process.platform==="win32"||(stat.mode&0o777)===0o600;}
      var op=process.env.OP_DIGEST||"",pd=process.env.PAYLOAD_DIGEST||"",head=String(process.env.HEAD_SHA||"").toLowerCase();
      var n=Number(process.env.PART_COUNT||"");
      if(!/^[0-9a-f]{64}$/.test(op)||!/^[0-9a-f]{64}$/.test(pd)||!/^[0-9a-f]{7,64}$/.test(head)||!Number.isSafeInteger(n)||n<1||n>999999)fail();
      var j;try{j=JSON.parse(s);}catch(_){fail();}
      var records=[],seenIds={},seenDiscussions={},seenDiscussionNotes={};
      function canonical(v){
        if(v===null||typeof v==="string"||typeof v==="boolean")return JSON.stringify(v);
        if(typeof v==="number")return isFinite(v)?JSON.stringify(v):fail();
        if(Array.isArray(v))return "["+v.map(canonical).join(",")+"]";
        if(typeof v==="object")return "{"+Object.keys(v).sort().map(function(k){return JSON.stringify(k)+":"+canonical(v[k]);}).join(",")+"}";
        fail();
      }
      var expectedByPart=null,publisher=null,manifestPath=process.env.EXPECTED_MANIFEST||"";
      var manifestDigest=process.env.EXPECTED_MANIFEST_DIGEST||"";
      if((manifestPath&&(!process.env.PUBLISHER_ID||!manifestDigest))
          ||(!manifestPath&&(process.env.PUBLISHER_ID||manifestDigest)))fail();
      if(manifestPath){
        if(process.env.PROVIDER!=="gitlab"||!/^[1-9][0-9]*$/.test(process.env.PUBLISHER_ID)
            ||!Number.isSafeInteger(Number(process.env.PUBLISHER_ID))
            ||!/^[a-f0-9]{64}$/.test(manifestDigest))fail();
        publisher=String(Number(process.env.PUBLISHER_ID));
        var manifest,fd,data;try{
          var fs=require("fs"),crypto=require("crypto"),before=fs.lstatSync(manifestPath);
          if(!before.isFile()||before.isSymbolicLink()||before.nlink!==1
              ||!privateMode(before)||before.size<1||before.size>16*1024*1024)fail();
          fd=fs.openSync(manifestPath,fs.constants.O_RDONLY|(process.platform!=="win32"&&Number.isInteger(fs.constants.O_NOFOLLOW)?fs.constants.O_NOFOLLOW:0));
          var opened=fs.fstatSync(fd);
          if(!opened.isFile()||opened.nlink!==1||!privateMode(opened)
              ||opened.dev!==before.dev||opened.ino!==before.ino||opened.size!==before.size)fail();
          data=fs.readFileSync(fd);var after=fs.fstatSync(fd);fs.closeSync(fd);fd=undefined;
          var final=fs.lstatSync(manifestPath);
          if(data.length!==opened.size||after.dev!==opened.dev||after.ino!==opened.ino
              ||after.nlink!==1||after.size!==opened.size||after.mtimeMs!==opened.mtimeMs
              ||after.ctimeMs!==opened.ctimeMs||final.dev!==opened.dev||final.ino!==opened.ino
              ||!final.isFile()||final.isSymbolicLink()||final.nlink!==1
              ||crypto.createHash("sha256").update(data).digest("hex")!==manifestDigest)fail();
          manifest=JSON.parse(data.toString("utf8"));
        }catch(_){if(fd!==undefined){try{require("fs").closeSync(fd);}catch(__){}}fail();}
        if(!manifest||Array.isArray(manifest)||typeof manifest!=="object"
            ||JSON.stringify(Object.keys(manifest).sort())!==JSON.stringify(["parts"])
            ||!Array.isArray(manifest.parts)||manifest.parts.length!==n)fail();
        expectedByPart={};
        manifest.parts.forEach(function(part){
          if(!part||Array.isArray(part)||typeof part!=="object"
              ||JSON.stringify(Object.keys(part).sort())!==JSON.stringify(["body","kind","part","position"])
              ||!Number.isSafeInteger(part.part)||part.part<1||part.part>n||expectedByPart[part.part]
              ||typeof part.body!=="string"||!["summary","position","general"].includes(part.kind))fail();
          if((part.kind==="position")!==!!part.position
              ||(part.position!==null&&(Array.isArray(part.position)||typeof part.position!=="object")))fail();
          expectedByPart[part.part]=part;
        });
        for(var ep=1;ep<=n;ep++)if(!expectedByPart[ep])fail();
      }
      function positiveId(value){
        if((Number.isSafeInteger(value)&&value>0)||(typeof value==="string"&&/^[1-9][0-9]*$/.test(value)&&Number.isSafeInteger(Number(value))))return String(Number(value));
        fail();
      }
      function normalizedPosition(position){
        if(position===null)return null;
        if(!position||typeof position!=="object"||Array.isArray(position))fail();
        return {position_type:position.position_type,base_sha:position.base_sha,start_sha:position.start_sha,
          head_sha:position.head_sha,old_path:position.old_path,new_path:position.new_path,
          old_line:position.old_line==null?null:position.old_line,new_line:position.new_line==null?null:position.new_line};
      }
      function gitlabNoteMeta(note){
        if(!Object.prototype.hasOwnProperty.call(note,"type")
            ||!(note.type===null||typeof note.type==="string"))fail();
        var position=Object.prototype.hasOwnProperty.call(note,"position")?note.position:null;
        if(position!=null&&(!position||typeof position!=="object"||Array.isArray(position)))fail();
        if(note.type!=="DiffNote"&&position!=null)fail();
        var authorId=null;
        if(Object.prototype.hasOwnProperty.call(note,"author")){
          if(!note.author||typeof note.author!=="object"||Array.isArray(note.author)
              ||!Object.prototype.hasOwnProperty.call(note.author,"id"))fail();
          authorId=positiveId(note.author.id);
        }
        return {type:note.type,position:position,positionKey:canonical(position),authorId:authorId};
      }
      function validGitlabInline(record){
        if(record.noteType==="DiscussionNote")return record.position===null;
        if(record.noteType!=="DiffNote"||!record.position)return false;
        var p=record.position,hex=/^[0-9a-f]{7,64}$/;
        function line(v){return v==null||(Number.isSafeInteger(v)&&v>0);}
        return p.position_type==="text"&&typeof p.base_sha==="string"&&hex.test(p.base_sha)
          &&typeof p.start_sha==="string"&&hex.test(p.start_sha)
          &&typeof p.head_sha==="string"&&p.head_sha===head
          &&typeof p.old_path==="string"&&p.old_path.length>0
          &&typeof p.new_path==="string"&&p.new_path.length>0
          &&line(p.old_line)&&line(p.new_line)&&(p.old_line!=null||p.new_line!=null);
      }
      function add(id,body,url,kind,meta){
        if(process.env.PROVIDER==="github"){
          if(typeof id!=="string"||!id)fail();
        }else{
          if(!((Number.isSafeInteger(id)&&id>0)||(typeof id==="string"&&/^[1-9][0-9]*$/.test(id)&&Number.isSafeInteger(Number(id)))))fail();
        }
        id=String(id);if(typeof body!=="string")fail();
        if(url==null||url==="")url="";
        else {try{if(typeof url!=="string"||/[\s\u0000-\u001f\u007f]/.test(url))fail();var parsedUrl=new URL(url);
          if(!["http:","https:"].includes(parsedUrl.protocol)||!parsedUrl.hostname||parsedUrl.username||parsedUrl.password)fail();}catch(_){fail();}}
        if(process.env.PROVIDER==="github"&&!url)fail();
        if(Object.prototype.hasOwnProperty.call(seenIds,id)){
          var prev=seenIds[id];if(prev.body!==body||(prev.url&&url&&prev.url!==url))fail();
          if(process.env.PROVIDER==="gitlab"
              &&(prev.noteType!==meta.type||prev.positionKey!==meta.positionKey||prev.authorId!==meta.authorId))fail();
          if(!prev.url&&url)prev.url=url;prev.kinds[kind]=true;return;
        }
        var record={body:body,url:url,kinds:{}};
        if(process.env.PROVIDER==="gitlab"){
          record.noteType=meta.type;record.position=meta.position;record.positionKey=meta.positionKey;record.authorId=meta.authorId;
        }
        record.kinds[kind]=true;seenIds[id]=record;records.push(record);
      }
      if(process.env.PROVIDER==="github"){
        var pages=Array.isArray(j)?j:[j];if(!pages.length)fail();
        for(var p=0;p<pages.length;p++){
          if(pages[p]&&Object.prototype.hasOwnProperty.call(pages[p],"errors")
              && (!Array.isArray(pages[p].errors)||pages[p].errors.length>0))fail();
          var reviews=pages[p]&&pages[p].data&&pages[p].data.repository&&pages[p].data.repository.pullRequest&&pages[p].data.repository.pullRequest.reviews;
          if(!reviews||!Array.isArray(reviews.nodes)||!reviews.pageInfo||typeof reviews.pageInfo.hasNextPage!=="boolean")fail();
          if(p<pages.length-1){if(reviews.pageInfo.hasNextPage!==true||typeof reviews.pageInfo.endCursor!=="string"||!reviews.pageInfo.endCursor)fail();}
          else if(reviews.pageInfo.hasNextPage!==false)fail();
          for(var r=0;r<reviews.nodes.length;r++){var rv=reviews.nodes[r]||{};add(rv.id,rv.body,rv.url,"review");}
        }
      }else{
        if(!j||Array.isArray(j)||typeof j!=="object"||!("notes" in j)||!("discussions" in j))fail();
        function flatten(v){if(!Array.isArray(v))fail();var out=[];for(var i=0;i<v.length;i++){if(Array.isArray(v[i]))out=out.concat(v[i]);else out.push(v[i]);}return out;}
        var notes=flatten(j.notes),discussions=flatten(j.discussions);
        for(var a=0;a<notes.length;a++){var no=notes[a];if(!no||no.id==null)fail();add(no.id,no.body,no.web_url!=null?no.web_url:no.url,"note",gitlabNoteMeta(no));}
        for(var d=0;d<discussions.length;d++){var di=discussions[d];
          if(!di||typeof di.id!=="string"||!di.id||typeof di.individual_note!=="boolean"||!Array.isArray(di.notes)||!di.notes.length)fail();
          if(di.individual_note&&di.notes.length!==1)fail();
          var noteIds=[],localNoteIds={};for(var q=0;q<di.notes.length;q++){var qi=di.notes[q];if(!qi||qi.id==null)fail();
            var qid=String(qi.id);if(localNoteIds[qid])fail();localNoteIds[qid]=true;noteIds.push(qid);
            if(Object.prototype.hasOwnProperty.call(seenDiscussionNotes,qid)&&seenDiscussionNotes[qid]!==di.id)fail();
            seenDiscussionNotes[qid]=di.id;
          }
          var discussionSignature=JSON.stringify({individual:di.individual_note,noteIds:noteIds});
          if(Object.prototype.hasOwnProperty.call(seenDiscussions,di.id)&&seenDiscussions[di.id]!==discussionSignature)fail();
          seenDiscussions[di.id]=discussionSignature;
          for(var z=0;z<di.notes.length;z++){var dn=di.notes[z];add(dn.id,dn.body,dn.web_url!=null?dn.web_url:dn.url,z===0?(di.individual_note?"individual":"discussion"):"reply",gitlabNoteMeta(dn));}
        }
      }
      var exact={},url="";
      var re=/<!-- zensu-review:v1:([0-9a-f]{64}):([0-9a-f]{64}):([0-9a-f]{7,64}):([1-9][0-9]*):part=([1-9][0-9]*)\/([1-9][0-9]*) -->/g;
      for(var x=0;x<records.length;x++){
        var body=records[x].body,mentions=(body.match(/<!-- zensu-review:v1:/g)||[]).length,matches=[],m;re.lastIndex=0;while((m=re.exec(body))!==null)matches.push(m);
        if(process.env.PROVIDER==="gitlab"&&((records[x].kinds.individual
            &&(records[x].kinds.discussion||records[x].kinds.reply))
            ||(records[x].kinds.discussion&&records[x].kinds.reply)))fail();
        if(mentions!==matches.length||matches.length>1)fail();
        for(var y=0;y<matches.length;y++){m=matches[y];if(m[1]!==op)continue;
          var mn=Number(m[4]),part=Number(m[5]),denom=Number(m[6]);
          if(m[2]!==pd||m[3]!==head||mn!==n||denom!==n||part<1||part>n)fail();
          if(process.env.PROVIDER==="github"&&!records[x].kinds.review)fail();
          if(process.env.PROVIDER==="gitlab"&&((part===1&&(!records[x].kinds.note||!records[x].kinds.individual
                  ||records[x].kinds.discussion||records[x].kinds.reply||records[x].noteType!==null||records[x].position!==null))
              ||(part>1&&(!records[x].kinds.discussion||records[x].kinds.individual||records[x].kinds.reply
                  ||!validGitlabInline(records[x])))))fail();
          if(expectedByPart){
            var expected=expectedByPart[part];
            if(!expected||body!==expected.body||records[x].authorId!==publisher)fail();
            if(expected.kind==="summary"){
              if(part!==1||records[x].noteType!==null||records[x].position!==null)fail();
            }else if(expected.kind==="position"){
              if(part===1||records[x].noteType!=="DiffNote"
                  ||canonical(normalizedPosition(records[x].position))!==canonical(normalizedPosition(expected.position)))fail();
            }else if(expected.kind==="general"){
              if(part===1||records[x].noteType!=="DiscussionNote"||records[x].position!==null)fail();
            }else fail();
          }
          if(exact[part])fail();exact[part]=1;if(!url)url=records[x].url;
        }
      }
      var present=Object.keys(exact).map(Number).sort(function(a,b){return a-b;});
      process.stdout.write(JSON.stringify({present:present,url:url}));
    });'
}

_zensu_vcs_review_snapshot() {
  local provider="${1:-}" repoid="${2:-}" id="${3:-}" host="${4:-}"
  local out
  case "$provider" in
    github)
      [ -n "$host" ] || { printf 'zensu-vcs: internal error: the review snapshot needs the GitHub host\n' >&2; return 1; }
      _zensu_vcs_gh_cmd "$host"
      out="$(_zensu_vcs_run 'reconcile-review snapshot (gh api pulls)' "${_zensu_vcs_gh_argv[@]}" api "repos/$repoid/pulls/$id" --hostname "$host")" || return 1 ;;
    gitlab) out="$(_zensu_vcs_run 'reconcile-review snapshot (glab api merge_requests)' glab api "projects/$repoid/merge_requests/$id")" || return 1 ;;
    *) return 1 ;;
  esac
  PROVIDER="$provider" node -e '
    var s="";process.stdin.on("data",c=>s+=c);process.stdin.on("end",()=>{
      function fail(){process.exit(1);}var j;try{j=JSON.parse(s);}catch(_){fail();}
      var state="",head="",url="";
      if(process.env.PROVIDER==="github"){
        if(!j||typeof j.state!=="string"||!j.head||typeof j.head.sha!=="string")fail();state=j.state;head=j.head.sha;url=j.html_url;
      }else{
        if(!j||typeof j!=="object"||typeof j.state!=="string")fail();state=j.state;head=j.sha||((j.diff_refs||{}).head_sha);url=j.web_url;
        if(typeof head!=="string")fail();
      }
      state=String(state||"").toLowerCase();head=String(head||"").toLowerCase();
      var parsedUrl;try{parsedUrl=new URL(url);}catch(_){fail();}
      if((state!=="open"&&state!=="opened"&&state!=="locked")||!/^[0-9a-f]{7,64}$/.test(head)||typeof url!=="string"
        ||/[\s\u0000-\u001f\u007f]/.test(url)||!["http:","https:"].includes(parsedUrl.protocol)
        ||!parsedUrl.hostname||parsedUrl.username||parsedUrl.password)fail();
      process.stdout.write(JSON.stringify({state:"OPEN",headSha:head,url:url}));
    });' <<<"$out"
}

_zensu_vcs_review_fetch_inventory() {
  local provider="${1:-}" repoid="${2:-}" id="${3:-}" label="${4:-}" host="${5:-}"
  [ -n "$label" ] || { printf 'zensu-vcs: internal error: the review inventory fetch needs a failure label\n' >&2; return 1; }
  case "$provider" in
    github)
      [ -n "$host" ] || { printf 'zensu-vcs: internal error: the review inventory fetch needs the GitHub host\n' >&2; return 1; }
      local owner="${repoid%%/*}" name="${repoid#*/}"
      local q='query($owner:String!,$name:String!,$num:Int!,$endCursor:String){repository(owner:$owner,name:$name){pullRequest(number:$num){reviews(first:100,after:$endCursor){nodes{id body url}pageInfo{hasNextPage endCursor}}}}}'
      _zensu_vcs_gh_cmd "$host"
      _zensu_vcs_run "$label (gh api graphql reviews)" "${_zensu_vcs_gh_argv[@]}" api graphql --paginate --slurp -f query="$q" -f owner="$owner" -f name="$name" -F num="$id" --hostname "$host" ;;
    gitlab)
      local notes discussions
      notes="$(_zensu_vcs_run "$label (glab api notes)" glab api --paginate --output json "projects/$repoid/merge_requests/$id/notes")" || return 1
      discussions="$(_zensu_vcs_run "$label (glab api discussions)" glab api --paginate --output json "projects/$repoid/merge_requests/$id/discussions")" || return 1
      printf '%s\0%s' "$notes" "$discussions" | node -e '
        var fs=require("fs"),chunks=[],label=process.argv[1];
        function fail(reason){fs.writeSync(2,"zensu-vcs: "+label+" failed: "+reason+"\n");process.exit(1);}
        process.stdin.on("data",function(c){chunks.push(c);});process.stdin.on("end",function(){
          var raw=Buffer.concat(chunks),separator=raw.indexOf(0);
          if(raw.length>32*1024*1024)fail("the notes and discussions listings exceed 32 MiB");
          if(separator<0||raw.indexOf(0,separator+1)>=0)fail("the notes and discussions listings are not two separate documents");
          var n,d;try{n=JSON.parse(raw.subarray(0,separator).toString("utf8"));d=JSON.parse(raw.subarray(separator+1).toString("utf8"));}catch(_){fail("the notes or discussions listing is not JSON");}
          process.stdout.write(JSON.stringify({notes:n,discussions:d}));
        });' "$label" ;;
    *) return 1 ;;
  esac
}

_zensu_vcs_review_assert_head() {
  local snapshot="${1:-}" expected="${2:-}"
  local actual
  actual="$(printf '%s' "$snapshot" | _zensu_vcs_json_field headSha)"
  [ -n "$actual" ] && [ "$actual" = "$expected" ]
}

_zensu_vcs_review_present_parts() {
  command -v node >/dev/null 2>&1 || return 1
  node -e '
    var s="";process.stdin.on("data",c=>s+=c);process.stdin.on("end",()=>{
      var j;try{j=JSON.parse(s);}catch(_){process.exit(1);}
      if(!j||!Array.isArray(j.present)||!j.present.every(Number.isSafeInteger))process.exit(1);
      process.stdout.write(JSON.stringify(j.present));
    });'
}

_zensu_vcs_review_full_parts() {
  local part_count="${1:-}"
  _zensu_vcs_is_num "$part_count" || return 1
  PART_COUNT="$part_count" node -e '
    var n=Number(process.env.PART_COUNT);if(!Number.isSafeInteger(n)||n<1)process.exit(1);
    var a=[];for(var i=1;i<=n;i++)a.push(i);process.stdout.write(JSON.stringify(a));'
}

_zensu_vcs_review_has_part() {
  local present="${1:-}" part="${2:-}"
  PRESENT="$present" PART="$part" node -e '
    var a,p;try{a=JSON.parse(process.env.PRESENT);p=Number(process.env.PART);}catch(_){process.exit(1);}
    if(!Array.isArray(a)||!Number.isSafeInteger(p))process.exit(1);process.exit(a.indexOf(p)>=0?0:1);'
}

_zensu_vcs_review_validate_diffrefs() {
  local diffrefs="${1:-}" head="${2:-}" require_full="${3:-0}"
  DIFFREFS="$diffrefs" HEAD_SHA="$head" REQUIRE_FULL="$require_full" node -e '
    var d;try{d=JSON.parse(process.env.DIFFREFS);}catch(_){process.exit(1);}
    var hex=/^[0-9a-f]{7,64}$/;
    if(!d||typeof d!=="object"||Array.isArray(d)||typeof d.head_sha!=="string"
      ||!hex.test(d.head_sha)||d.head_sha!==process.env.HEAD_SHA)process.exit(1);
    if(process.env.REQUIRE_FULL==="1"&&(typeof d.base_sha!=="string"||typeof d.start_sha!=="string"
      ||!hex.test(d.base_sha)||!hex.test(d.start_sha)))process.exit(1);'
}

_zensu_vcs_review_gitlab_diff_plan() {
  local payload="${1:-}" diffrefs="${2:-}" head="${3:-}" expected_payload_digest="${4:-}" \
    target="${5:-}" expected_payload_raw_digest="${6:-}"
  command -v node >/dev/null 2>&1 || return 1
  [ -f "$payload" ] || return 1
  if [ -n "$target" ]; then
    [ -n "$expected_payload_digest" ] && [ -n "$expected_payload_raw_digest" ] || return 1
  fi
  local native_payload native_target=""
  native_payload="$(_zensu_vcs_native_node_path "$payload")" || return 1
  if [ -n "$target" ]; then
    native_target="$(_zensu_vcs_native_node_path "$target")" || return 1
  fi
  PAYLOAD="$native_payload" DIFFREFS="$diffrefs" HEAD_SHA="$head" EXPECTED_PAYLOAD_DIGEST="$expected_payload_digest" \
    EXPECTED_PAYLOAD_RAW_DIGEST="$expected_payload_raw_digest" PLAN_TARGET="$native_target" node -e '
    var fs=require("fs"),crypto=require("crypto"),raw="",fd;
    process.stdin.on("data",function(c){raw+=c;});process.stdin.on("end",function(){
      function fail(){if(fd!==undefined){try{fs.closeSync(fd);}catch(_){}}process.exit(1);}
      function canonical(v){
        if(v===null||typeof v==="string"||typeof v==="boolean")return JSON.stringify(v);
        if(typeof v==="number")return Number.isFinite(v)?JSON.stringify(v):fail();
        if(Array.isArray(v))return "["+v.map(canonical).join(",")+"]";
        if(v&&typeof v==="object")return "{"+Object.keys(v).sort().map(function(k){return JSON.stringify(k)+":"+canonical(v[k]);}).join(",")+"}";
        fail();
      }
      function secureRead(path,max){
        var before,opened,after,final,data;
        try{
          before=fs.lstatSync(path);if(!before.isFile()||before.isSymbolicLink()||before.nlink!==1||before.size<1||before.size>max)fail();
          fd=fs.openSync(path,fs.constants.O_RDONLY|(process.platform!=="win32"&&Number.isInteger(fs.constants.O_NOFOLLOW)?fs.constants.O_NOFOLLOW:0));opened=fs.fstatSync(fd);
          if(!opened.isFile()||opened.nlink!==1||opened.dev!==before.dev||opened.ino!==before.ino||opened.size!==before.size)fail();
          data=fs.readFileSync(fd);after=fs.fstatSync(fd);fs.closeSync(fd);fd=undefined;final=fs.lstatSync(path);
          if(data.length!==opened.size||after.dev!==opened.dev||after.ino!==opened.ino||after.nlink!==1
              ||after.size!==opened.size||after.mtimeMs!==opened.mtimeMs||after.ctimeMs!==opened.ctimeMs
              ||final.dev!==opened.dev||final.ino!==opened.ino||!final.isFile()||final.isSymbolicLink()||final.nlink!==1)fail();
          return data;
        }catch(_){fail();}
      }
      var payload,pages,dr,payloadBytes;try{
        payloadBytes=secureRead(process.env.PAYLOAD,8*1024*1024);
        payload=JSON.parse(payloadBytes.toString("utf8"));
        pages=JSON.parse(raw);dr=JSON.parse(process.env.DIFFREFS);
      }catch(_){fail();}
      if(process.env.EXPECTED_PAYLOAD_RAW_DIGEST
          &&(!/^[a-f0-9]{64}$/.test(process.env.EXPECTED_PAYLOAD_RAW_DIGEST)
            ||crypto.createHash("sha256").update(payloadBytes).digest("hex")!==process.env.EXPECTED_PAYLOAD_RAW_DIGEST))fail();
      if(process.env.EXPECTED_PAYLOAD_DIGEST
          &&(!/^[a-f0-9]{64}$/.test(process.env.EXPECTED_PAYLOAD_DIGEST)
            ||crypto.createHash("sha256").update(canonical(payload)).digest("hex")!==process.env.EXPECTED_PAYLOAD_DIGEST))fail();
      if(!payload||typeof payload!=="object"||Array.isArray(payload)||!Array.isArray(payload.comments))fail();
      var hex=/^[0-9a-f]{7,64}$/;
      if(!dr||typeof dr!=="object"||Array.isArray(dr)||!hex.test(dr.head_sha)||dr.head_sha!==process.env.HEAD_SHA)fail();
      var base=dr.base_sha==null?null:dr.base_sha,start=dr.start_sha==null?null:dr.start_sha;
      if((base!==null&&!hex.test(base))||(start!==null&&!hex.test(start)))fail();
      if(payload.comments.length>0&&(base===null||start===null))fail();
      var diffs=[];
      function flatten(v){if(!Array.isArray(v))fail();v.forEach(function(x){if(Array.isArray(x))flatten(x);else diffs.push(x);});}
      flatten(pages);
      var candidates=new Map(),unsafe=/[\u0000-\u001f\u007f]/;
      function key(side,path,line){return JSON.stringify([side,path,line]);}
      function merge(entries){entries.forEach(function(e){var k=key(e.side,e.path,e.line),a=candidates.get(k)||[];a.push(e.anchor);candidates.set(k,a);});}
      function parseDiff(d){
        var lines=d.diff.split("\n"),entries=[],inHunk=false,fatal=false;
        var oldLine=0,newLine=0,oldCount=0,newCount=0,oldUsed=0,newUsed=0;
        function finish(){if(inHunk&&(oldUsed!==oldCount||newUsed!==newCount))fatal=true;}
        function number(s){var n=Number(s);return Number.isSafeInteger(n)&&n>=0?n:null;}
        function add(side,path,line,anchor){if(Number.isSafeInteger(line)&&line>0)entries.push({side:side,path:path,line:line,anchor:anchor});}
        for(var i=0;i<lines.length&&!fatal;i++){
          var line=lines[i],m;
          if(line.slice(0,2)==="@@"){
            finish();if(fatal)break;
            m=line.match(/^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(?:.*)$/);
            if(!m){fatal=true;break;}
            oldLine=number(m[1]);newLine=number(m[3]);oldCount=m[2]==null?1:number(m[2]);newCount=m[4]==null?1:number(m[4]);
            if(oldLine==null||newLine==null||oldCount==null||newCount==null
                ||(oldLine===0&&oldCount!==0)||(newLine===0&&newCount!==0)
                ||(oldCount>0&&oldLine>Number.MAX_SAFE_INTEGER-oldCount+1)
                ||(newCount>0&&newLine>Number.MAX_SAFE_INTEGER-newCount+1)){fatal=true;break;}
            oldUsed=0;newUsed=0;inHunk=true;continue;
          }
          if(!inHunk){if(line===""&&i===lines.length-1)continue;return null;}
          if(line===""&&i===lines.length-1)continue;
          if(line==="\\ No newline at end of file")continue;
          var anchor;
          if(line.charAt(0)===" "){
            anchor={old_path:d.old_path,new_path:d.new_path,old_line:oldLine,new_line:newLine};
            add("LEFT",d.old_path,oldLine,anchor);add("RIGHT",d.new_path,newLine,anchor);
            oldLine++;newLine++;oldUsed++;newUsed++;
          }else if(line.charAt(0)==="-"){
            anchor={old_path:d.old_path,new_path:d.new_path,old_line:oldLine,new_line:null};
            add("LEFT",d.old_path,oldLine,anchor);oldLine++;oldUsed++;
          }else if(line.charAt(0)==="+"){
            anchor={old_path:d.old_path,new_path:d.new_path,old_line:null,new_line:newLine};
            add("RIGHT",d.new_path,newLine,anchor);newLine++;newUsed++;
          }else fatal=true;
          if(oldUsed>oldCount||newUsed>newCount)fatal=true;
        }
        finish();return fatal?false:entries;
      }
      diffs.forEach(function(d){
        if(!d||typeof d!=="object"||Array.isArray(d)||typeof d.old_path!=="string"||!d.old_path
            ||typeof d.new_path!=="string"||!d.new_path||unsafe.test(d.old_path)||unsafe.test(d.new_path))fail();
        ["collapsed","too_large"].forEach(function(k){if(Object.prototype.hasOwnProperty.call(d,k)&&typeof d[k]!=="boolean")fail();});
        if(d.collapsed===true||d.too_large===true)return;
        if(typeof d.diff!=="string")fail();
        var entries=parseDiff(d);if(entries===false)fail();if(entries!==null)merge(entries);
      });
      var plan=payload.comments.map(function(c){
        if(!c||c.line==null)return {kind:"general"};
        var found=candidates.get(key(String(c.side||"RIGHT").toUpperCase(),c.path,c.line))||[];
        if(found.length!==1)return {kind:"general"};
        var a=found[0];return {kind:"position",old_path:a.old_path,new_path:a.new_path,old_line:a.old_line,new_line:a.new_line};
      });
      var body=JSON.stringify({base_sha:base,start_sha:start,head_sha:dr.head_sha,comments:plan});
      var target=process.env.PLAN_TARGET||"";
      if(!target){process.stdout.write(body);return;}
      var privateMode=function(stat){return process.platform==="win32"||(stat.mode&0o777)===0o600;};
      try{
        var before=fs.lstatSync(target);if(!before.isFile()||before.isSymbolicLink()||before.nlink!==1||!privateMode(before))fail();
        fd=fs.openSync(target,fs.constants.O_WRONLY|(process.platform!=="win32"&&Number.isInteger(fs.constants.O_NOFOLLOW)?fs.constants.O_NOFOLLOW:0));var opened=fs.fstatSync(fd);
        if(!opened.isFile()||opened.nlink!==1||!privateMode(opened)||opened.dev!==before.dev||opened.ino!==before.ino)fail();
        fs.ftruncateSync(fd,0);fs.writeFileSync(fd,body);fs.fsyncSync(fd);var after=fs.fstatSync(fd);fs.closeSync(fd);fd=undefined;
        var final=fs.lstatSync(target);if(after.dev!==opened.dev||after.ino!==opened.ino||after.nlink!==1
            ||after.size!==Buffer.byteLength(body)||final.dev!==opened.dev||final.ino!==opened.ino
            ||!final.isFile()||final.isSymbolicLink()||final.nlink!==1||!privateMode(final)||final.size!==after.size)fail();
        process.stdout.write(crypto.createHash("sha256").update(body).digest("hex"));
      }catch(_){fail();}
    });'
}

_zensu_vcs_review_gitlab_manifest() {
  local payload="${1:-}" plan="${2:-}" op_digest="${3:-}" payload_digest="${4:-}" head="${5:-}" \
    part_count="${6:-}" target="${7:-}" plan_digest="${8:-}" payload_raw_digest="${9:-}"
  command -v node >/dev/null 2>&1 || return 1
  [ -f "$payload" ] && [ -f "$plan" ] || return 1
  if [ -n "$target" ]; then
    [ -n "$plan_digest" ] && [ -n "$payload_raw_digest" ] || return 1
  fi
  local native_payload native_plan native_target=""
  native_payload="$(_zensu_vcs_native_node_path "$payload")" || return 1
  native_plan="$(_zensu_vcs_native_node_path "$plan")" || return 1
  if [ -n "$target" ]; then
    native_target="$(_zensu_vcs_native_node_path "$target")" || return 1
  fi
  PAYLOAD="$native_payload" PLAN="$native_plan" OP_DIGEST="$op_digest" PAYLOAD_DIGEST="$payload_digest" \
    HEAD_SHA="$head" PART_COUNT="$part_count" MANIFEST_TARGET="$native_target" PLAN_DIGEST="$plan_digest" \
    PAYLOAD_RAW_DIGEST="$payload_raw_digest" node -e '
    var fs=require("fs"),crypto=require("crypto"),p,pl,fd;function fail(){if(fd!==undefined){try{fs.closeSync(fd);}catch(_){}}process.exit(1);}
    function privateMode(stat){return process.platform==="win32"||(stat.mode&0o777)===0o600;}
    function canonical(v){
      if(v===null||typeof v==="string"||typeof v==="boolean")return JSON.stringify(v);
      if(typeof v==="number")return Number.isFinite(v)?JSON.stringify(v):fail();
      if(Array.isArray(v))return "["+v.map(canonical).join(",")+"]";
      if(v&&typeof v==="object")return "{"+Object.keys(v).sort().map(function(k){return JSON.stringify(k)+":"+canonical(v[k]);}).join(",")+"}";
      fail();
    }
    function secureRead(path,max){
      var before,opened,after,final,data;
      try{
        before=fs.lstatSync(path);if(!before.isFile()||before.isSymbolicLink()||before.nlink!==1||before.size<1||before.size>max)fail();
        fd=fs.openSync(path,fs.constants.O_RDONLY|(process.platform!=="win32"&&Number.isInteger(fs.constants.O_NOFOLLOW)?fs.constants.O_NOFOLLOW:0));opened=fs.fstatSync(fd);
        if(!opened.isFile()||opened.nlink!==1||opened.dev!==before.dev||opened.ino!==before.ino||opened.size!==before.size)fail();
        data=fs.readFileSync(fd);after=fs.fstatSync(fd);fs.closeSync(fd);fd=undefined;final=fs.lstatSync(path);
        if(data.length!==opened.size||after.dev!==opened.dev||after.ino!==opened.ino||after.nlink!==1
            ||after.size!==opened.size||after.mtimeMs!==opened.mtimeMs||after.ctimeMs!==opened.ctimeMs
            ||final.dev!==opened.dev||final.ino!==opened.ino||!final.isFile()||final.isSymbolicLink()||final.nlink!==1)fail();
        return data;
      }catch(_){fail();}
    }
    var payloadBytes,planBytes;
    try{
      payloadBytes=secureRead(process.env.PAYLOAD,8*1024*1024);planBytes=secureRead(process.env.PLAN,16*1024*1024);
      p=JSON.parse(payloadBytes.toString("utf8"));pl=JSON.parse(planBytes.toString("utf8"));
    }catch(_){fail();}
    if(process.env.PAYLOAD_RAW_DIGEST
        &&(!/^[a-f0-9]{64}$/.test(process.env.PAYLOAD_RAW_DIGEST)
          ||crypto.createHash("sha256").update(payloadBytes).digest("hex")!==process.env.PAYLOAD_RAW_DIGEST))fail();
    if(!/^[a-f0-9]{64}$/.test(process.env.PAYLOAD_DIGEST||"")
        ||crypto.createHash("sha256").update(canonical(p)).digest("hex")!==process.env.PAYLOAD_DIGEST)fail();
    if(process.env.PLAN_DIGEST
        &&(!/^[a-f0-9]{64}$/.test(process.env.PLAN_DIGEST)
          ||crypto.createHash("sha256").update(planBytes).digest("hex")!==process.env.PLAN_DIGEST))fail();
    var n=Number(process.env.PART_COUNT),comments=p&&p.comments;
    if(!p||typeof p!=="object"||Array.isArray(p)||typeof p.body!=="string"||typeof p.event!=="string"
        ||!Array.isArray(comments)||!Number.isSafeInteger(n)||n!==comments.length+1
        ||!/^[0-9a-f]{64}$/.test(process.env.OP_DIGEST||"")||!/^[0-9a-f]{64}$/.test(process.env.PAYLOAD_DIGEST||"")
        ||!/^[0-9a-f]{7,64}$/.test(process.env.HEAD_SHA||"")
        ||!pl||typeof pl!=="object"||Array.isArray(pl)
        ||JSON.stringify(Object.keys(pl).sort())!==JSON.stringify(["base_sha","comments","head_sha","start_sha"])
        ||pl.head_sha!==process.env.HEAD_SHA||!Array.isArray(pl.comments)||pl.comments.length!==comments.length)fail();
    function line(v){return v===null||(Number.isSafeInteger(v)&&v>0);}
    var parts=[];
    function marker(part){return "<!-- zensu-review:v1:"+process.env.OP_DIGEST+":"+process.env.PAYLOAD_DIGEST+":"+process.env.HEAD_SHA+":"+n+":part="+part+"/"+n+" -->";}
    parts.push({part:1,kind:"summary",body:marker(1)+"\n\n_Verdict: "+p.event+"_\n\n"+p.body,position:null});
    pl.comments.forEach(function(anchor,index){
      var c=comments[index];
      if(!c||typeof c!=="object"||Array.isArray(c)||typeof c.body!=="string"||typeof c.path!=="string"
          ||!anchor||typeof anchor!=="object"||Array.isArray(anchor))fail();
      var part=index+2,keys=Object.keys(anchor).sort();
      if(anchor.kind==="general"){
        if(JSON.stringify(keys)!==JSON.stringify(["kind"]))fail();
        parts.push({part:part,kind:"general",body:marker(part)+"\n\n`"+c.path+"`: "+c.body,position:null});return;
      }
      if(anchor.kind!=="position"||JSON.stringify(keys)!==JSON.stringify(["kind","new_line","new_path","old_line","old_path"])
          ||typeof anchor.old_path!=="string"||!anchor.old_path||typeof anchor.new_path!=="string"||!anchor.new_path
          ||!line(anchor.old_line)||!line(anchor.new_line)||(anchor.old_line===null&&anchor.new_line===null)
          ||typeof pl.base_sha!=="string"||typeof pl.start_sha!=="string")fail();
      var position={position_type:"text",base_sha:pl.base_sha,start_sha:pl.start_sha,head_sha:pl.head_sha,
        old_path:anchor.old_path,new_path:anchor.new_path};
      if(anchor.old_line!==null)position.old_line=anchor.old_line;
      if(anchor.new_line!==null)position.new_line=anchor.new_line;
      parts.push({part:part,kind:"position",body:marker(part)+"\n\n"+c.body,position:position});
    });
    var body=JSON.stringify({parts:parts}),target=process.env.MANIFEST_TARGET||"";
    if(!target){process.stdout.write(body);process.exit(0);}
    try{
      var before=fs.lstatSync(target);
      if(!before.isFile()||before.isSymbolicLink()||before.nlink!==1||!privateMode(before))fail();
      fd=fs.openSync(target,fs.constants.O_WRONLY|(process.platform!=="win32"&&Number.isInteger(fs.constants.O_NOFOLLOW)?fs.constants.O_NOFOLLOW:0));
      var opened=fs.fstatSync(fd);
      if(!opened.isFile()||opened.nlink!==1||!privateMode(opened)
          ||opened.dev!==before.dev||opened.ino!==before.ino)fail();
      fs.ftruncateSync(fd,0);fs.writeFileSync(fd,body);fs.fsyncSync(fd);
      var after=fs.fstatSync(fd);fs.closeSync(fd);fd=undefined;
      var final=fs.lstatSync(target);
      if(after.dev!==opened.dev||after.ino!==opened.ino||after.nlink!==1||after.size!==Buffer.byteLength(body)
          ||final.dev!==opened.dev||final.ino!==opened.ino||!final.isFile()||final.isSymbolicLink()
          ||final.nlink!==1||!privateMode(final)||final.size!==after.size)fail();
      process.stdout.write(crypto.createHash("sha256").update(body).digest("hex"));
    }catch(_){fail();}'
}

_zensu_vcs_review_gitlab_publisher_id() {
  local label="${1:-}" out
  [ -n "$label" ] || { printf 'zensu-vcs: internal error: the publisher lookup needs a failure label\n' >&2; return 1; }
  out="$(_zensu_vcs_run "$label (glab api user)" glab api user)" || return 1
  printf '%s' "$out" | node -e '
    var fs=require("fs"),s="",label=process.argv[1];
    function fail(reason){fs.writeSync(2,"zensu-vcs: "+label+" failed: "+reason+"\n");process.exit(1);}
    process.stdin.on("data",function(c){s+=c;});process.stdin.on("end",function(){
      var j;try{j=JSON.parse(s);}catch(_){fail("the glab api user answer is not JSON");}
      if(!j||typeof j!=="object"||Array.isArray(j)
          ||!((Number.isSafeInteger(j.id)&&j.id>0)||(typeof j.id==="string"&&/^[1-9][0-9]*$/.test(j.id)&&Number.isSafeInteger(Number(j.id)))))fail("the glab api user answer carries no account id");
      process.stdout.write(String(Number(j.id)));
    });' "$label"
}

_zensu_vcs_review_gitlab_call() {
  local repoid="${1:-}" id="${2:-}" manifest="${3:-}" manifest_digest="${4:-}" part="${5:-}"
  [ -f "$manifest" ] || return 1
  local native_manifest
  native_manifest="$(_zensu_vcs_native_node_path "$manifest")" || return 1
  MANIFEST="$native_manifest" MANIFEST_DIGEST="$manifest_digest" PART="$part" REPO_ID="$repoid" REVIEW_ID="$id" node -e '
    var fs=require("fs"),crypto=require("crypto"),manifest,fd;function fail(){if(fd!==undefined){try{fs.closeSync(fd);}catch(_){}}process.exit(1);}
    function privateMode(stat){return process.platform==="win32"||(stat.mode&0o777)===0o600;}
    try{
      if(!/^[a-f0-9]{64}$/.test(process.env.MANIFEST_DIGEST||""))fail();
      var before=fs.lstatSync(process.env.MANIFEST);
      if(!before.isFile()||before.isSymbolicLink()||before.nlink!==1
          ||!privateMode(before)||before.size<1||before.size>16*1024*1024)fail();
      fd=fs.openSync(process.env.MANIFEST,fs.constants.O_RDONLY|(process.platform!=="win32"&&Number.isInteger(fs.constants.O_NOFOLLOW)?fs.constants.O_NOFOLLOW:0));
      var opened=fs.fstatSync(fd);
      if(!opened.isFile()||opened.nlink!==1||!privateMode(opened)
          ||opened.dev!==before.dev||opened.ino!==before.ino||opened.size!==before.size)fail();
      var data=fs.readFileSync(fd),after=fs.fstatSync(fd);fs.closeSync(fd);fd=undefined;
      var final=fs.lstatSync(process.env.MANIFEST);
      if(data.length!==opened.size||after.dev!==opened.dev||after.ino!==opened.ino
          ||after.nlink!==1||after.size!==opened.size||after.mtimeMs!==opened.mtimeMs
          ||after.ctimeMs!==opened.ctimeMs||final.dev!==opened.dev||final.ino!==opened.ino
          ||!final.isFile()||final.isSymbolicLink()||final.nlink!==1
          ||crypto.createHash("sha256").update(data).digest("hex")!==process.env.MANIFEST_DIGEST)fail();
      manifest=JSON.parse(data.toString("utf8"));
    }catch(_){fail();}
    var part=Number(process.env.PART);
    if(!manifest||typeof manifest!=="object"||Array.isArray(manifest)||!Array.isArray(manifest.parts)
        ||!Number.isSafeInteger(part)||part<1)fail();
    var matches=manifest.parts.filter(function(item){return item&&item.part===part;});
    if(matches.length!==1)fail();
    var item=matches[0],request;
    if(typeof item.body!=="string")fail();
    if(item.kind==="summary"){
      if(part!==1||item.position!==null)fail();request={body:item.body};
    }else{
      if(part===1||(item.kind!=="position"&&item.kind!=="general"))fail();
      if(item.kind==="general"){if(item.position!==null)fail();request={body:item.body};}
      else{
        var p=item.position,required=["base_sha","head_sha","new_path","old_path","position_type","start_sha"];
        if(!p||typeof p!=="object"||Array.isArray(p)||p.position_type!=="text"
            ||!required.every(function(k){return typeof p[k]==="string"&&p[k].length>0;})
            ||!Object.keys(p).every(function(k){return required.includes(k)||k==="old_line"||k==="new_line";})
            ||(p.old_line==null&&p.new_line==null)
            ||(p.old_line!=null&&(!Number.isSafeInteger(p.old_line)||p.old_line<1))
            ||(p.new_line!=null&&(!Number.isSafeInteger(p.new_line)||p.new_line<1)))fail();
        request={body:item.body,position:p};
      }
    }
    process.stdout.write(JSON.stringify(request));'
}

_zensu_vcs_gitlab_send_json() {
  local label="$1" method="$2" endpoint="$3"
  local argv=(glab api --method "$method" "$endpoint" --header 'Content-Type: application/json' --input -)
  if _zensu_vcs_dry; then
    printf '%s\n' "${argv[*]}"
    cat
    printf '\n'
    return 0
  fi
  _zensu_vcs_run "$label" "${argv[@]}"
}

_zensu_vcs_gitlab_post_json() {
  if _zensu_vcs_dry; then
    _zensu_vcs_gitlab_send_json "$1" POST "$2"
    return
  fi
  _zensu_vcs_gitlab_send_json "$1" POST "$2" >/dev/null
}

_zensu_vcs_review_result() {
  STATUS="${1:-}" MARKER="${2:-}" HEAD_SHA="${3:-}" PART_COUNT="${4:-}" POSTED_COUNT="${5:-}" \
    URL_VALUE="${6:-}" PROVIDER="${7:-}" node -e '
    var n=Number(process.env.PART_COUNT),p=Number(process.env.POSTED_COUNT);
    var s=process.env.STATUS;
    var provider=process.env.PROVIDER;
    if(!["github","gitlab"].includes(provider)||!["present","posted","reconciled"].includes(s)||!Number.isSafeInteger(n)||n<1||n>999999||!Number.isSafeInteger(p)||p<0||p>n)process.exit(1);
    if((s==="present"&&p!==0)||(s==="posted"&&p!==n)||(s==="reconciled"&&(p<1||p>=n)))process.exit(1);
    var marker=(process.env.MARKER||"").match(/^<!-- zensu-review:v1:([0-9a-f]{64}):([0-9a-f]{64}):([0-9a-f]{7,64}):([1-9][0-9]*):part=1\/([1-9][0-9]*) -->$/);
    if(!marker||marker[3]!==process.env.HEAD_SHA||Number(marker[4])!==n||Number(marker[5])!==n)process.exit(1);
    try{var u=new URL(process.env.URL_VALUE||"");if(/[\s\u0000-\u001f\u007f]/.test(process.env.URL_VALUE)
      ||!["http:","https:"].includes(u.protocol)||!u.hostname||u.username||u.password)process.exit(1);}catch(_){process.exit(1);}
    process.stdout.write(JSON.stringify({status:process.env.STATUS,marker:process.env.MARKER,headSha:process.env.HEAD_SHA,partCount:n,postedCount:p,url:process.env.URL_VALUE||"",provider:provider}));'
}

_zensu_vcs_reconcile_review() (
  local provider="" repoid="" diffrefs="" expected_head="" operation_key="" id="" payload=""
  local pos=0 seen_provider=0 seen_repoid=0 seen_diffrefs=0 seen_head=0 seen_operation=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider) [ "$seen_provider" -eq 0 ] && [ $# -ge 2 ] || return 1; provider="$2"; seen_provider=1; shift ;;
      --repo-id) [ "$seen_repoid" -eq 0 ] && [ $# -ge 2 ] || return 1; repoid="$2"; seen_repoid=1; shift ;;
      --diff-refs-json) [ "$seen_diffrefs" -eq 0 ] && [ $# -ge 2 ] || return 1; diffrefs="$2"; seen_diffrefs=1; shift ;;
      --expected-head) [ "$seen_head" -eq 0 ] && [ $# -ge 2 ] || return 1; expected_head="$2"; seen_head=1; shift ;;
      --operation-key) [ "$seen_operation" -eq 0 ] && [ $# -ge 2 ] || return 1; operation_key="$2"; seen_operation=1; shift ;;
      --*) return 1 ;;
      *)
        case "$pos" in
          0) id="$1" ;;
          1) payload="$1" ;;
          2) [ "$seen_operation" -eq 0 ] || return 1; operation_key="$1"; seen_operation=1 ;;
          *) return 1 ;;
        esac
        pos=$((pos + 1)) ;;
    esac
    shift
  done
  case "$provider" in github|gitlab) ;; *) return 1 ;; esac
  _zensu_vcs_is_num "$id" || return 1
  [ -n "$repoid" ] && [ -n "$payload" ] && [ -n "$operation_key" ] || return 1
  case "$provider" in github) _zensu_vcs_is_gh_repoid "$repoid" || return 1 ;; gitlab) _zensu_vcs_is_gl_repoid "$repoid" || return 1 ;; esac
  local gh_host=""
  if [ "$provider" = github ]; then gh_host="$(_zensu_vcs_gh_host)" || return 1; _zensu_vcs_gh_cmd "$gh_host"; fi
  expected_head="$(printf '%s' "$expected_head" | tr '[:upper:]' '[:lower:]')"
  local payload_snapshot payload_snapshot_digest gitlab_plan_file="" gitlab_manifest_file="" gitlab_plan_digest="" \
    gitlab_manifest_digest="" gitlab_publisher_id=""
  payload_snapshot="$(mktemp "${TMPDIR:-/tmp}/zensu-review-payload.XXXXXXXX")" || return 1
  trap 'rm -f -- "$payload_snapshot"; [ -z "$gitlab_plan_file" ] || rm -f -- "$gitlab_plan_file"; [ -z "$gitlab_manifest_file" ] || rm -f -- "$gitlab_manifest_file"' EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  payload_snapshot_digest="$(_zensu_vcs_snapshot_review_payload "$payload" "$payload_snapshot")" || return 1
  [ "${#payload_snapshot_digest}" -eq 64 ] || return 1
  case "$payload_snapshot_digest" in *[!0-9a-f]*) return 1 ;; esac
  payload="$payload_snapshot"
  local meta op_digest payload_digest head part_count marker
  meta="$(_zensu_vcs_review_payload_meta "$provider" "$payload" "$expected_head" "$operation_key" \
    "$payload_snapshot_digest")" || return 1
  op_digest="$(printf '%s' "$meta" | _zensu_vcs_json_field opDigest)"
  payload_digest="$(printf '%s' "$meta" | _zensu_vcs_json_field payloadDigest)"
  head="$(printf '%s' "$meta" | _zensu_vcs_json_field headSha)"
  part_count="$(printf '%s' "$meta" | _zensu_vcs_json_field partCount)"
  marker="$(printf '%s' "$meta" | _zensu_vcs_json_field marker)"
  local before raw inventory present full url status posted_count=0
  before="$(_zensu_vcs_review_snapshot "$provider" "$repoid" "$id" "$gh_host")" || return 1
  _zensu_vcs_review_assert_head "$before" "$head" || return 1
  url="$(printf '%s' "$before" | _zensu_vcs_json_field url)"
  if [ "$provider" = gitlab ]; then
    if [ -z "$diffrefs" ]; then
      local diff_response diff_attempt=1
      while [ "$diff_attempt" -le 5 ]; do
        before="$(_zensu_vcs_review_snapshot "$provider" "$repoid" "$id" "$gh_host")" || return 1
        _zensu_vcs_review_assert_head "$before" "$head" || return 1
        diff_response="$(_zensu_vcs_run 'reconcile-review diff refs (glab api merge_requests)' glab api "projects/$repoid/merge_requests/$id")" || return 1
        if diffrefs="$(printf '%s' "$diff_response" | _zensu_vcs_normalize_diff_refs gitlab 2>/dev/null)"; then
          break
        fi
        diffrefs=""
        [ "$diff_attempt" -lt 5 ] || return 1
        sleep 1
        diff_attempt=$((diff_attempt + 1))
      done
    fi
    local require_full=0; [ "$part_count" -gt 1 ] && require_full=1
    _zensu_vcs_review_validate_diffrefs "$diffrefs" "$head" "$require_full" || return 1
    gitlab_plan_file="$(mktemp "${TMPDIR:-/tmp}/zensu-review-plan.XXXXXXXX")" || return 1
    gitlab_manifest_file="$(mktemp "${TMPDIR:-/tmp}/zensu-review-manifest.XXXXXXXX")" || return 1
    local gitlab_diffs_json
    if [ "$part_count" -gt 1 ]; then
      gitlab_diffs_json="$(_zensu_vcs_run 'reconcile-review diffs (glab api diffs)' \
        glab api --paginate --output json "projects/$repoid/merge_requests/$id/diffs")" || return 1
    else
      gitlab_diffs_json='[]'
    fi
    gitlab_plan_digest="$(printf '%s' "$gitlab_diffs_json" | \
      _zensu_vcs_review_gitlab_diff_plan "$payload" "$diffrefs" "$head" \
        "$payload_digest" "$gitlab_plan_file" "$payload_snapshot_digest")" || return 1
    [ "${#gitlab_plan_digest}" -eq 64 ] || return 1
    case "$gitlab_plan_digest" in *[!0-9a-f]*) return 1 ;; esac
    gitlab_manifest_digest="$(_zensu_vcs_review_gitlab_manifest "$payload" "$gitlab_plan_file" \
      "$op_digest" "$payload_digest" "$head" "$part_count" "$gitlab_manifest_file" \
      "$gitlab_plan_digest" "$payload_snapshot_digest")" || return 1
    [ "${#gitlab_manifest_digest}" -eq 64 ] || return 1
    case "$gitlab_manifest_digest" in *[!0-9a-f]*) return 1 ;; esac
    gitlab_publisher_id="$(_zensu_vcs_review_gitlab_publisher_id 'reconcile-review publisher id')" || return 1
    rm -f -- "$gitlab_plan_file"
    gitlab_plan_file=""
  fi
  raw="$(_zensu_vcs_review_fetch_inventory "$provider" "$repoid" "$id" 'reconcile-review inventory' "$gh_host")" || return 1
  if [ "$provider" = gitlab ]; then
    inventory="$(printf '%s' "$raw" | _zensu_vcs_review_inventory "$provider" "$op_digest" "$payload_digest" "$head" "$part_count" "$gitlab_manifest_file" "$gitlab_publisher_id" "$gitlab_manifest_digest")" || return 1
  else
    inventory="$(printf '%s' "$raw" | _zensu_vcs_review_inventory "$provider" "$op_digest" "$payload_digest" "$head" "$part_count")" || return 1
  fi
  present="$(printf '%s' "$inventory" | _zensu_vcs_review_present_parts)" || return 1
  full="$(_zensu_vcs_review_full_parts "$part_count")" || return 1

  if [ "$present" = "$full" ]; then
    status="present"
    if [ "$provider" = github ]; then
      local existing_url; existing_url="$(printf '%s' "$inventory" | _zensu_vcs_json_field url)"; [ -z "$existing_url" ] || url="$existing_url"
    fi
  elif [ "$present" = "[]" ] && [ "$provider" = "github" ]; then
    local rendered_review post_response post_url native_payload
    before="$(_zensu_vcs_review_snapshot "$provider" "$repoid" "$id" "$gh_host")" || return 1
    _zensu_vcs_review_assert_head "$before" "$head" || return 1
    native_payload="$(_zensu_vcs_native_node_path "$payload")" || return 1
    rendered_review="$(PAYLOAD="$native_payload" MARKER="$marker" HEAD_SHA="$head" \
      EXPECTED_RAW_DIGEST="$payload_snapshot_digest" node -e '
        var fs=require("fs"),crypto=require("crypto"),fd,j;
        function fail(){if(fd!==undefined){try{fs.closeSync(fd);}catch(_){}}process.exit(1);}
        try{
          var before=fs.lstatSync(process.env.PAYLOAD);
          if(!before.isFile()||before.isSymbolicLink()||before.nlink!==1||before.size<1||before.size>8*1024*1024)fail();
          fd=fs.openSync(process.env.PAYLOAD,fs.constants.O_RDONLY|(process.platform!=="win32"&&Number.isInteger(fs.constants.O_NOFOLLOW)?fs.constants.O_NOFOLLOW:0));var opened=fs.fstatSync(fd);
          if(!opened.isFile()||opened.nlink!==1||opened.dev!==before.dev||opened.ino!==before.ino||opened.size!==before.size)fail();
          var data=fs.readFileSync(fd),after=fs.fstatSync(fd);fs.closeSync(fd);fd=undefined;var final=fs.lstatSync(process.env.PAYLOAD);
          if(data.length!==opened.size||after.dev!==opened.dev||after.ino!==opened.ino||after.nlink!==1
              ||after.size!==opened.size||after.mtimeMs!==opened.mtimeMs||after.ctimeMs!==opened.ctimeMs
              ||final.dev!==opened.dev||final.ino!==opened.ino||!final.isFile()||final.isSymbolicLink()||final.nlink!==1
              ||crypto.createHash("sha256").update(data).digest("hex")!==process.env.EXPECTED_RAW_DIGEST)fail();
          j=JSON.parse(data.toString("utf8"));
        }catch(_){fail();}
        j.body=process.env.MARKER+"\n\n"+j.body;j.commit_id=process.env.HEAD_SHA;process.stdout.write(JSON.stringify(j));')" || return 1
    post_response="$(printf '%s' "$rendered_review" \
      | _zensu_vcs_run 'reconcile-review POST (gh api pulls reviews)' \
          "${_zensu_vcs_gh_argv[@]}" api -X POST "repos/$repoid/pulls/$id/reviews" --input - --hostname "$gh_host")" || return 1
    post_url="$(printf '%s' "$post_response" | _zensu_vcs_json_http_url_field html_url)" || return 1
    url="$post_url"; status="posted"; posted_count=1
  elif [ "$provider" = "gitlab" ]; then
    if [ "$present" = "[]" ]; then status="posted"; else status="reconciled"; fi
    local i=1
    while [ "$i" -le "$part_count" ]; do
      if ! _zensu_vcs_review_has_part "$present" "$i"; then
        before="$(_zensu_vcs_review_snapshot "$provider" "$repoid" "$id" "$gh_host")" || return 1
        _zensu_vcs_review_assert_head "$before" "$head" || return 1
        local request_json endpoint="projects/$repoid/merge_requests/$id/discussions"
        [ "$i" -ne 1 ] || endpoint="projects/$repoid/merge_requests/$id/notes"
        request_json="$(_zensu_vcs_review_gitlab_call "$repoid" "$id" \
          "$gitlab_manifest_file" "$gitlab_manifest_digest" "$i")" || return 1
        printf '%s' "$request_json" \
          | _zensu_vcs_gitlab_post_json 'reconcile-review POST (glab api notes/discussions)' "$endpoint" || return 1
        posted_count=$((posted_count + 1))
      fi
      i=$((i + 1))
    done
  else return 1
  fi

  if [ "$posted_count" -gt 0 ]; then
    raw="$(_zensu_vcs_review_fetch_inventory "$provider" "$repoid" "$id" 'reconcile-review inventory' "$gh_host")" || return 1
    if [ "$provider" = gitlab ]; then
      inventory="$(printf '%s' "$raw" | _zensu_vcs_review_inventory "$provider" "$op_digest" "$payload_digest" "$head" "$part_count" "$gitlab_manifest_file" "$gitlab_publisher_id" "$gitlab_manifest_digest")" || return 1
    else
      inventory="$(printf '%s' "$raw" | _zensu_vcs_review_inventory "$provider" "$op_digest" "$payload_digest" "$head" "$part_count")" || return 1
    fi
    present="$(printf '%s' "$inventory" | _zensu_vcs_review_present_parts)" || return 1
    [ "$present" = "$full" ] || return 1
  fi
  local after
  after="$(_zensu_vcs_review_snapshot "$provider" "$repoid" "$id" "$gh_host")" || return 1
  _zensu_vcs_review_assert_head "$after" "$head" || return 1
  _zensu_vcs_review_result "$status" "$marker" "$head" "$part_count" "$posted_count" "$url" "$provider"
)

_zensu_vcs_require_path() {
  if [ "$3" = - ]; then
    printf 'zensu-vcs: %s refused: the %s path is -, which names standard input, so %s\n' "$1" "$2" "$4" >&2
    return 1
  fi
}

_zensu_vcs_require_file() {
  _zensu_vcs_require_path "$@" || return 1
  if ! [ -f "$3" ] || ! [ -s "$3" ]; then
    printf 'zensu-vcs: %s refused: the %s file is missing or empty, so %s\n' "$1" "$2" "$4" >&2
    return 1
  fi
}

_zensu_vcs_post_review() {
  local provider="" repoid="" diffrefs="" id="" payload=""
  local pos=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider)       provider="${2:-}"; shift ;;
      --repo-id)        repoid="${2:-}"; shift ;;
      --diff-refs-json) diffrefs="${2:-}"; shift ;;
      --*) ;;
      *)
        case "$pos" in
          0) id="$1" ;;
          1) payload="$1" ;;
        esac
        pos=$((pos + 1)) ;;
    esac
    shift
  done
  [ -n "$provider" ] || return 1
  _zensu_vcs_is_num "$id" || return 1
  [ -n "$repoid" ] || return 1
  [ -n "$payload" ] || return 1
  case "$provider" in
    github|gitlab) ;;
    *) return 1 ;;
  esac
  _zensu_vcs_require_file post-review payload "$payload" 'nothing was posted' || return 1
  case "$provider" in
    github)
      _zensu_vcs_is_gh_repoid "$repoid" || return 1
      local host; host="$(_zensu_vcs_gh_host)" || return 1
      _zensu_vcs_gh_cmd "$host"
      local owner="${repoid%%/*}" name="${repoid#*/}"
      local argv=("${_zensu_vcs_gh_argv[@]}" api -X POST "repos/$owner/$name/pulls/$id/reviews" --input "$payload" --hostname "$host")
      if _zensu_vcs_dry; then printf '%s' "${argv[*]}"; return 0; fi
      local resp
      resp="$(_zensu_vcs_run 'post-review POST (gh api pulls reviews)' "${argv[@]}")" || return 1
      printf '%s' "$resp" | _zensu_vcs_json_http_url_field html_url ;;
    gitlab)
      _zensu_vcs_post_review_gitlab "$repoid" "$id" "$payload" "$diffrefs" ;;
    *) return 1 ;;
  esac
}

_zensu_vcs_post_review_gitlab() (
  local repoid="$1" id="$2" source_payload="$3" diffrefs="$4" payload=""
  command -v node >/dev/null 2>&1 || return 1
  _zensu_vcs_is_gl_repoid "$repoid" || return 1
  trap '[ -z "$payload" ] || rm -f -- "$payload"' EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  if ! { true < "$source_payload"; } 2>/dev/null; then
    printf 'zensu-vcs: post-review refused: the payload file cannot be read, so nothing was posted\n' >&2
    return 1
  fi
  if ! payload="$(mktemp "${TMPDIR:-/tmp}/zensu-vcs-payload.XXXXXXXX" 2>/dev/null)"; then
    payload=""
    printf 'zensu-vcs: post-review failed: no temporary file could be created\n' >&2
    return 1
  fi
  if ! { cat < "$source_payload" > "$payload"; } 2>/dev/null; then
    printf 'zensu-vcs: post-review failed: the payload could not be copied into its temporary file, so nothing was posted\n' >&2
    return 1
  fi
  local native_payload
  native_payload="$(_zensu_vcs_native_node_path "$payload")" || return 1
  if ! ZENSU_PL_PAYLOAD="$native_payload" node -e '
    var v;try{v=JSON.parse(require("fs").readFileSync(process.env.ZENSU_PL_PAYLOAD,"utf8"));}catch(_){process.exit(1);}
    if(!v||typeof v!=="object"||Array.isArray(v))process.exit(1);' 2>/dev/null; then
    printf 'zensu-vcs: post-review refused: the payload file is not a JSON object, so nothing was posted\n' >&2
    return 1
  fi
  if [ -z "$diffrefs" ]; then
    if _zensu_vcs_dry; then
      diffrefs='{"base_sha":"BASE_SHA","start_sha":"START_SHA","head_sha":"HEAD_SHA"}'
    else
      local diff_response
      diff_response="$(_zensu_vcs_run 'post-review diff refs (glab api merge_requests)' glab api "projects/$repoid/merge_requests/$id")" || return 1
      diffrefs="$(printf '%s' "$diff_response" | _zensu_vcs_normalize_diff_refs gitlab)" || return 1
    fi
  fi
  local ZPLAN='
    var fs=require("fs"),crypto=require("crypto");
    var mode=process.env.ZENSU_PL_MODE||"count";
    var idx=parseInt(process.env.ZENSU_PL_IDX||"0",10);
    var iid=process.env.ZENSU_PL_IID||"";
    var dr={};try{dr=JSON.parse(process.env.ZENSU_PL_DIFFREFS||"{}");}catch(_){}
    var pl;try{pl=JSON.parse(fs.readFileSync(process.env.ZENSU_PL_PAYLOAD,"utf8"));}catch(_){process.exit(1);}
    if(!pl||typeof pl!=="object"||Array.isArray(pl))process.exit(1);
    var plan=null;if(process.env.ZENSU_PL_ANCHORS){try{plan=JSON.parse(process.env.ZENSU_PL_ANCHORS);}catch(_){process.exit(1);}
      if(!plan||typeof plan!=="object"||!Array.isArray(plan.comments))process.exit(1);}
    function h(x){return crypto.createHash("sha256").update(String(x)).digest("hex").slice(0,8);}
    function mk(tag){return "<!-- zensu:pr"+iid+":"+tag+" -->";}
    function san(v){v=String(v);var o="";for(var z=0;z<v.length;z++){var cc=v.charCodeAt(z);if(cc>31||cc===9||cc===10||cc===13)o+=v[z];}return o;}
    function num(v){return /^[0-9]+$/.test(String(v))&&Number.isSafeInteger(Number(v))?Number(v):san(v);}
    var body=pl.body||"",event=pl.event||"COMMENT";
    var comments=Array.isArray(pl.comments)?pl.comments:[];
    var calls=[];
    var sTag=h(body);
    calls.push({kind:"notes",request:{body:san(mk(sTag)+"\n\n_Verdict: "+event+"_\n\n"+body)},marker:mk(sTag)});
    for(var i=0;i<comments.length;i++){
      var c=comments[i]||{},side=String(c.side||"RIGHT").toUpperCase();
      var hasLine=(c.line!=null&&String(c.line)!=="");
      var line=hasLine?c.line:"";
      var cTag=h((c.path||"")+"\n"+line+"\n"+(c.body||""));
      var request,a=null;
      if(hasLine&&plan){a=plan.comments[i];if(!a||a.kind!=="position")a=null;}
      else if(hasLine){a={old_path:c.path||"",new_path:c.path||"",old_line:side==="LEFT"?num(line):null,new_line:side==="LEFT"?null:num(line)};}
      if(a){
        var p={position_type:"text",base_sha:san(dr.base_sha||""),start_sha:san(dr.start_sha||""),head_sha:san(dr.head_sha||""),
          old_path:san(a.old_path),new_path:san(a.new_path)};
        if(a.old_line!=null)p.old_line=a.old_line;
        if(a.new_line!=null)p.new_line=a.new_line;
        request={body:san(mk(cTag)+"\n\n"+(c.body||"")),position:p};
      } else {
        request={body:san(mk(cTag)+"\n\n`"+(c.path||"")+"`: "+(c.body||""))};
      }
      calls.push({kind:"discussions",request:request,marker:mk(cTag),pos:hasLine});
    }
    if(mode==="count"){process.stdout.write(String(calls.length));return;}
    if(mode==="needpos"){var np=0;for(var q=0;q<calls.length;q++){if(calls[q].pos)np=1;}process.stdout.write(String(np));return;}
    if(mode==="markers"){process.stdout.write(calls.map(function(c){return c.marker;}).join("\n"));return;}
    var call=calls[idx];if(!call){process.exit(1);}
    var NUL=String.fromCharCode(0);
    process.stdout.write([call.marker,call.kind,JSON.stringify(call.request)].join(NUL)+NUL);
  '
  local n
  n="$(ZENSU_PL_MODE=count ZENSU_PL_PAYLOAD="$native_payload" ZENSU_PL_DIFFREFS="$diffrefs" ZENSU_PL_IID="$id" node -e "$ZPLAN" 2>/dev/null)"
  _zensu_vcs_is_num "$n" || return 1
  local anchors=""
  if ! _zensu_vcs_dry; then
    local needpos
    needpos="$(ZENSU_PL_MODE=needpos ZENSU_PL_PAYLOAD="$native_payload" ZENSU_PL_DIFFREFS="$diffrefs" ZENSU_PL_IID="$id" node -e "$ZPLAN" 2>/dev/null)"
    if [ "$needpos" = "1" ]; then
      local drb drh diffs_json
      drb="$(printf '%s' "$diffrefs" | _zensu_vcs_json_field base_sha)"
      drh="$(printf '%s' "$diffrefs" | _zensu_vcs_json_field head_sha)"
      { [ -n "$drb" ] && [ -n "$drh" ]; } || return 1
      diffs_json="$(_zensu_vcs_run 'post-review diffs (glab api diffs)' \
        glab api --paginate --output json "projects/$repoid/merge_requests/$id/diffs")" || return 1
      anchors="$(printf '%s' "$diffs_json" | _zensu_vcs_review_gitlab_diff_plan "$payload" "$diffrefs" "$drh")" || return 1
      [ -n "$anchors" ] || return 1
    fi
  fi
  local existing=""
  if ! _zensu_vcs_dry; then
    local inventory publisher wanted
    publisher="$(_zensu_vcs_review_gitlab_publisher_id 'post-review publisher id')" || return 1
    wanted="$(ZENSU_PL_MODE=markers ZENSU_PL_PAYLOAD="$native_payload" ZENSU_PL_DIFFREFS="$diffrefs" ZENSU_PL_IID="$id" node -e "$ZPLAN" 2>/dev/null)" && [ -n "$wanted" ] ||
      { printf 'zensu-vcs: post-review markers failed: the payload yields no part markers\n' >&2; return 1; }
    inventory="$(_zensu_vcs_review_fetch_inventory gitlab "$repoid" "$id" 'post-review existing')" || return 1
    existing="$(printf '%s' "$inventory" | _zensu_vcs_body_markers post "$publisher" "$wanted")" || return 1
  fi
  local i=0
  while [ "$i" -lt "$n" ]; do
    local all=() t
    while IFS= read -r -d '' t; do all[${#all[@]}]="$t"; done < <(ZENSU_PL_MODE=emit ZENSU_PL_IDX="$i" ZENSU_PL_PAYLOAD="$native_payload" ZENSU_PL_DIFFREFS="$diffrefs" ZENSU_PL_ANCHORS="$anchors" ZENSU_PL_IID="$id" node -e "$ZPLAN" 2>/dev/null)
    [ "${#all[@]}" -eq 3 ] || return 1
    local mkr="${all[0]}" kind="${all[1]}" request_json="${all[2]}"
    { [ -n "$mkr" ] && [ -n "$request_json" ]; } || return 1
    case "$kind" in notes|discussions) ;; *) return 1 ;; esac
    case $'\n'"$existing"$'\n' in
      *$'\n'"$mkr"$'\n'*) : ;;
      *) printf '%s' "$request_json" \
           | _zensu_vcs_gitlab_post_json 'post-review POST (glab api)' "projects/$repoid/merge_requests/$id/$kind" || return 1 ;;
    esac
    i=$((i + 1))
  done
  return 0
)

_zensu_vcs_extract_url() {
  command -v node >/dev/null 2>&1 || { grep -oE 'https?://[^[:space:]]+/(pull|merge_requests)/[0-9]+[^[:space:]]*' | head -n1 | tr -d '[:cntrl:]'; return 0; }
  node -e 'var s="";process.stdin.on("data",function(d){s+=d;});process.stdin.on("end",function(){var m=s.match(/https?:\/\/[^\s]*\/(?:pull|merge_requests)\/[0-9]+[^\s]*/);if(!m){m=s.match(/https?:\/\/[^\s]+/);}var u=m?m[0]:"",o="";for(var z=0;z<u.length;z++){var cc=u.charCodeAt(z);if(cc>=32&&cc!==127){o+=u[z];}}process.stdout.write(o);});'
}

_zensu_vcs_review_markers() {
  local provider="" repoid="" id=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider) provider="${2:-}"; shift ;;
      --repo-id)  repoid="${2:-}"; shift ;;
      --*) ;;
      *) [ -z "$id" ] && id="$1" ;;
    esac
    shift
  done
  _zensu_vcs_is_num "$id" || return 1
  local gh_host=""
  case "$provider" in
    github)
      _zensu_vcs_is_gh_repoid "$repoid" || return 1
      gh_host="$(_zensu_vcs_gh_host)" || return 1 ;;
    gitlab) _zensu_vcs_is_gl_repoid "$repoid" || return 1 ;;
    *) return 1 ;;
  esac
  command -v node >/dev/null 2>&1 || return 1
  local inventory
  inventory="$(_zensu_vcs_review_fetch_inventory "$provider" "$repoid" "$id" 'review-markers inventory' "$gh_host")" || return 1
  printf '%s' "$inventory" | _zensu_vcs_body_markers review
}

_zensu_vcs_body_markers() {
  command -v node >/dev/null 2>&1 || return 1
  MARKER_KIND="${1:-}" MARKER_PUBLISHER="${2:-}" MARKER_WANT="${3:-}" node -e '
    var fs=require("fs"),kind=process.env.MARKER_KIND;
    function fail(reason){fs.writeSync(2,"zensu-vcs: "+reason+"\n");process.exit(1);}
    var chunks=[];process.stdin.on("data",function(c){chunks.push(c);});process.stdin.on("end",function(){
      var raw=Buffer.concat(chunks);if(raw.length>32*1024*1024)fail(kind+" marker walk failed: the input exceeds 32 MiB");
      var data;try{data=JSON.parse(raw.toString("utf8"));}catch(_){fail(kind+" marker walk failed: the input is not JSON");}
      var re=null;
      if(process.env.MARKER_KIND==="review")re=/<!-- zensu-review:v1:[a-f0-9]{64}:[a-f0-9]{64}:[a-f0-9]{7,64}:[1-9][0-9]{0,5}:part=1\/[1-9][0-9]{0,5} -->/g;
      var want=null,publisher=process.env.MARKER_PUBLISHER||"";
      if(kind==="post"){
        if(!/^[1-9][0-9]*$/.test(publisher))fail("post marker walk failed: no publisher id");
        want=(process.env.MARKER_WANT||"").split("\n").filter(function(m){return m!=="";});
        if(!want.length)fail("post marker walk failed: no markers to look for");
      }
      if(!re&&!want)fail("marker walk failed: unknown marker kind");
      var seen={},out=[];
      function add(marker){if(!seen[marker]){seen[marker]=true;out.push(marker);}}
      function walk(value,depth){
        if(depth>64||value===null||typeof value!=="object")return;
        if(Array.isArray(value)){value.forEach(function(item){walk(item,depth+1);});return;}
        Object.keys(value).forEach(function(key){
          if(key==="body"&&typeof value[key]==="string"){
            if(re){(value[key].match(re)||[]).forEach(add);}
            else if(value.system!==true&&value.author&&typeof value.author==="object"&&String(value.author.id)===publisher){
              want.forEach(function(marker){if(value[key].indexOf(marker)===0)add(marker);});
            }
          }else{walk(value[key],depth+1);}
        });
      }
      walk(data,0);
      process.stdout.write(out.length?out.join("\n")+"\n":"");
    });'
}

_zensu_vcs_open_pr() {
  local provider="" base="" head="" title="" bodyfile=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider)  provider="${2:-}"; shift ;;
      --base)      base="${2:-}"; shift ;;
      --head)      head="${2:-}"; shift ;;
      --title)     title="${2:-}"; shift ;;
      --body-file) bodyfile="${2:-}"; shift ;;
      --*) ;;
      *) ;;
    esac
    shift
  done
  [ -n "$provider" ] || return 1
  [ -n "$base" ] || return 1
  [ -n "$head" ] || return 1
  [ -n "$title" ] || return 1
  [ -n "$bodyfile" ] || return 1
  _zensu_vcs_require_path open-pr body "$bodyfile" 'no forge call was made' || return 1
  local argv host
  case "$provider" in
    github)
      host="$(_zensu_vcs_gh_host)" || return 1
      _zensu_vcs_gh_cmd "$host"
      argv=("${_zensu_vcs_gh_ctx_argv[@]}" pr create --title "$title" --body-file "$bodyfile" --base "$base" --head "$head")
      if _zensu_vcs_dry; then printf '%s' "${argv[*]}"; return 0; fi
      [ -f "$bodyfile" ] || return 1 ;;
    gitlab)
      if ! _zensu_vcs_dry; then [ -f "$bodyfile" ] || return 1; fi
      local body=""
      if [ -f "$bodyfile" ] && ! body="$({ cat < "$bodyfile"; } 2>/dev/null)"; then
        printf 'zensu-vcs: open-pr refused: the body file cannot be read, so no forge call was made\n' >&2
        return 1
      fi
      argv=(glab mr create --title "$title" --description "$body" --source-branch "$head" --target-branch "$base" --yes)
      if _zensu_vcs_dry; then printf '%s' "${argv[*]}"; return 0; fi ;;
    *) return 1 ;;
  esac
  local out rc
  out="$("${argv[@]}" 2>&1)"; rc=$?
  [ "$rc" -eq 0 ] || { printf '%s' "$out" >&2; return "$rc"; }
  printf '%s' "$out" | _zensu_vcs_extract_url
}

_zensu_vcs_stream() (
  label="$1"; shift
  out_file=""; err_file=""
  trap '[ -z "$out_file" ] || rm -f -- "$out_file"; [ -z "$err_file" ] || rm -f -- "$err_file"' EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  if ! out_file="$(mktemp "${TMPDIR:-/tmp}/zensu-vcs-out.XXXXXXXX" 2>/dev/null)"; then
    out_file=""
    printf 'zensu-vcs: %s failed: no temporary file could be created\n' "$label" >&2
    exit 1
  fi
  if ! err_file="$(mktemp "${TMPDIR:-/tmp}/zensu-vcs-err.XXXXXXXX" 2>/dev/null)"; then
    err_file=""
    printf 'zensu-vcs: %s failed: no temporary file could be created\n' "$label" >&2
    exit 1
  fi
  "$@" >"$out_file" 2>"$err_file"; rc=$?
  if [ "$rc" -ne 0 ]; then
    _zensu_vcs_report_failure "$label" "$rc" "" "$(cat "$err_file" 2>/dev/null)"
    exit "$rc"
  fi
  cat -- "$out_file"
)

_zensu_vcs_render_gitlab_diff() {
  command -v node >/dev/null 2>&1 || return 1
  node -e '
    var fs=require("fs"),chunks=[];
    function fail(reason){fs.writeSync(2,"zensu-vcs: pr-diff failed: "+reason+"\n");process.exit(1);}
    process.stdin.on("data",function(c){chunks.push(c);});process.stdin.on("end",function(){
      var pages;try{pages=JSON.parse(Buffer.concat(chunks).toString("utf8"));}catch(_){fail("the diffs listing is not JSON");}
      var files=[],out=[],unsafe=/[\u0000-\u001f\u007f]/;
      function flatten(v,depth){
        if(!Array.isArray(v)||depth>8)fail("the diffs listing is not an array of pages");
        v.forEach(function(x){if(Array.isArray(x))flatten(x,depth+1);else files.push(x);});
      }
      function mode(m){return typeof m==="string"&&/^[0-7]{6}$/.test(m)?m:"";}
      flatten(pages,0);
      files.forEach(function(d){
        if(!d||typeof d!=="object")fail("an entry of the diffs listing is not an object");
        if(typeof d.old_path!=="string"||!d.old_path||typeof d.new_path!=="string"||!d.new_path
            ||unsafe.test(d.old_path)||unsafe.test(d.new_path))fail("an entry of the diffs listing names no valid path");
        var name=d.new_path;
        ["new_file","renamed_file","deleted_file","collapsed","too_large"].forEach(function(k){
          if(d[k]!=null&&typeof d[k]!=="boolean")fail("the entry for "+name+" carries a flag that is not a boolean");
        });
        ["a_mode","b_mode"].forEach(function(k){
          if(d[k]!=null&&(typeof d[k]!=="string"||!/^[0-7]{1,6}$/.test(d[k])))fail("the entry for "+name+" carries a file mode that is not octal");
        });
        if(typeof d.diff!=="string")fail("the entry for "+name+" carries a diff that is not text");
        if(d.too_large===true)fail("GitLab withheld the diff of "+name+" as too large");
        if(d.collapsed===true&&d.diff==="")fail("GitLab withheld the diff of "+name+" as collapsed");
        var a=mode(d.a_mode),b=mode(d.b_mode),added=d.new_file===true,removed=d.deleted_file===true;
        out.push("diff --git a/"+d.old_path+" b/"+d.new_path+"\n");
        if(added&&b)out.push("new file mode "+b+"\n");
        else if(removed&&a)out.push("deleted file mode "+a+"\n");
        else if(!added&&!removed&&a&&b&&a!==b)out.push("old mode "+a+"\nnew mode "+b+"\n");
        if(d.renamed_file===true)out.push("rename from "+d.old_path+"\nrename to "+d.new_path+"\n");
        if(d.diff!==""){
          out.push("--- "+(added?"/dev/null":"a/"+d.old_path)+"\n");
          out.push("+++ "+(removed?"/dev/null":"b/"+d.new_path)+"\n");
          out.push(d.diff.slice(-1)==="\n"?d.diff:d.diff+"\n");
        }
      });
      process.stdout.write(out.join(""));
    });'
}

_zensu_vcs_pr_diff() {
  local provider="" repoid="" id="" seen_provider=0 seen_repoid=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider) [ "$seen_provider" -eq 0 ] && [ $# -ge 2 ] || return 1; provider="$2"; seen_provider=1; shift ;;
      --repo-id) [ "$seen_repoid" -eq 0 ] && [ $# -ge 2 ] || return 1; repoid="$2"; seen_repoid=1; shift ;;
      -*) return 1 ;;
      *) [ -z "$id" ] || return 1; id="$1" ;;
    esac
    shift
  done
  _zensu_vcs_is_num "$id" || return 1
  local argv=() host listing
  case "$provider" in
    github)
      [ -z "$repoid" ] || _zensu_vcs_is_gh_repoid "$repoid" || return 1
      host="$(_zensu_vcs_gh_host)" || return 1
      _zensu_vcs_gh_cmd "$host"
      if [ -n "$repoid" ]; then
        argv=("${_zensu_vcs_gh_argv[@]}" pr diff -R "$host/$repoid" --color never -- "$id")
      else
        argv=("${_zensu_vcs_gh_ctx_argv[@]}" pr diff --color never -- "$id")
      fi
      if _zensu_vcs_dry; then printf '%s' "${argv[*]}"; return 0; fi
      _zensu_vcs_stream 'pr-diff (gh pr diff)' "${argv[@]}" ;;
    gitlab)
      if ! _zensu_vcs_is_gl_repoid "$repoid"; then
        printf 'zensu-vcs: pr-diff refused: GitLab needs --repo-id with the URL-encoded project path that the repo= line of --detect prints\n' >&2
        return 1
      fi
      argv=(glab api --paginate --output json "projects/$repoid/merge_requests/$id/diffs")
      if _zensu_vcs_dry; then printf '%s' "${argv[*]}"; return 0; fi
      command -v node >/dev/null 2>&1 || return 1
      listing="$(_zensu_vcs_run 'pr-diff (glab api diffs)' "${argv[@]}")" || return 1
      printf '%s' "$listing" | _zensu_vcs_render_gitlab_diff ;;
    *)
      printf 'zensu-vcs: pr-diff refused: --provider must be github or gitlab\n' >&2
      return 1 ;;
  esac
}

_zensu_vcs_edit_pr_body() {
  local provider="" repoid="" bodyfile="" id="" seen_provider=0 seen_repoid=0 seen_body=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider) [ "$seen_provider" -eq 0 ] && [ $# -ge 2 ] || return 1; provider="$2"; seen_provider=1; shift ;;
      --repo-id) [ "$seen_repoid" -eq 0 ] && [ $# -ge 2 ] || return 1; repoid="$2"; seen_repoid=1; shift ;;
      --body-file) [ "$seen_body" -eq 0 ] && [ $# -ge 2 ] || return 1; bodyfile="$2"; seen_body=1; shift ;;
      -*) return 1 ;;
      *) [ -z "$id" ] || return 1; id="$1" ;;
    esac
    shift
  done
  _zensu_vcs_is_num "$id" || return 1
  [ -n "$bodyfile" ] || return 1
  case "$provider" in
    github|gitlab) ;;
    *)
      printf 'zensu-vcs: edit-pr-body refused: --provider must be github or gitlab\n' >&2
      return 1 ;;
  esac
  _zensu_vcs_require_file edit-pr-body body "$bodyfile" 'no forge call was made' || return 1
  local argv=() host out native_body request_json
  case "$provider" in
    github)
      [ -z "$repoid" ] || _zensu_vcs_is_gh_repoid "$repoid" || return 1
      host="$(_zensu_vcs_gh_host)" || return 1
      _zensu_vcs_gh_cmd "$host"
      if [ -n "$repoid" ]; then
        argv=("${_zensu_vcs_gh_argv[@]}" pr edit -R "$host/$repoid" --body-file "$bodyfile" -- "$id")
      else
        argv=("${_zensu_vcs_gh_ctx_argv[@]}" pr edit --body-file "$bodyfile" -- "$id")
      fi
      if _zensu_vcs_dry; then printf '%s' "${argv[*]}"; return 0; fi
      out="$(_zensu_vcs_run 'edit-pr-body (gh pr edit)' "${argv[@]}")" || return 1
      printf '%s' "$out" | _zensu_vcs_extract_url ;;
    gitlab)
      _zensu_vcs_is_gl_repoid "$repoid" || return 1
      command -v node >/dev/null 2>&1 || return 1
      native_body="$(_zensu_vcs_native_node_path "$bodyfile")" || return 1
      request_json="$(BODY_FILE="$native_body" node -e 'process.stdout.write(JSON.stringify({description:require("fs").readFileSync(process.env.BODY_FILE,"utf8")}))')" || return 1
      if _zensu_vcs_dry; then
        printf '%s' "$request_json" | _zensu_vcs_gitlab_send_json 'edit-pr-body PUT (glab api merge_requests)' PUT "projects/$repoid/merge_requests/$id"
        return 0
      fi
      out="$(printf '%s' "$request_json" | _zensu_vcs_gitlab_send_json 'edit-pr-body PUT (glab api merge_requests)' PUT "projects/$repoid/merge_requests/$id")" || return 1
      printf '%s' "$out" | _zensu_vcs_json_http_url_field web_url ;;
  esac
}

_zensu_vcs_post_comment() {
  local provider="" repoid="" id="" payload="" pos=0 seen_provider=0 seen_repoid=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider) [ "$seen_provider" -eq 0 ] && [ $# -ge 2 ] || return 1; provider="$2"; seen_provider=1; shift ;;
      --repo-id) [ "$seen_repoid" -eq 0 ] && [ $# -ge 2 ] || return 1; repoid="$2"; seen_repoid=1; shift ;;
      -?*) return 1 ;;
      *)
        case "$pos" in
          0) id="$1" ;;
          1) payload="$1" ;;
          *) return 1 ;;
        esac
        pos=$((pos + 1)) ;;
    esac
    shift
  done
  case "$provider" in
    github) ;;
    gitlab)
      printf 'zensu-vcs: --post-comment is the GitHub per-comment fallback; GitLab posts every comment as its own discussion through --post-review\n' >&2
      return 1 ;;
    *) return 1 ;;
  esac
  _zensu_vcs_is_num "$id" || return 1
  _zensu_vcs_is_gh_repoid "$repoid" || return 1
  [ -n "$payload" ] || return 1
  _zensu_vcs_require_file post-comment payload "$payload" 'nothing was posted' || return 1
  local host resp owner="${repoid%%/*}" name="${repoid#*/}"
  host="$(_zensu_vcs_gh_host)" || return 1
  _zensu_vcs_gh_cmd "$host"
  local argv=("${_zensu_vcs_gh_argv[@]}" api -X POST "repos/$owner/$name/pulls/$id/comments" --input "$payload" --hostname "$host")
  if _zensu_vcs_dry; then printf '%s' "${argv[*]}"; return 0; fi
  resp="$(_zensu_vcs_run 'post-comment POST (gh api pulls comments)' "${argv[@]}")" || return 1
  printf '%s' "$resp" | _zensu_vcs_json_http_url_field html_url
}

_zensu_vcs_normalize_review() {
  local review="${1:-}"
  command -v node >/dev/null 2>&1 || return 1
  REVIEW_ID="$review" node -e '
    var fs=require("fs"),chunks=[];
    function fail(reason){fs.writeSync(2,"zensu-vcs: fetch-review failed: "+reason+"\n");process.exit(1);}
    process.stdin.on("data",function(c){chunks.push(c);});process.stdin.on("end",function(){
      var s=Buffer.concat(chunks).toString("utf8"),cut=s.indexOf("\u0000"),r,pages;
      if(cut<0)fail("the comments listing is missing");
      try{r=JSON.parse(s.slice(0,cut));}catch(_){fail("the review answer is not JSON");}
      try{pages=JSON.parse(s.slice(cut+1));}catch(_){fail("the comments listing is not JSON");}
      var want=Number(process.env.REVIEW_ID),unsafe=/[\u0000-\u001f\u007f]/,author="",submitted="",url,seen={},count=0;
      if(!r||typeof r!=="object"||Array.isArray(r)||!Number.isSafeInteger(r.id)||r.id<1||r.id!==want)fail("the answer is not review "+process.env.REVIEW_ID);
      if(typeof r.state!=="string"||!r.state||r.state.length>64||unsafe.test(r.state))fail("the review carries no state");
      if(r.user!=null){
        if(typeof r.user!=="object"||Array.isArray(r.user)||(r.user.login!=null&&(typeof r.user.login!=="string"||unsafe.test(r.user.login))))fail("the review author is malformed");
        author=r.user.login||"";
      }
      if(r.submitted_at!=null){
        if(typeof r.submitted_at!=="string"||unsafe.test(r.submitted_at))fail("the review submission time is malformed");
        submitted=r.submitted_at;
      }
      url=r.html_url;
      try{
        if(typeof url!=="string"||/[\s\u0000-\u001f\u007f]/.test(url))throw new Error();
        var u=new URL(url);if(!["http:","https:"].includes(u.protocol)||!u.hostname||u.username||u.password)throw new Error();
      }catch(_){fail("the review carries no valid URL");}
      function walk(v,depth){
        if(!Array.isArray(v)||depth>2)fail("the comments listing is not an array of pages");
        v.forEach(function(c){
          if(Array.isArray(c)){walk(c,depth+1);return;}
          if(!c||typeof c!=="object"||!Number.isSafeInteger(c.id)||c.id<1)fail("a comment of the listing is malformed");
          if(c.pull_request_review_id!=null&&c.pull_request_review_id!==want)fail("the listing holds a comment of another review");
          if(!Object.prototype.hasOwnProperty.call(seen,c.id)){seen[c.id]=true;count++;}
        });
      }
      walk(pages,0);
      process.stdout.write(JSON.stringify({id:String(r.id),state:r.state,author:author,submittedAt:submitted,url:url,comments:count}));
    });'
}

_zensu_vcs_fetch_review() {
  local provider="" repoid="" id="" review="" pos=0 seen_provider=0 seen_repoid=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider) [ "$seen_provider" -eq 0 ] && [ $# -ge 2 ] || return 1; provider="$2"; seen_provider=1; shift ;;
      --repo-id) [ "$seen_repoid" -eq 0 ] && [ $# -ge 2 ] || return 1; repoid="$2"; seen_repoid=1; shift ;;
      -*) return 1 ;;
      *)
        case "$pos" in
          0) id="$1" ;;
          1) review="$1" ;;
          *) return 1 ;;
        esac
        pos=$((pos + 1)) ;;
    esac
    shift
  done
  case "$provider" in
    github) ;;
    gitlab)
      printf 'zensu-vcs: --fetch-review reads a GitHub review object, which GitLab does not have\n' >&2
      return 1 ;;
    *) return 1 ;;
  esac
  _zensu_vcs_is_num "$id" || return 1
  _zensu_vcs_is_num "$review" || return 1
  _zensu_vcs_is_gh_repoid "$repoid" || return 1
  local host review_json comments_json owner="${repoid%%/*}" name="${repoid#*/}"
  host="$(_zensu_vcs_gh_host)" || return 1
  _zensu_vcs_gh_cmd "$host"
  local review_argv=("${_zensu_vcs_gh_argv[@]}" api "repos/$owner/$name/pulls/$id/reviews/$review" --hostname "$host")
  local comments_argv=("${_zensu_vcs_gh_argv[@]}" api --paginate --slurp "repos/$owner/$name/pulls/$id/reviews/$review/comments?per_page=100" --hostname "$host")
  if _zensu_vcs_dry; then printf '%s\n%s\n' "${review_argv[*]}" "${comments_argv[*]}"; return 0; fi
  review_json="$(_zensu_vcs_run 'fetch-review (gh api pulls reviews)' "${review_argv[@]}")" || return 1
  comments_json="$(_zensu_vcs_run 'fetch-review comments (gh api pulls review comments)' "${comments_argv[@]}")" || return 1
  { printf '%s' "$review_json"; printf '\0'; printf '%s' "$comments_json"; } | _zensu_vcs_normalize_review "$review"
}

export -f _zensu_vcs_clamp_diag _zensu_vcs_report_failure _zensu_vcs_run _zensu_vcs_native_node_path _zensu_vcs_remote_url _zensu_vcs_split_url _zensu_vcs_classify_host _zensu_vcs_probeable_host _zensu_vcs_probe _zensu_vcs_marker _zensu_vcs_api_base _zensu_vcs_repo_id _zensu_vcs_cli_for _zensu_vcs_auth_state _zensu_vcs_detect _zensu_vcs_gh_host_valid _zensu_vcs_ssh_alias_valid _zensu_vcs_inside_repo _zensu_vcs_pinned_host _zensu_vcs_sole_remote_url _zensu_vcs_gh_host _zensu_vcs_gh_cmd _zensu_vcs_is_num _zensu_vcs_is_id _zensu_vcs_is_gh_repoid _zensu_vcs_is_gl_repoid _zensu_vcs_map_state _zensu_vcs_normalize_pr _zensu_vcs_normalize_threads _zensu_vcs_dry _zensu_vcs_pr_state _zensu_vcs_locate_pr _zensu_vcs_fetch_threads _zensu_vcs_resolve_thread _zensu_vcs_json_field _zensu_vcs_json_http_url_field _zensu_vcs_normalize_scout _zensu_vcs_normalize_diff_refs _zensu_vcs_scout_pr _zensu_vcs_fetch_pr_ref _zensu_vcs_diff_refs _zensu_vcs_snapshot_review_payload _zensu_vcs_review_payload_meta _zensu_vcs_review_marker _zensu_vcs_review_inventory _zensu_vcs_review_snapshot _zensu_vcs_review_fetch_inventory _zensu_vcs_review_assert_head _zensu_vcs_review_present_parts _zensu_vcs_review_full_parts _zensu_vcs_review_has_part _zensu_vcs_review_validate_diffrefs _zensu_vcs_review_gitlab_diff_plan _zensu_vcs_review_gitlab_manifest _zensu_vcs_review_gitlab_publisher_id _zensu_vcs_review_gitlab_call _zensu_vcs_gitlab_send_json _zensu_vcs_gitlab_post_json _zensu_vcs_review_result _zensu_vcs_reconcile_review _zensu_vcs_require_path _zensu_vcs_require_file _zensu_vcs_post_review _zensu_vcs_post_review_gitlab _zensu_vcs_extract_url _zensu_vcs_review_markers _zensu_vcs_body_markers _zensu_vcs_open_pr _zensu_vcs_no_pr_message _zensu_vcs_review_summary _zensu_vcs_normalize_review_summary _zensu_vcs_conventions _zensu_vcs_stream _zensu_vcs_render_gitlab_diff _zensu_vcs_pr_diff _zensu_vcs_edit_pr_body _zensu_vcs_post_comment _zensu_vcs_normalize_review _zensu_vcs_fetch_review 2>/dev/null || true

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  case "${1:-}" in
    --detect)         _zensu_vcs_detect "$@" ;;
    --pr-state)       shift; _zensu_vcs_pr_state "$@" ;;
    --locate-pr)      shift; _zensu_vcs_locate_pr "$@" ;;
    --fetch-threads)  shift; _zensu_vcs_fetch_threads "$@" ;;
    --resolve-thread) shift; _zensu_vcs_resolve_thread "$@" ;;
    --scout-pr)       shift; _zensu_vcs_scout_pr "$@" ;;
    --fetch-pr-ref)   shift; _zensu_vcs_fetch_pr_ref "$@" ;;
    --diff-refs)      shift; _zensu_vcs_diff_refs "$@" ;;
    --reconcile-review) shift; _zensu_vcs_reconcile_review "$@" ;;
    --post-review)    shift; _zensu_vcs_post_review "$@" ;;
    --open-pr)        shift; _zensu_vcs_open_pr "$@" ;;
    --review-markers) shift; _zensu_vcs_review_markers "$@" ;;
    --review-summary) shift; _zensu_vcs_review_summary "$@" ;;
    --conventions)    shift; _zensu_vcs_conventions "$@" ;;
    --pr-diff)        shift; _zensu_vcs_pr_diff "$@" ;;
    --edit-pr-body)   shift; _zensu_vcs_edit_pr_body "$@" ;;
    --post-comment)   shift; _zensu_vcs_post_comment "$@" ;;
    --fetch-review)   shift; _zensu_vcs_fetch_review "$@" ;;
    *) printf 'usage: zensu-vcs.sh --detect|--pr-state|--locate-pr|--fetch-threads|--resolve-thread|--scout-pr|--fetch-pr-ref|--diff-refs|--reconcile-review|--post-review|--open-pr|--review-markers|--review-summary|--conventions|--pr-diff|--edit-pr-body|--post-comment|--fetch-review [--provider github|gitlab] [--repo-id R] [--repo DIR] [--template PATH] [--reply TEXT] [--diff-refs-json JSON] [--expected-head SHA] [--operation-key KEY] [--base B] [--head H] [--title T] [--body-file F] [args]\n' >&2; exit 2 ;;
  esac
fi
