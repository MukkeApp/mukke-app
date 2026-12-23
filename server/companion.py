"""One local, in-memory display for Mukke. Mount under jarviz_v1.local_http.

The browser and phone have separate bearer tokens and no user content crosses
this interface. Mutations are synchronous within one asyncio worker after I/O.
"""

import json
import re
import secrets
from dataclasses import dataclass
from math import ceil
from time import monotonic

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import HTMLResponse

router = APIRouter()
CODE_TTL = 120
IDLE_TTL = 900
LAPTOP_TTL = 20
MAX_ATTEMPTS = 5


@dataclass
class Session:
    desktop: str
    code: str | None
    expires: float
    last_poll: float
    attempts: int = MAX_ATTEMPTS
    phone: str | None = None
    persona: str = ""
    size: str = "normal"
    link: str = ""


_session: Session | None = None


def current(now: float) -> Session:
    global _session
    if _session is None or now >= _session.expires:
        _session = None
        raise HTTPException(401, "Sitzung oder Code abgelaufen. Bitte erneut verbinden.")
    if now - _session.last_poll >= LAPTOP_TTL:
        _session = None
        raise HTTPException(410, "Laptop nicht erreichbar. Bitte erneut verbinden.")
    return _session


def authorize(request: Request, token: str | None):
    values = request.headers.getlist("authorization")
    if (not token or len(values) != 1 or not values[0].isascii()
            or not secrets.compare_digest(values[0], "Bearer " + token)):
        raise HTTPException(401, "Bitte erneut verbinden.")


async def fields(request: Request, *names: str) -> dict:
    if request.headers.get("content-type", "").split(";")[0].strip().lower() != "application/json":
        raise HTTPException(415, "JSON erwartet.")
    raw = bytearray()
    async for chunk in request.stream():
        if len(raw) + len(chunk) > 512:
            raise HTTPException(413, "Anfrage zu groß.")
        raw.extend(chunk)
    try:
        data = json.loads(raw)
    except ValueError:
        data = None
    if (not isinstance(data, dict) or set(data) != set(names)
            or not all(isinstance(v, str) for v in data.values())):
        raise HTTPException(400, "Ungültige Anfrage.")
    return data


@router.post("/api/companion/desktop/{action}")
async def desktop(action: str, request: Request):
    global _session
    # jarviz_v1 restricts Host and remote address. Require an actual browser
    # origin and a non-simple request as well. A GET never creates a session.
    if (request.headers.get("origin") != "http://" + request.headers["host"]
            or request.headers.get("x-mukke") != "laptop"):
        raise HTTPException(403, "Nur auf der lokalen Laptop-Seite verfügbar.")
    now = monotonic()
    if action == "start":
        if _session and now < _session.expires and now - _session.last_poll < LAPTOP_TTL:
            raise HTTPException(409, "Ein anderer Tab ist aktiv. Schließe ihn oder warte 20 Sekunden.")
        code = f"{secrets.randbelow(100_000_000):08d}"
        _session = Session(secrets.token_urlsafe(32), code, now + CODE_TTL, now)
        return {"token": _session.desktop, "code": code, "seconds": CODE_TTL}

    session = current(now)
    authorize(request, session.desktop)
    if action == "end":
        _session = None
        return {"ok": True}
    if action != "poll":
        raise HTTPException(404, "Unbekannte Aktion.")
    session.last_poll = now
    return {"paired": bool(session.phone), "persona": session.persona,
            "size": session.size, "link": session.link,
            "seconds": ceil(session.expires - now)}


@router.post("/api/companion/pair")
async def pair(request: Request):
    global _session
    code = (await fields(request, "code"))["code"]
    now = monotonic()
    session = current(now)
    if not session.code:
        raise HTTPException(401, "Code bereits verwendet.")
    if not re.fullmatch(r"[0-9]{8}", code) or not secrets.compare_digest(code, session.code):
        session.attempts -= 1
        if session.attempts == 0:
            _session = None
        raise HTTPException(401, "Ungültiger Code.")
    session.code = None
    session.phone = secrets.token_urlsafe(32)
    session.expires = now + IDLE_TTL
    return {"token": session.phone}


@router.post("/api/companion/command")
async def command(request: Request):
    global _session
    data = await fields(request, "command", "persona")
    now = monotonic()
    session = current(now)
    authorize(request, session.phone)
    cmd = data["command"]
    if (cmd not in ("show", "small", "large", "whatsapp", "meet", "home")
            or data["persona"] not in ("Jarviz", "Astra")):
        raise HTTPException(400, "Unbekannter Befehl oder Avatar.")
    if cmd == "home":
        _session = None
    else:
        session.expires = now + IDLE_TTL
        session.persona = data["persona"]
        if cmd in ("small", "large"):
            session.size = cmd
        elif cmd == "show":
            session.size = "normal"
            session.link = ""
        else:
            session.link = cmd
    return {"ok": True}


