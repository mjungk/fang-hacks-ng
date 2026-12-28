#!/bin/sh
# =====================================================================
# func.cgi - shared CGI helpers for the FangHacks NG web interface
#
#  * Safe query-string / POST parsing  (NO eval on user input!)
#  * Optional password protection of the whole web interface
#  * Reusable HTML markup so every page looks the same
#
# Sourced by: status, action, network, scripts, log
# =====================================================================

# The vfat web-interface files are always symlinked into
# /tmp/www/cgi-bin on the camera, so this absolute path is the most
# reliable way for the pages to pull this library in.  Pages first try
# that, then relative forms for other setups.

# put the hacks' own tools first in PATH so install/cmp/md5sum/sort etc.
# resolve to the supplied busybox (the vendor PATH may lack them).
# Safe on every page even when the data partition is not mounted yet.
if [ -f /media/mmcblk0p2/data/etc/profile ]; then
  # shellcheck disable=SC1091
  . /media/mmcblk0p2/data/etc/profile 2>/dev/null
fi

# ---------------------------------------------------------------------
# 1. Parse GET/POST parameters into F_<name> variables.
#    Names are strictly validated, values are URL-decoded.
#    User input must never reach eval: it would allow arbitrary
#    command execution via the query string.
# ---------------------------------------------------------------------
parse_query()
{
  QS="${QUERY_STRING}"
  if [ "$REQUEST_METHOD" = "POST" ]; then
    POST_DATA=""
    if [ "${CONTENT_LENGTH:-0}" -gt 0 ] 2>/dev/null; then
      POST_DATA="$(dd bs=1 count="$CONTENT_LENGTH" 2>/dev/null)"
    fi
    if [ -n "$POST_DATA" ] && [ -n "$QS" ]; then
      QS="${POST_DATA}&${QS}"
    elif [ -n "$POST_DATA" ]; then
      QS="${POST_DATA}"
    fi
  fi

  if [ -z "$QS" ]; then
    return 0
  fi

  _IFS="$IFS"
  IFS="&"
  for _PAIR in $QS; do
    _NAME="${_PAIR%%=*}"
    _VAL="${_PAIR#*=}"
    IFS="$_IFS"

    # Only accept simple alphanumeric names - never anything else
    case "$_NAME" in
      ''|*[!A-Za-z0-9_]*) continue ;;
    esac

    # URL-decode value, then assign through positional params (no eval of data)
    # - escape any literal backslash first so printf %b can't interpret it
    # - then turn %XX into \xHH, and printf %b turns those back into bytes
    _DEC="$(printf '%s' "$_VAL" | sed 's/\\/\\\\/g; s/+/ /g; s/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g')"
    _VAL="$(printf '%b' "$_DEC" 2>/dev/null)"

    set -- "F_$_NAME" "$_VAL"
    eval "$1=\$2"
    shift 2
  done
  IFS="$_IFS"
  unset _IFS _PAIR _NAME _VAL _DEC
}

# ---------------------------------------------------------------------
# 2. Optional password protection
#    Set WEB_PASSWORD=... in /etc/fang_hacks.cfg (or the webif) to
#    require a password for every page.  Login sets a cookie.
# ---------------------------------------------------------------------
hash_str()
{
  for _C in md5sum sha1sum cksum; do
    # the vendor shell has no "command" builtin
    if type "$_C" >/dev/null 2>&1; then
      printf '%s' "$1" | "$_C" 2>/dev/null | cut -d' ' -f1
      return 0
    fi
  done
  printf '%s' "$1"
}

check_auth()
{
  AUTH_OK=1
  AUTH_SET_COOKIE=""
  # load the device config so WEB_PASSWORD is known even when the
  # calling page did not source it yet
  if [ -f /etc/fang_hacks.cfg ]; then
    # shellcheck disable=SC1091
    . /etc/fang_hacks.cfg
  fi
  if [ -z "${WEB_PASSWORD}" ]; then
    return 0
  fi

  _TOKEN="$(hash_str "$WEB_PASSWORD")"
  _COOKIE="${HTTP_COOKIE:-}"
  # cookie is "fh_auth=<token>"
  case ";$_COOKIE;" in
    *";fh_auth=$_TOKEN;"*) AUTH_OK=1 ;;
    *)
      if [ -n "$F_auth_pw" ] && [ "$F_auth_pw" = "$WEB_PASSWORD" ]; then
        # login POST - hand the token to html_headers() so the
        # Set-Cookie header is emitted together with Content-type
        AUTH_SET_COOKIE="$_TOKEN"
        AUTH_OK=1
      else
        AUTH_OK=0
      fi
      ;;
  esac
  unset _TOKEN _COOKIE
}