@router.get("/laptop", response_class=HTMLResponse)
async def laptop():
    nonce = secrets.token_hex(16)
    return HTMLResponse(PAGE.replace("__NONCE__", nonce), headers={
        "Content-Security-Policy": (
            "default-src 'none'; connect-src 'self'; frame-ancestors 'none'; "
            f"base-uri 'none'; form-action 'none'; style-src 'nonce-{nonce}'; "
            f"script-src 'nonce-{nonce}'"
        ),
        "Referrer-Policy": "same-origin",
        "X-Content-Type-Options": "nosniff",
        "X-Frame-Options": "DENY",
    })


PAGE = r"""<!doctype html>
<html lang="de">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Mukke · Laptop</title>
<style nonce="__NONCE__">
:root{color-scheme:dark;font:100%/1.5 system-ui,sans-serif;background:#070a15;color:#f7fbff}
*{box-sizing:border-box}
[hidden]{display:none!important}
body{margin:0;min-height:100svh;display:grid;grid-template-rows:auto 1fr auto;
 background:radial-gradient(ellipse at 30% 0%,#0b263e,transparent 58%),
 radial-gradient(ellipse at 95% 92%,#22122e,transparent 55%)}
header,footer{display:flex;align-items:center;justify-content:space-between;gap:1rem;
 padding:1.6rem clamp(1.25rem,5vw,5rem);color:#bac7e1;font-size:.95rem}
header b{letter-spacing:.22em;color:white;display:flex;align-items:center;gap:.65rem}
svg{width:2.2rem;color:#67ebff}
main{text-align:center;width:min(35rem,92%);margin:auto;padding:1.25rem 0}
#orb{--diameter:min(28svh,55vw,16rem);--a:#54e7ff;--b:#ff51bf;
 position:relative;display:grid;place-items:center;width:var(--diameter);aspect-ratio:1;
 margin:0 auto 2rem;border:1px solid #ffffff24;border-radius:50%;transition:width .5s ease;
 background:repeating-conic-gradient(#81cdfc66 0deg 1deg,transparent 1deg 6deg)}
#orb[data-size=large]{--diameter:min(42svh,72vw,25rem)}
#orb[data-size=small]{--diameter:min(15svh,38vw,8rem)}
#orb[data-persona=Astra]{--a:#ff6ac2;--b:#a285ff}
#orb:before,#orb:after,#core{content:"";position:absolute;inset:4%;border-radius:50%}
#orb:before{background:#080e1f;box-shadow:inset 0 0 2rem #172950}
#orb:after{inset:12%;border:2px solid transparent;border-top-color:var(--a);
 border-bottom-color:var(--b);animation:orbit 7s linear infinite}
#core{inset:18%;background:radial-gradient(circle at 36% 24%,white,transparent 13%),
 radial-gradient(circle at 45% 88%,var(--b),transparent 42%),
 radial-gradient(circle at 60% 59%,#060b22 18%,#282251 40%,var(--a) 69%,#cffaff 85%);
 box-shadow:0 0 2rem #67d7ff70,inset 0 0 1rem #fff5;animation:pulse 4s ease-in-out infinite alternate}
@keyframes pulse{to{transform:scale(.91) rotate(-17deg)}}
@keyframes orbit{to{transform:rotate(360deg)}}
@media(prefers-reduced-motion:reduce){*,:before,:after{animation:none!important;transition:none!important}}
h1{font-size:clamp(2rem,4vw,3rem);line-height:1.1;letter-spacing:-.04em;margin:.4rem auto 1rem}
p{margin:.5rem auto 1.4rem;max-width:28rem;color:#c0cde5;font-size:1.06rem}
#code{font:600 clamp(2rem,7vw,3.3rem)/1.2 ui-monospace,monospace;letter-spacing:.12em;
 color:#7befff;margin:1.25rem 0;font-variant-numeric:tabular-nums;user-select:all}
button,a{display:inline-block;cursor:pointer;font:600 1rem/1.35 system-ui;color:#091322;
 padding:.9rem 1.4rem;background:#72edff;border:1px solid transparent;border-radius:1rem;
 text-decoration:none;margin:.25rem}
button:hover,a:hover{filter:brightness(1.12)}
button:disabled{opacity:.55;cursor:progress}
button:focus-visible,a:focus-visible{outline:3px solid #ff8aca;outline-offset:4px}
#end{background:#141d33;color:#ecf0ff;border-color:#404c67}
#time{font-variant-numeric:tabular-nums;color:#afbfda;min-height:1.6rem;margin-top:.85rem}
footer{justify-content:center;text-align:center;font-size:.9rem}
</style>
<body>
<header><b><svg viewBox="0 0 34 32" aria-hidden="true"><path d="M3 13v6M10 7v18M17 3v26M24 9v14M31 13v6"
 stroke="currentColor" fill="none" stroke-width="4" stroke-linecap="round"/></svg>MUKKE</b>
 <span>Laptop</span></header>
<main>
 <div id="orb" aria-hidden="true"><div id="core"></div></div>
 <div aria-live="polite">
  <h1 id="title">Mukke am Laptop</h1>
  <p id="info">Verbinde dein Handy, um JARVIZ oder Astra hier anzuzeigen. Lass diesen Tab geöffnet.</p>
  <div id="code" hidden></div>
 </div>
 <button id="start">Kopplungscode anzeigen</button>
 <a id="whatsapp" hidden href="https://web.whatsapp.com/" target="_blank" rel="noopener noreferrer">WhatsApp Web öffnen</a>
 <a id="meet" hidden href="https://meet.google.com/" target="_blank" rel="noopener noreferrer">Google Meet öffnen</a>
 <button id="end" hidden>Abbrechen</button>
 <div id="time"></div>
 <noscript>Bitte aktiviere JavaScript für die Kopplung.</noscript>
</main>
<footer>Nur die Anzeige wird gesteuert. Deine Chats und Dateien bleiben privat.</footer>
<script nonce="__NONCE__">
(()=>{
'use strict';
const byId=id=>document.getElementById(id);
const start=byId('start'), end=byId('end'), code=byId('code'), orb=byId('orb');
let token='', timer, expiry=0, stopping=false;
function set(id, text) {
  if (byId(id).textContent!==text) byId(id).textContent=text;
}
function status(title, info, link='') {
  set('title',title);
  set('info',info);
  for (const id of ['meet','whatsapp']) byId(id).hidden=id!==link;
}
function reset(message) {
  clearTimeout(timer);
  token='';
  expiry=0;
  code.hidden=true;
  code.textContent='';
  set('time','');
  orb.dataset.size='normal';
  orb.dataset.persona='';
  end.hidden=true;
  start.hidden=false;
  start.disabled=false;
  status('Mukke am Laptop',message);
}
async function request(action, auth) {
  const headers={'X-Mukke':'laptop'};
  if (auth) headers.Authorization='Bearer '+auth;
  const response=await fetch('/api/companion/desktop/'+action,{
    method:'POST',headers,cache:'no-store',credentials:'omit',
    keepalive:action==='end',signal:AbortSignal.timeout(4500)
  });
  const result=await response.json();
  if (!response.ok) throw Object.assign(new Error(result.detail),{status:response.status});
  return result;
}
function clock() {
  if (!expiry) return;
  const s=Math.max(0,Math.ceil((expiry-Date.now())/1000));
  const prefix=code.hidden?'Automatische Trennung in ':'Code gültig für ';
  set('time',prefix+Math.floor(s/60)+':'+String(s%60).padStart(2,'0'));
  if (!s) {
    code.hidden=true;
    code.textContent='';
    status('Zeit abgelaufen','Verbindung wird geprüft …');
    expiry=0;
  }
}
setInterval(clock,500);
async function poll(auth) {
  try {
    const state=await request('poll',auth);
    if (token!==auth || stopping) return;
    expiry=Date.now()+state.seconds*1000;
    if (state.paired) {
      code.hidden=true;
      code.textContent='';
      set('end','Verbindung trennen');
      orb.dataset.size=state.size;
      orb.dataset.persona=state.persona;
      const title=state.persona==='Jarviz'?'JARVIZ':state.persona||'Verbunden';
      const text=state.link?'Öffne den Dienst bei Bedarf in einem neuen Tab.':
        state.persona?'Du kannst die Größe über dein Handy ändern.':'Sag in Mukke „Geh auf meinen Laptop“.';
      status(title,text,state.link);
    } else {
      status('Handy koppeln','Sag in Mukke „Laptop verbinden“ und gib dort den Code ein.');
    }
    clock();
  } catch (error) {
    if (auth!==token || stopping) return;
    if (error.status) return reset('Verbindung beendet. Du kannst dein Handy neu koppeln.');
    return reset('Der Server ist nicht erreichbar. Die Anzeige wurde lokal beendet. Versuche es in 20 Sekunden erneut.');
  }
  timer=setTimeout(()=>poll(auth),1000);
}
start.onclick=async()=>{
  start.disabled=true;
  try {
    const data=await request('start');
    token=data.token;
    expiry=Date.now()+data.seconds*1000;
    start.hidden=true;
    end.hidden=false;
    set('end','Abbrechen');
    status('Handy koppeln','Sag in Mukke „Laptop verbinden“ und gib dort den Code ein.');
    code.textContent=data.code;
    code.hidden=false;
    clock();
    poll(token);
  } catch(error) {
    reset(error.status===409?error.message:'Lokal nicht erreichbar. Prüfe, ob der Mukke-Server läuft.');
  }
};
end.onclick=async()=>{
  stopping=true;
  end.disabled=true;
  clearTimeout(timer);
  code.hidden=true;
  code.textContent='';
  status('Verbindung beenden','Bitte kurz warten …');
  try {
    await request('end',token);
    reset('Die Verbindung wurde getrennt.');
  } catch(error) {
    reset(error.status?'Sitzung beendet.':'Lokal beendet. Der Server beendet die Kopplung ohne Kontakt nach 20 Sekunden.');
  } finally {stopping=false; end.disabled=false;}
};
window.addEventListener('pagehide',()=>{
  if (token) request('end',token).catch(()=>{});
  reset('Du kannst dein Handy erneut koppeln.');
});
})();
</script>
</body></html>"""