# Emit the HTTP response headers for an HTML page.  Must be called AFTER
# check_auth(), because a successful login adds a Set-Cookie header.
html_headers()
{
  echo "Content-type: text/html; charset=utf-8"
  echo "Cache-Control: no-store"
  if [ -n "${AUTH_SET_COOKIE:-}" ]; then
    echo "Set-Cookie: fh_auth=$AUTH_SET_COOKIE; Path=/; HttpOnly; SameSite=Lax"
  fi
  echo ""
}

auth_denied_page()
{
  html_headers
  html_header "Login" "login"
  cat <<'EOF'
<form class="login" method="post" action="">
  <svg class="i"><use href="#i-lock"/></svg>
  <h1>Log in</h1>
  <div class="field">
    <label for="auth_pw">Password</label>
    <div class="pw"><input type="password" name="auth_pw" id="auth_pw" autocomplete="current-password" autofocus required/></div>
  </div>
  <button class="btn btn-p" type="submit">Log in</button>
  <details class="help"><summary>Forgot the password?</summary>
  <p>Clear <code>WEB_PASSWORD</code> in <code>/etc/fang_hacks.cfg</code> over SSH, or start the
  camera with the rescue configuration on the SD card.</p></details>
</form>
EOF
  html_footer
}

# ---------------------------------------------------------------------
# 3. HTML helpers / shared style
# ---------------------------------------------------------------------
nav_item()
{
  # $1 page key  $2 label  $3 icon
  _CUR=""
  [ "$1" = "$_ACTIVE" ] && _CUR=' class="on" aria-current="page"'
  echo "<a href=\"/cgi-bin/$1\"$_CUR><svg class=\"i\"><use href=\"#i-$3\"/></svg><span>$2</span></a>"
}

icon() { echo "<svg class=\"i\" aria-hidden=\"true\"><use href=\"#i-$1\"/></svg>"; }

# Expandable section: sec_open <id> <icon> <title> <description> <value> [open]
# title, description and value are HTML - esc() user data first.
# "saved" instead of "open" wins over the state remembered by the browser.
sec_open()
{
  _OP="${6:+ open}"
  [ "$6" = saved ] && _OP=" open data-saved"
  echo "<details class=\"sec\" id=\"$1\"$_OP><summary>$(icon "$2")<span class=\"st\"><b>$3</b><small>$4</small></span><span class=\"sv\">$5</span><svg class=\"i chev\" aria-hidden=\"true\"><use href=\"#i-chev\"/></svg></summary><div class=\"sb\">"
}
sec_close() { echo "</div></details>"; }

# Switch row: toggle <name> <checked 0|1> <title> <description> [extra attributes]
toggle()
{
  _CK=""; [ "$2" = 1 ] && _CK=" checked"
  echo "<label class=\"tg\"><span><b>$3</b><small>$4</small></span><input type=\"checkbox\" role=\"switch\" name=\"$1\" value=\"1\"$_CK $5/></label>"
}

# <option>, marked as selected when $1 equals $2
option()
{
  if [ "$1" = "$2" ]; then echo "<option value=\"$1\" selected>$3</option>"
  else echo "<option value=\"$1\">$3</option>"; fi
}

# A stored password is never sent to the browser.  Its field shows a random
# number of stars instead, and a value of only stars means "unchanged".
stars()
{
  _N=$(( ($$ + ${#1}) % 7 ))
  _S="********"
  while [ "$_N" -gt 0 ]; do _S="$_S*"; _N=$((_N - 1)); done
  echo "$_S"
}
is_stars() { case "$1" in ''|*[!*]*) return 1 ;; *) return 0 ;; esac; }

# Password field: pw_field <id/name> <label> <stored password> [extra attributes]
pw_field()
{
  _V=""; [ -n "$3" ] && _V="$(stars "$3")"
  echo "<div class=\"field\"><label for=\"$1\">$2</label><div class=\"pw\"><input type=\"password\" id=\"$1\" name=\"$1\" value=\"$_V\" autocomplete=\"new-password\" $4/></div></div>"
}

# Message the user can dismiss: toast ok|err <plain text>
toast()
{
  _IC=check; _RL=status; [ "$1" = ok ] || { _IC=alert; _RL=alert; }
  echo "<div class=\"toast $1\" role=\"$_RL\">$(icon $_IC)<span>$(esc "$2")</span><button type=\"button\" class=\"ib\" data-close aria-label=\"Close\">$(icon x)</button></div>"
}

# The rescue config replaces /etc/fang_hacks.cfg at the next boot.  It is
# switched off after that, so this only shows when that failed or is due.
rescue_notice()
{
  for _p in /media/mmcblk0p1 /media/mmcblk1p1; do
    [ -f "$_p/bootstrap/fang_hacks_rescue.cfg" ] || continue
    echo "<div class=\"note\">$(icon alert)<span><b>Rescue mode is active.</b> $1 It then turns off by itself. If this message comes back, rename <code>bootstrap/fang_hacks_rescue.cfg</code> on the SD card.</span></div>"
    return
  done
}

html_header()
{
  _TITLE="$1"
  _ACTIVE="$2"

  # "Fang Hacks" must stay in the page: the keep-alive loop in
  # snx_autorun.sh looks for it and restarts the web server without it.
  cat <<EOF
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8"/>
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover"/>
<meta name="application-name" content="Fang Hacks"/>
<meta name="theme-color" content="#0f1729"/>
<title>${_TITLE} | FangHacks NG</title>
EOF
  cat <<'EOF'
<link rel="icon" type="image/svg+xml"
      href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'%3E%3Crect width='15' height='15' x='0.5' y='0.5' fill='%23ffffff' stroke='%23c9c9c9'/%3E%3Ccircle cx='8' cy='8' r='4.8' fill='%23000'/%3E%3C/svg%3E"/>
<style>
:root{--bg:#0f1729;--panel:#1b2436;--panel2:#222f45;--line:#2c3a55;--ctl:#5b6d8f;--txt:#e3e9f2;--mut:#a3b0c7;--acc:#4f9cf9;--btn:#2468c4;--ok:#35c283;--warn:#e8b339;--err:#f0857d;color-scheme:dark}
*{box-sizing:border-box}
[hidden]{display:none!important}
body{margin:0;background:var(--bg);color:var(--txt);font:15px/1.5 system-ui,-apple-system,"Segoe UI",Roboto,Helvetica,Arial,sans-serif;-webkit-font-smoothing:antialiased}
a{color:var(--acc)}
h1{font-size:20px;margin:0 0 16px}
code,.mono{font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:.92em;overflow-wrap:anywhere}
small,.small{font-size:13px;color:var(--mut)}
:focus-visible{outline:2px solid var(--acc);outline-offset:2px}
.i{width:20px;height:20px;flex:none;fill:none;stroke:currentColor;stroke-width:2;stroke-linecap:round;stroke-linejoin:round}
.top{border-bottom:1px solid var(--line);background:var(--panel)}
.top>div{max-width:960px;margin:0 auto;padding:10px 16px;display:flex;align-items:center;justify-content:space-between;gap:16px}
.brand{font-size:18px;font-weight:700;color:var(--txt);text-decoration:none;white-space:nowrap}
.brand b{color:var(--acc)}
nav{display:flex;gap:4px}
nav a{display:flex;align-items:center;gap:7px;padding:9px 12px;border-radius:8px;color:var(--mut);text-decoration:none;font-size:14px}
nav a:hover{color:var(--txt);background:var(--panel2)}
nav a.on{color:#fff;background:var(--btn)}
nav .i{width:18px;height:18px}
main{max-width:760px;margin:0 auto;padding:20px 16px 40px}
main.wide{max-width:960px}
.sec{background:var(--panel);border:1px solid var(--line);border-radius:12px;margin-bottom:10px}
.sec>summary{display:flex;align-items:center;gap:12px;padding:14px 16px;min-height:60px;cursor:pointer;list-style:none;border-radius:12px}
.sec>summary::-webkit-details-marker{display:none}
.sec>summary:hover{background:var(--panel2)}
.sec>summary>.i:first-child{color:var(--acc)}
.st{flex:1;min-width:0}
.st b,.st small{display:block}
.sv{color:var(--mut);font-size:13px;text-align:right;max-width:45%;overflow-wrap:anywhere}
.chev{color:var(--mut);transition:transform .15s}
.sec[open]>summary .chev{transform:rotate(180deg)}
.sb{padding:4px 16px 16px}
.sb>p:first-child{margin-top:0}
.field{margin:0 0 16px}
.field>label,.lbl{display:block;margin-bottom:6px;font-weight:600;font-size:14px}
.field small{display:block;margin-top:5px}
.cols{display:grid;grid-template-columns:repeat(auto-fit,minmax(240px,1fr));gap:0 16px}
input,select{border:1px solid var(--ctl);background:var(--panel2);color:var(--txt);border-radius:8px;padding:10px 12px;font:inherit;width:100%;min-height:44px}
input[type=color]{padding:4px;width:72px}
input:disabled,select:disabled{opacity:.5}
.pw{position:relative}
.pw input{padding-right:48px}
.pw .ib{position:absolute;right:1px;top:0}
.tg{display:flex;align-items:center;justify-content:space-between;gap:16px;padding:8px 0;margin-bottom:12px;cursor:pointer}
.tg b,.tg small{display:block}
.tg b{font-size:14px}
input[role=switch]{appearance:none;-webkit-appearance:none;flex:none;width:46px;min-height:26px;height:26px;padding:0;border-radius:99px;background:var(--line);position:relative;cursor:pointer;transition:background .15s}
input[role=switch]::after{content:"";position:absolute;top:3px;left:3px;width:18px;height:18px;border-radius:50%;background:var(--mut);transition:transform .15s}
input[role=switch]:checked{background:var(--ok);border-color:var(--ok)}
input[role=switch]:checked::after{transform:translateX(20px);background:#fff}
button,.btn{font:inherit;cursor:pointer}
.btn{display:inline-flex;align-items:center;justify-content:center;gap:8px;min-height:44px;padding:9px 18px;border-radius:8px;border:1px solid var(--ctl);background:var(--panel2);color:var(--txt);text-decoration:none;font-weight:600;font-size:14px}
.btn:hover{border-color:var(--acc)}
.btn-p{background:var(--btn);border-color:var(--btn);color:#fff}
.btn-err{color:var(--err);border-color:var(--err)}
.btn:disabled{opacity:.6;cursor:progress}
.btns{display:flex;flex-wrap:wrap;gap:10px}
.ib{display:inline-flex;align-items:center;justify-content:center;width:44px;height:44px;border:0;border-radius:8px;background:none;color:var(--mut)}
.ib:hover{color:var(--txt);background:var(--line)}
.badge{display:inline-block;padding:2px 10px;border-radius:99px;font-size:12px;font-weight:600;white-space:nowrap;background:rgba(146,161,187,.18);color:var(--mut)}
.badge.ok{background:rgba(53,194,131,.15);color:var(--ok)}
.badge.warn{background:rgba(232,179,57,.15);color:var(--warn)}
.badge.err{background:rgba(229,103,94,.15);color:var(--err)}
.toast,.note{display:flex;align-items:center;gap:12px;padding:10px 14px;border-radius:10px;margin-bottom:14px;background:var(--panel);border:1px solid var(--line);border-left:4px solid var(--ok)}
.toast{padding:4px 4px 4px 14px}
.toast>span,.note>span{flex:1;min-width:0;white-space:pre-line;overflow-wrap:anywhere;padding:6px 0}
.toast.ok>.i{color:var(--ok)}
.toast.err,.note{border-left-color:var(--err)}
.toast.err>.i{color:var(--err)}
.note{border-left-color:var(--warn);font-size:14px}
.note>span{white-space:normal}
.note>.i{color:var(--warn)}
.kv{display:grid;grid-template-columns:minmax(110px,1fr) 2fr;gap:8px 16px;margin:0}
.kv dt{color:var(--mut)}
.kv dd{margin:0;overflow-wrap:anywhere}
.task{padding:12px 0;border-top:1px solid var(--line);display:flex;align-items:center;gap:12px}
.task:first-child{border-top:0}
.task span{flex:1}
.task b,.task small{display:block}
pre.log{background:#0b1220;border:1px solid var(--line);border-radius:10px;padding:12px;overflow:auto;max-height:70vh;font-size:12.5px;line-height:1.45;white-space:pre-wrap;overflow-wrap:anywhere;margin:0}
.head{display:flex;align-items:center;justify-content:space-between;gap:12px;margin-bottom:12px}
.head h1{margin:0}
hr{border:0;border-top:1px solid var(--line);margin:20px 0}
.login{max-width:360px;margin:8vh auto 0;background:var(--panel);border:1px solid var(--line);border-radius:12px;padding:24px}
.login>.i{width:32px;height:32px;color:var(--acc)}
.login .btn{width:100%}
.help{margin-top:16px;color:var(--mut);font-size:13px}
.help summary{cursor:pointer}
@media (max-width:720px){
  nav{position:fixed;z-index:9;left:0;right:0;bottom:0;gap:0;background:var(--panel);border-top:1px solid var(--line);padding:4px 4px calc(4px + env(safe-area-inset-bottom))}
  nav a{flex:1;flex-direction:column;gap:2px;padding:6px 2px;font-size:12px;min-width:0}
  nav a.on{background:none;color:var(--acc)}
  nav .i{width:22px;height:22px}
  main{padding:14px 12px calc(90px + env(safe-area-inset-bottom))}
  input,select{font-size:16px}
  .sb>form>.btn-p,form>.save{width:100%}
}
@media (prefers-reduced-motion:reduce){*{transition:none!important}}
</style>
</head>
<body>
<svg width="0" height="0" style="position:absolute" aria-hidden="true"><defs>
<symbol id="i-cam" viewBox="0 0 24 24"><path d="M23 7l-7 5 7 5z"/><rect x="1" y="5" width="15" height="14" rx="2"/></symbol>
<symbol id="i-wifi" viewBox="0 0 24 24"><path d="M5 12.5a11 11 0 0 1 14 0M1.5 9a16 16 0 0 1 21 0M8.5 16.1a6 6 0 0 1 7 0M12 20h.01"/></symbol>
<symbol id="i-layers" viewBox="0 0 24 24"><path d="M12 2L2 7l10 5 10-5zM2 17l10 5 10-5M2 12l10 5 10-5"/></symbol>
<symbol id="i-sliders" viewBox="0 0 24 24"><path d="M4 21v-7M4 10V3M12 21v-9M12 8V3M20 21v-5M20 12V3M1 14h6M9 8h6M17 16h6"/></symbol>
<symbol id="i-file" viewBox="0 0 24 24"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8zM14 2v6h6M16 13H8M16 17H8"/></symbol>
<symbol id="i-chev" viewBox="0 0 24 24"><path d="M6 9l6 6 6-6"/></symbol>
<symbol id="i-x" viewBox="0 0 24 24"><path d="M18 6L6 18M6 6l12 12"/></symbol>
<symbol id="i-check" viewBox="0 0 24 24"><path d="M20 6L9 17l-5-5"/></symbol>
<symbol id="i-alert" viewBox="0 0 24 24"><path d="M10.3 3.9L1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0zM12 9v4M12 17h.01"/></symbol>
<symbol id="i-play" viewBox="0 0 24 24"><path d="M6 3l14 9-14 9z"/></symbol>
<symbol id="i-stop" viewBox="0 0 24 24"><rect x="5" y="5" width="14" height="14" rx="2"/></symbol>
<symbol id="i-redo" viewBox="0 0 24 24"><path d="M23 4v6h-6M20.5 15a9 9 0 1 1-2.1-9.4L23 10"/></symbol>
<symbol id="i-code" viewBox="0 0 24 24"><path d="M16 18l6-6-6-6M8 6l-6 6 6 6"/></symbol>
<symbol id="i-eye" viewBox="0 0 24 24"><path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8S1 12 1 12z"/><circle cx="12" cy="12" r="3"/></symbol>
<symbol id="i-home" viewBox="0 0 24 24"><circle cx="12" cy="12" r="10"/><path d="M12 16v-4M12 8h.01"/></symbol>
<symbol id="i-text" viewBox="0 0 24 24"><path d="M4 7V4h16v3M9 20h6M12 4v16"/></symbol>
<symbol id="i-clock" viewBox="0 0 24 24"><circle cx="12" cy="12" r="10"/><path d="M12 6v6l4 2"/></symbol>
<symbol id="i-lock" viewBox="0 0 24 24"><rect x="3" y="11" width="18" height="11" rx="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/></symbol>
<symbol id="i-tool" viewBox="0 0 24 24"><path d="M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.8-3.8a6 6 0 0 1-7.9 7.9l-6.9 6.9a2.1 2.1 0 0 1-3-3l6.9-6.9a6 6 0 0 1 7.9-7.9z"/></symbol>
<symbol id="i-moon" viewBox="0 0 24 24"><path d="M21 12.8A9 9 0 1 1 11.2 3 7 7 0 0 0 21 12.8z"/></symbol>
<symbol id="i-term" viewBox="0 0 24 24"><path d="M4 17l6-6-6-6M12 19h8"/></symbol>
<symbol id="i-dir" viewBox="0 0 24 24"><path d="M22 19a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h5l2 3h9a2 2 0 0 1 2 2z"/></symbol>
<symbol id="i-ap" viewBox="0 0 24 24"><circle cx="12" cy="12" r="2"/><path d="M16.2 7.8a6 6 0 0 1 0 8.4M7.8 16.2a6 6 0 0 1 0-8.4M19.1 4.9a10 10 0 0 1 0 14.2M4.9 19.1a10 10 0 0 1 0-14.2"/></symbol>
</defs></svg>
EOF
  echo "<header class=\"top\"><div><a class=\"brand\" href=\"/cgi-bin/status\"><b>Fang</b>Hacks NG</a>"
  if [ "$_ACTIVE" != login ]; then
    echo '<nav aria-label="Main">'
    nav_item status Status cam
    nav_item network Network wifi
    nav_item scripts Services layers
    nav_item settings Settings sliders
    nav_item log Log file
    echo '</nav>'
  fi
  _WIDE=""
  case "$_ACTIVE" in status|log) _WIDE=' class="wide"' ;; esac
  echo "</div></header><main$_WIDE>"
  unset _TITLE _ACTIVE _WIDE
}

html_footer()
{
  cat <<'EOF'
</main>
<script>
(function(){
  var d=document, all=function(s,f){ Array.prototype.forEach.call(d.querySelectorAll(s),f); };
  var masked=function(e){ return /^\*+$/.test(e.value); };
  var key='fh:'+location.pathname, state={};

  // a reload must not send a form again
  if(history.replaceState) history.replaceState(null,'',location.pathname+location.hash);

  // remember which sections are open
  try{ state=JSON.parse(localStorage.getItem(key))||{}; }catch(e){}
  all('details.sec',function(s){
    if(s.id in state && !s.hasAttribute('data-saved')) s.open=state[s.id];
    s.addEventListener('toggle',function(){
      state[s.id]=s.open;
      try{ localStorage.setItem(key,JSON.stringify(state)); }catch(e){}
    });
  });
  function reveal(){
    var t=location.hash.length>1 && d.getElementById(location.hash.slice(1));
    if(t && t.tagName==='DETAILS'){ t.open=true; t.scrollIntoView(); }
  }
  reveal(); addEventListener('hashchange',reveal);

  all('[data-close]',function(b){ b.onclick=function(){ b.parentNode.remove(); }; });

  // passwords: stars are replaced as a whole; the eye shows what was typed
  all('.pw input',function(e){
    var b=d.createElement('button');
    b.type='button'; b.className='ib'; b.setAttribute('aria-label','Show password');
    b.innerHTML='<svg class="i"><use href="#i-eye"/></svg>';
    function upd(){ b.hidden=!e.value||masked(e); if(b.hidden) e.type='password'; }
    b.onclick=function(){
      e.type=e.type==='password'?'text':'password';
      b.setAttribute('aria-pressed',e.type==='text');
    };
    e.addEventListener('focus',function(){ if(masked(e)) e.select(); });
    e.addEventListener('beforeinput',function(){ if(masked(e)) e.value=''; });
    e.addEventListener('input',upd);
    e.parentNode.appendChild(b); upd();
  });

  // fields that only apply while a switch / list has a certain value
  all('[data-when]',function(g){
    var w=g.getAttribute('data-when').split('='), c=d.getElementsByName(w[0])[0];
    function upd(){
      var on=c.type==='checkbox'?c.checked:c.value===w[1];
      g.hidden=!on;
      Array.prototype.forEach.call(g.querySelectorAll('input,select'),function(e){ e.disabled=!on; });
    }
    c.addEventListener('change',upd); upd();
  });

  // open the section of a field the browser complains about
  d.addEventListener('invalid',function(e){ var s=e.target.closest('details'); if(s) s.open=true; },true);

  all('[data-submit]',function(e){ e.addEventListener('change',function(){ e.form.submit(); }); });
  all('form',function(f){
    f.addEventListener('submit',function(e){
      var b=e.submitter, q=(b&&b.getAttribute('data-confirm'))||f.getAttribute('data-confirm');
      if(q && !confirm(q)){ e.preventDefault(); return; }
      setTimeout(function(){ Array.prototype.forEach.call(f.querySelectorAll('button[type=submit]'),function(x){ x.disabled=true; }); },0);
    });
  });
  addEventListener('pageshow',function(e){ if(e.persisted) all('button[type=submit]',function(x){ x.disabled=false; }); });
})();
</script>
</body>
</html>
EOF
}

esc()
{
  case "$1" in
    *[\&\<\>\"]*) printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/"/\&quot;/g' ;;
    *) printf '%s' "$1" ;;
  esac
}

# Change settings in a config file that is `source`d elsewhere:
#   set_conf <file> <KEY> <value> [<KEY> <value> ...]
# Values must have passed sanitize_cfg_value().
set_conf()
{
  _CF="$1"; _CT="$1.tmp.$$"; shift
  if [ -f "$_CF" ]; then cp "$_CF" "$_CT"; else : > "$_CT"; fi || return 1
  while [ $# -ge 2 ]; do
    grep -v "^$1=" "$_CT" > "$_CT.2"
    # plain values stay unquoted: some scripts read them with sed
    case "$2" in
      ''|*[!A-Za-z0-9]*) echo "$1=\"$2\"" >> "$_CT.2" ;;
      *) echo "$1=$2" >> "$_CT.2" ;;
    esac
    mv "$_CT.2" "$_CT" || return 1
    shift 2
  done
  mv "$_CT" "$_CF" || return 1
  sync
}

# Run a service script.  Its output goes through a file: a daemon it starts
# would keep a pipe open and block the page.
run_script()
{
  _RO="/tmp/run.$$"
  "$@" > "$_RO" 2>&1 < /dev/null
  _RC=$?
  cat "$_RO"; rm -f "$_RO"
  return "$_RC"
}

# ---------------------------------------------------------------------
# 4. Shared helpers for locating the data partition & safely storing values
# ---------------------------------------------------------------------
# Print the data partition's home dir (the dir that contains /etc/scripts),
# regardless of whether the card is mmcblk0 or mmcblk1.  Empty if not found.
resolve_data_home()
{
  if [ -n "${HACKS_HOME:-}" ] && [ -d "$HACKS_HOME/etc/scripts" ]; then
    printf '%s' "$HACKS_HOME"; return 0
  fi
  for _m in /media/mmcblk0p2 /media/mmcblk1p2; do
    [ -d "$_m/data/etc/scripts" ] && { printf '%s' "$_m/data"; return 0; }
  done
  _mp=$(awk '$2 ~ /^\/media\/mmcblk[01]p2$/ { print $2 "/data"; exit }' /proc/mounts 2>/dev/null)
  [ -n "$_mp" ] && [ -d "$_mp/etc/scripts" ] && { printf '%s' "$_mp"; return 0; }
  return 1
}

# Strip shell-metacharacters from a value that will later be stored in
# /etc/fang_hacks.cfg (which is `source`d at boot).  We never want a stored
# value to be able to run commands when the config is sourced, so any
# 'command substitution / expansion / newline / separator' character is
# removed.  (A web or RTSP password rarely needs these; the camera is
# low-trust anyway.)
sanitize_cfg_value()
{
  printf '%s' "$1" | tr -d '$`"\\;&|<>()[]\n\r\t'
}

# ---------------------------------------------------------------------
# 5. Miscellaneous
# ---------------------------------------------------------------------
is_true()
{
  case "$1" in 1|yes|on|true) return 0 ;; *) return 1 ;; esac
}

logmsg()
{
  echo "$(date) - func.cgi: $*" >> /tmp/hacks.log
}
