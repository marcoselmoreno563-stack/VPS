#!/usr/bin/env bash
set -Eeuo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
[[ $EUID = 0 ]] || { echo "Ejecuta como root"; exit 1; }
A=/opt/nvmenu
D=/var/lib/nvmenu
if [[ -f $A/.ready ]]; then
 if [[ ${1:-} == --estado ]];then exec /usr/local/bin/menu status;fi
 T=$(mktemp -d)
 trap 'rm -rf -- "$T"' EXIT
 python3 - "$0" "$T/gateway.py" "$@" <<'UPDATE'
import sys, pathlib
force='--forzar' in sys.argv
s=pathlib.Path(sys.argv[1]).read_text()
g=s.split("\ncat > gateway.py <<'PY'\n",1)[1].split("\nPY\n",1)[0]
compile(g,'gateway.py','exec')
m=s.split("\ncat > menu.py <<'PY'\n",1)[1].split("\nPY\n",1)[0]
compile(m,'menu.py','exec')
for filename,body,known in [
 ('gateway.py',g,{'7f4ecf8dbac377a93e1c0df3fee92fa3039a05ce0ae721057ea4c0c10603cdc3','c492d8f6a5e7c89dcfc21df5092cd1da7eb69f5188c9982f6424973f0f6bc9d9','51088a92d537d946912b9f55f7c4983a73b7571bff6326d947bbb4cd12f43048','db5ff19f7e04640b40f9bcc12c421580753794cb375a469a3f4edf70df3a9479','3bdc7253f250670cce6dc17f118180ab7aa1d6d400650dd2cebe250a193286d8'}),
 ('menu.py',m,{'1972edb09b02dcaa3fda61a80e72b1dfb6aa36d1c71f84690b32f07fb5612bd0','8983e09e869b53e7ffc8ae079fa9c54298aff31cf1b71108d2eaa0c22f7bf392','41935aae27bd391dc07fd7233fd5dccaf9fcf9a8327fe7ca1bf49fc3ea20ac72'})]:
 import hashlib
 old=(pathlib.Path('/opt/nvmenu')/filename).read_text()
 if old.rstrip('\n')!=body.rstrip('\n') and not any(hashlib.sha256(v.encode()).hexdigest() in known for v in (old,old.rstrip('\n'),old.rstrip('\n')+'\n')):
  if not force: raise SystemExit('Cambios locales en '+filename+'. Se conserva tu versión. Usa --forzar para actualizar con copia.')
  print('Aviso: '+filename+' local distinto; se reemplazará tras crear copia.')
 pathlib.Path(sys.argv[2]).with_name(filename).write_text(body+'\n')
UPDATE
 if cmp -s "$T/gateway.py" "$A/gateway.py" && cmp -s "$T/menu.py" "$A/menu.py";then echo 'Ya actualizado';/usr/local/bin/menu status;exit 0;fi
 backup=$(mktemp -d /root/nvmenu-prev.XXXXXXXX)
 cp -p "$A/gateway.py" "$A/menu.py" "$backup/"
 echo "Copia de seguridad: $backup"
 if cmp -s "$T/gateway.py" "$A/gateway.py";then
  install -m644 "$T/menu.py" "$A/menu.next"
  mv "$A/menu.next" "$A/menu.py"
  if ! /usr/local/bin/menu status; then
   cp -p "$backup/menu.py" "$A/"
   echo 'Menú anterior restaurado';exit 1
  fi
  echo 'Menú actualizado sin reiniciar los túneles. Ejecuta menu.'
  exit 0
 fi
 dnsunit=/etc/systemd/system/nvdns.service
 cp -p "$dnsunit" "$backup/"
 python3 - "$D/users.db" "$backup/users.db" <<'BACK'
import sys,sqlite3
with sqlite3.connect(sys.argv[1]) as src,sqlite3.connect(sys.argv[2]) as dst:src.backup(dst)
BACK
 dnsactive=0
 if systemctl is-active --quiet nvdns;then dnsactive=1;fi
 restore_gateway(){
  trap - ERR
  cp -p "$backup/gateway.py" "$backup/menu.py" "$A/"
  cp -p "$backup/nvdns.service" "$dnsunit"
  systemctl daemon-reload
  systemctl restart nvmenu
  if [[ $dnsactive == 1 ]];then systemctl restart nvdns;fi
  echo 'Se ha restaurado la versión anterior'
  exit 1
 }
 trap restore_gateway ERR
 install -m644 "$T/gateway.py" "$A/gateway.next"
 mv "$A/gateway.next" "$A/gateway.py"
 install -m644 "$T/menu.py" "$A/menu.next"
 mv "$A/menu.next" "$A/menu.py"
 sed -i '/^ExecStart=\/opt\/nvmenu\/dns /s/ 127\.0\.0\.1:/ 127.0.0.2:/' "$dnsunit"
 grep -q '^ExecStart=/opt/nvmenu/dns .* 127\.0\.0\.2:' "$dnsunit"
 systemctl daemon-reload
 systemctl restart nvmenu
 if [[ $dnsactive == 1 ]];then systemctl restart nvdns;fi
 sleep 3
 systemctl is-active --quiet nvmenu
 python3 - <<'CHECK'
import json,socket
for p in json.load(open('/opt/nvmenu/config.json'))['proxy']:
 with socket.create_connection(('127.0.0.1',p),5) as s:
  s.sendall(b'GET HTTP/1.1[crlf]Upgrade: websocket[crlf][crlf]')
  f=s.makefile('rb')
  if not f.readline().startswith(b'HTTP/1.1 101'):raise RuntimeError('Upgrade')
  while f.readline() not in (b'',b'\r\n'):pass
  if not f.readline().startswith(b'SSH-'):raise RuntimeError('SSH')
CHECK
 /usr/local/bin/menu status
 trap - ERR
 echo 'Actualización verificada · ejecuta menu'
 exit 0
fi
for f in "$A" "$D" /usr/local/bin/menu /etc/systemd/system/{nvmenu,nvdns}.service; do
 [[ ! -e $f && ! -L $f ]] || { echo "Existe $f. No se sobrescribe."; exit 1; }
done
if command -v menu >/dev/null || id nvmenu &>/dev/null; then echo 'Nombre menu/nvmenu ocupado'; exit 1; fi
[[ -d /run/systemd/system ]] || { echo 'Requiere systemd';exit 1; }
case $(uname -m) in
 x86_64) arch=amd64; hash=bf291ed4b9988a82d5501bc45e23ceba6ff1e1b3439b43d73a94d4c9cc83ccd1;;
 aarch64) arch=arm64; hash=72a71d83356bab8388b25bb80b5fe3c1eb3c70115e77f9050cead0aaa1daccc2;;
 *) echo "Usa Debian o Ubuntu amd64/arm64";exit 1;;
esac
for x in python3 ssh-keygen curl openssl ip; do
 if ! command -v "$x" >/dev/null; then
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends python3 openssh-client curl openssl ca-certificates iproute2
  break
 fi
done
python3 -c 'import sys;sys.exit(sys.version_info<(3,11))' || { echo 'Se requiere Python 3.11+ (Debian 12+, Ubuntu 24.04+)';exit 1; }
T=$(mktemp -d)
trap 'rm -rf -- "$T"' EXIT
cd "$T"
curl -fsSL --retry 3 "https://dnstt.network/dnstt-server-linux-$arch" -o dns
echo "$hash  dns" | sha256sum -c -
if ! python3 -m pip --version >/dev/null 2>&1; then
 curl -fsSL --retry 3 https://bootstrap.pypa.io/pip/pip.pyz -o pip.pyz
 echo 'a1e3e6878955272f7daf728958b7a7f63b0439e5e1197c42aa5c1f0424eacf29  pip.pyz' | sha256sum -c - || { echo 'Instala python3-pip y repite';exit 1; }
 PIP=(python3 pip.pyz)
else PIP=(python3 -m pip);fi
"${PIP[@]}" install --no-cache-dir --disable-pip-version-check --only-binary=:all: --target "$T/lib" asyncssh==2.25.0 wsproto==1.3.2
cat > gateway.py <<'PY'
import asyncio as a, base64, hashlib, hmac, ipaddress, os, re, secrets, socket, sqlite3, ssl, sys, time, uuid, json
from pathlib import Path
from contextlib import suppress
import asyncssh
from wsproto.connection import Connection, ConnectionType
from wsproto.events import BytesMessage, Ping, CloseConnection, TextMessage

base=Path('/opt/nvmenu')
state=Path('/var/lib/nvmenu')
conf=json.loads((base/'config.json').read_text())
db=sqlite3.connect(state/'users.db',isolation_level=None)
db.row_factory=sqlite3.Row
db.execute("PRAGMA journal_mode=WAL")
db.execute("PRAGMA synchronous=NORMAL")
db.execute("""CREATE TABLE IF NOT EXISTS users(
 name TEXT PRIMARY KEY, salt BLOB, digest BLOB, token TEXT UNIQUE,
 cap INTEGER, expiry INTEGER, used INTEGER DEFAULT 0, enabled INTEGER DEFAULT 1)""")
types={'all':'Todo','ssh':'Solo SSH','dns':'Solo DNS'}
if 'profile' not in {r[1] for r in db.execute('pragma table_info(users)')}:
 db.execute("alter table users add column profile TEXT NOT NULL DEFAULT 'all' CHECK(profile IN ('all','ssh','dns'))")
def lookup(name):
 return db.execute('select * from users where name=?',(name,)).fetchone()
def status(row):
 if not row or not row['enabled']:return 'suspendida'
 if row['expiry'] and row['expiry']<=time.time():return 'caducada'
 if row['cap'] and row['used']>=row['cap']:return 'agotada'
 return 'activa'
def digest(password,salt):
 return hashlib.pbkdf2_hmac('sha256',password.encode(),salt,600000)
def create(name,password,cap=0,expiry=0,profile='all'):
 if not re.fullmatch('[a-z][a-z0-9_-]{0,30}',name) or name=='root':raise ValueError('Usuario no válido')
 if not 1<=len(password)<=128:raise ValueError('La contraseña no puede estar vacía')
 salt=secrets.token_bytes(16)
 db.execute('insert into users(name,salt,digest,token,cap,expiry,profile) values(?,?,?,?,?,?,?)',(name,salt,digest(password,salt),str(uuid.uuid4()),cap,expiry,profile))
def valid(u):
 row=lookup(u['name'])
 return status(row)=='activa' and row['token']==u['token'] and row['digest']==u['digest'] and row['profile']==u['profile']
def debit(u,n):
 # Single event loop, atomic reservation across simultaneous transfers
 row=lookup(u['name'])
 if not valid(u):return 0
 if row['cap']:n=min(n,row['cap']-row['used'])
 return n if db.execute('update users set used=used+? where token=? and enabled and (cap=0 or used+?<=cap) and (expiry=0 or expiry>?)',(n,u['token'],n,time.time())).rowcount else 0
async def send(w,b):
 w.write(b)
 await w.drain()
async def both(x,y):
 tasks=[a.create_task(x),a.create_task(y)]
 try:await a.wait(tasks,return_when=a.FIRST_COMPLETED)
 finally:
  for t in tasks:t.cancel()
  await a.gather(*tasks,return_exceptions=True)
async def copy(r,w,u=None):
 while b:=await r.read(65536):
  n=debit(u,len(b)) if u else len(b)
  if n:await send(w,b[:n])
  if n<len(b):break
async def dest(host,port):
 if not 0<port<=65535 or port in (25,465,587) or '%' in host or len(host)>253:raise ValueError
 async with a.timeout(12):
  for fam,_,_,_,addr in await a.get_running_loop().getaddrinfo(host,port,type=socket.SOCK_STREAM):
   ip=ipaddress.ip_address(addr[0])
   if not ip.is_global or ip.is_multicast or ip.is_reserved or str(ip) in conf['local']:continue
   if fam==socket.AF_INET6 and (ip.ipv4_mapped or ip.sixtofour or ip.teredo):continue
   try:return await a.open_connection(str(ip),port,family=fam)
   except OSError:pass
 raise ValueError
active={}
async def tunnel(u,host,port,r,w,vl=False):
 remote=None
 try:
  if not valid(u):return
  active[w]=u
  rr,remote=await dest(host,port)
  if vl:await send(w,b'\0\0')
  await both(copy(r,remote,u),copy(rr,w,u))
 except (OSError,ValueError,asyncssh.Error):pass
 finally:
  active.pop(w,None)
  if remote:remote.close()
  w.close()
gate=a.Semaphore(2)
class SSH(asyncssh.SSHServer):
 def connection_made(self,c):
  self.c=c;self.tries=0
  # The DNS daemon alone uses this loopback destination. External SSH and
  # the fixed proxy/TLS upstream use the regular listener address.
  self.mode='dns' if c.get_extra_info('sockname')[0]=='127.0.0.2' else 'ssh'
  if self.mode=='dns' and not ipaddress.ip_address(c.get_extra_info('peername')[0]).is_loopback:c.abort()
 def connection_lost(self,e):active.pop(self.c,None)
 def password_auth_supported(self):return True
 async def validate_password(self,name,pw):
  self.tries+=1
  if self.tries>3 or len(pw)>128:return False
  if gate.locked():await a.sleep(0.5);return False
  u=lookup(name)
  async with gate:
   check=await a.to_thread(digest,pw,u['salt'] if u else bytes(16))
  if u and hmac.compare_digest(check,u['digest']) and valid(u) and u['profile'] in ('all',self.mode):
   self.u=u
   return True
  return False
 def auth_completed(self):active[self.c]=self.u
 def connection_requested(self,host,port,*args):
  async def handle(r,w):await tunnel(self.u,host,port,r,w)
  return handle if valid(self.u) else False
class BinaryWS:
 """Adaptador de tramas binarias WebSocket para la misma sesión VLESS."""
 def __init__(self,r,w):
  self.r,self.w=r,w
  self.ws=Connection(ConnectionType.SERVER)
  self.buf=bytearray()
 async def fill(self):
  b=await self.r.read(32768)
  if not b:raise EOFError
  self.ws.receive_data(b)
  for ev in self.ws.events():
   if isinstance(ev,BytesMessage):self.buf.extend(ev.data)
   elif isinstance(ev,Ping):await send(self.w,self.ws.send(ev.response()))
   elif isinstance(ev,CloseConnection):
    with suppress(Exception):await send(self.w,self.ws.send(ev.response()))
    if not self.buf:raise EOFError
   else:raise ValueError
 async def readexactly(self,n):
  while len(self.buf)<n:await self.fill()
  b=bytes(self.buf[:n]);del self.buf[:n]
  return b
 async def read(self,n):
  try:
   while not self.buf:await self.fill()
  except EOFError:return b''
  return await self.readexactly(min(len(self.buf),n))
 def write(self,b):self.w.write(self.ws.send(BytesMessage(data=b)))
 async def drain(self):await self.w.drain()
 def close(self):self.w.close()

async def upgrade_vless(r,w):
 raw=b'G'+await r.readuntil(b'\r\n\r\n')
 if len(raw)>16384:raise ValueError
 lines=raw.split(b'\r\n')
 if not re.fullmatch(rb'GET /[^ \r\n]* HTTP/1\.1',lines[0]):raise ValueError
 fields={}
 for line in lines[1:-2]:
  k,sep,v=line.partition(b':')
  if not sep:raise ValueError
  fields.setdefault(k.strip().lower(),[]).append(v.strip())
 def tokens(k):return {x.strip().lower() for v in fields.get(k,[]) for x in v.split(b',')}
 if b'websocket' not in tokens(b'upgrade') or b'upgrade' not in tokens(b'connection'):raise ValueError
 if fields.get(b'sec-websocket-version')!=[b'13']:raise ValueError
 keys=fields.get(b'sec-websocket-key',[])
 if len(keys)!=1 or len(base64.b64decode(keys[0],validate=True))!=16:raise ValueError
 accept=base64.b64encode(hashlib.sha1(keys[0]+b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest())
 await send(w,b'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: '+accept+b'\r\n\r\n')
 return BinaryWS(r,w)

async def vless(r,w):
 try:
  async with a.timeout(10):
   version=await r.readexactly(1)
   if version==b'G':
    r=w=await upgrade_vless(r,w)
    version=await r.readexactly(1)
   take=r.readexactly
   if version!=b'\0':return
   ident=str(uuid.UUID(bytes=await take(16)))
   u=db.execute('select * from users where token=?',(ident,)).fetchone()
   if status(u)!='activa' or u['profile']!='all':return
   await take((await take(1))[0])
   if await take(1)!=b'\1':return
   p=int.from_bytes(await take(2),'big');kind=(await take(1))[0]
   if kind==2:host=(await take((await take(1))[0])).decode('ascii')
   elif kind in (1,3):host=str(ipaddress.ip_address(await take(4 if kind==1 else 16)))
   else:return
  await tunnel(u,host,p,r,w,True)
 except (EOFError,OSError,ValueError,a.LimitOverrunError):pass
 finally:w.close()
NL=rb'(?>\r\n|\n|\r(?!\n|$)|\[crlf\]|\[cr\]\[lf\]|\[lf\]|\[cr\]|\\r\\n|\\n)'
END=re.compile(NL+rb'[ \t]*'+NL,re.I)
LEAD=re.compile(rb'^(?:[ \t]|'+NL+rb')+',re.I)
BANNER=re.compile(NL+rb'(?=SSH-(?:2\.0|1\.99)-)',re.I)
LAST=re.compile(NL+rb'[ \t]*\Z',re.I)
async def socks(r,w,ver):
 # SOCKS is only a handshake for the fixed, authenticated SSH endpoint.
 take=r.readexactly
 if ver==5:
  if 0 not in await take((await take(1))[0]):
   await send(w,b'\5\xff');raise ValueError
  await send(w,b'\5\0')
  if await take(3)!=b'\5\1\0':raise ValueError
  typ=(await take(1))[0]
  size=(await take(1))[0] if typ==3 else {1:4,4:16}.get(typ,0)
  if not size:raise ValueError
  await take(size+2)
  await send(w,b'\5\0\0\1\x7f\0\0\1\0\x16')
 else:
  if await take(1)!=b'\1':raise ValueError
  addr=(await take(6))[2:]
  await r.readuntil(b'\0')
  if addr[:3]==bytes(3) and addr[3]:await r.readuntil(b'\0')
  await send(w,b'\0Z\0\x16\x7f\0\0\1')
 return None,b'',None
async def negotiate(r,w):
 buf=await r.readexactly(1)
 if buf[0] in (4,5):return await socks(r,w,buf[0])
 while len(buf)<32768:
  try:
   if LAST.search(buf) and buf.strip():
    b=await a.wait_for(r.read(4096),1.5)
   else:b=await r.read(4096)
  except a.TimeoutError:
   b=b'\n'
  if not b:raise EOFError
  buf=LEAD.sub(b'',buf+b,count=1)
  if buf.startswith(b'SSH-'):return None,buf,None
  m=END.search(buf)
  if b'SSH-' in buf:
   early=BANNER.search(buf)
   if early and (not m or early.start()<m.start()):m=early
  if not m:continue
  if m.end()>32768:raise ValueError
  header=re.sub(NL,b'\n',buf[:m.start()],flags=re.I)
  if not header or b'\0' in header:raise ValueError
  rest=buf[m.end():]
  fields={}
  for line in header.splitlines():
   k,sep,v=line.partition(b':')
   if sep:
    k=k.lower().strip()
    if k in (b'upgrade',b'connection',b'sec-websocket-protocol') and k in fields:
     fields[k]+=b', '+v.strip()
    else:fields[k]=v.strip()
  key=fields.get(b'sec-websocket-key')
  ws=proto=None
  upgrade=fields.get(b'upgrade',b'').lower()
  if key or b'websocket' in upgrade or (not upgrade and b'upgrade' in fields.get(b'connection',b'').lower()):
   answer=b'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n'
   if key:
    if len(base64.b64decode(key,validate=True))!=16:raise ValueError
    ws=Connection(ConnectionType.SERVER)
    answer+=b'Sec-WebSocket-Accept: '+base64.b64encode(hashlib.sha1(key+b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest())+b'\r\n'
    for val in fields.get(b'sec-websocket-protocol',b'').split(b','):
     if val.strip() in (b'binary',b'ssh',b'base64'):
      proto=val.strip();answer+=b'Sec-WebSocket-Protocol: '+proto+b'\r\n';break
   await send(w,answer+b'\r\n')
  elif upgrade in (b'ssh',b'ssh/2.0'):
   await send(w,b'HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: SSH/2.0\r\n\r\n')
  else:
   version=b'HTTP/1.0' if header.splitlines()[0].rstrip().upper().endswith(b'HTTP/1.0') else b'HTTP/1.1'
   await send(w,version+b' 200 Connection Established\r\n\r\n')
  return ws,rest,proto
 raise ValueError
async def front(r,w,tls=False):
 upstream=None
 try:
  ws,rest,proto=(None,b'',None) if tls else await a.wait_for(negotiate(r,w),10)
  rr,upstream=await a.open_connection('127.0.0.1',conf['ssh'][0])
  if not ws:
   if rest:await send(upstream,rest)
   await both(copy(r,upstream),copy(rr,w))
   return
  async def incoming():
   data=rest or await r.read(65536)
   text=''
   while data:
    ws.receive_data(data)
    for ev in ws.events():
     if isinstance(ev,BytesMessage):await send(upstream,ev.data)
     elif isinstance(ev,Ping):await send(w,ws.send(ev.response()))
     elif isinstance(ev,CloseConnection):return
     elif isinstance(ev,TextMessage):
      if proto!=b'base64':return
      text+=ev.data
      if len(text)>262144:return
      if ev.message_finished:
       await send(upstream,base64.b64decode(text,validate=True));text=''
    data=await r.read(65536)
  async def outgoing():
   while b:=await rr.read(32768):
    ev=TextMessage(data=base64.b64encode(b).decode()) if proto==b'base64' else BytesMessage(data=b)
    await send(w,ws.send(ev))
  await both(incoming(),outgoing())
 except (OSError,EOFError,ValueError,a.LimitOverrunError):pass
 finally:
  if upstream:upstream.close()
  w.close()
async def serve():
 ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
 ctx.load_cert_chain(base/'tls.crt',base/'tls.key')
 listeners=[]
 for p in conf['ssh']:
  listeners.append(await asyncssh.create_server(SSH,'',p,server_host_keys=[str(base/'host')],encoding=None,login_timeout=25,compression_algs=None))
 async def tls(r,w):await front(r,w,True)
 for kind,handler in [('proxy',front),('tls',tls),('vless',vless)]:
  for p in conf[kind]:
   listeners.append(await a.start_server(handler,None,p,**({} if kind=='proxy' else dict(ssl=ctx,ssl_handshake_timeout=10))))
 while True:
  await a.sleep(1)
  for c,u in list(active.items()):
   if not valid(u):
    with suppress(Exception):c.close()
    active.pop(c,None)
if __name__=='__main__':a.run(serve())

PY
cat > menu.py <<'PY'
from gateway import *
import subprocess as sp,getpass,datetime,decimal
def ctl(*args):
 return sp.run(['systemctl',*args]).returncode==0
color=sys.stdout.isatty() and os.getenv('TERM')!='dumb' and 'NO_COLOR' not in os.environ
def ink(s,c='36'):
 return f'\033[{c}m{s}\033[0m' if color else str(s)
def title(t):
 import shutil
 n=min(74,shutil.get_terminal_size((80,24)).columns-3)
 print('\n'+ink('  ◆ '+t,'1;96'))
 print(ink('  '+'─'*max(1,n),'38;5;39'))
def clear():
 if color: print('\033[2J\033[H',end='')
def line(k,v):
 print(f'  {k:<19} {v}')
def address():
 return conf.get('public') or next((x for x in conf['local'] if ipaddress.ip_address(x).is_global and ':' not in x),'')
def ports():
 title('Conexiones  /  TCP')
 line('Servidor',address() or 'Consulta la IP pública en tu proveedor')
 for k,n in [('ssh','SSH directo'),('proxy','SSH proxy payload'),('tls','SSH TLS'),('vless','VLESS TCP/WSS')]:
  ports=conf[k]
  line(n,ink(ports[-1],'1;32')+(f'   (local {ports[0]})' if len(ports)>1 else ''))
 print('  SSH del panel de este VPS NAT: 188.165.238.212:421')
 print('  SSH directo:',address(),conf['ssh'][-1])
 print('  SSH proxy payload:',address(),conf['proxy'][-1])
 print('  SSH TLS:',address(),conf['tls'][-1])
 print('  En NAT usa los puertos públicos mostrados, no los locales.')
 print('  VLESS con TLS · TCP o WebSocket /vless · sin flow')
 title('Servicios')
 line('Cuentas','En línea' if ctl('is-active','--quiet','nvmenu') else 'Detenido')
 if (base/'dns.env').exists():
  line('DNSTT','En línea' if ctl('is-active','--quiet','nvdns') else 'Detenido')
  for x in (base/'dns.env').read_text().splitlines():print('  '+x)
  print('  Clave pública:',(base/'dns.pub').read_text().strip())
 else:line('DNSTT','Sin configurar · opción 4')
 if conf.get('udp'):line('DNSTT UDP',str(address())+':'+str(conf['udp']))
 title('Identidad del servidor')
 print('  Huella del certificado TLS',flush=True)
 sp.run(['openssl','x509','-in',str(base/'tls.crt'),'-noout','-subject','-dates','-fingerprint','-sha256'])
 sp.run(['ssh-keygen','-lf',str(base/'host.pub')])
def dns():
 print('''Crea una delegación nueva. Ejemplo para ejemplo.com:
1. Crea A ns2.ejemplo.com con la IPv4 pública y solo DNS, sin proxy.
   Con IPv6 pública puedes usar AAAA en su lugar si tus resolutores llegan por IPv6.
2. Crea NS d2.ejemplo.com → ns2.ejemplo.com. No añadas A o CNAME en d2.
3. Necesitas UDP 53 público hacia el puerto de escucha. En NAT un puerto alto
   solo sirve con cliente directo o si el proveedor redirige el 53.
4. En NPV selecciona dnstt, usa d2.ejemplo.com y la clave pública mostrada.
   Para SSH usa una cuenta del menú. Configurar aquí no cambia tu zona DNS.''')
 domain=input('Subdominio delegado (vacío cancela): ').strip().lower().rstrip('.')
 if not domain:return
 if len(domain)>200 or len(domain.split('.'))<3 or any(not re.fullmatch('[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?',x) for x in domain.split('.')):raise ValueError('Dominio inválido')
 for i,ip in enumerate(conf['local'],1):print(i,ip)
 i=int(input('Interfaz local, número [1]: ') or 1)
 if i<1 or i>len(conf['local']):raise ValueError
 ip=ipaddress.ip_address(conf['local'][i-1])
 default=conf.get('udp',53) if ip.version==4 else 53
 port=int(input(f'Puerto UDP local [{default}]: ') or default)
 if not 1<=port<=65535:raise ValueError
 bind=f'[{ip}]' if ip.version==6 else str(ip)
 path=base/'dns.env'
 old=path.read_text() if path.exists() else ''
 if old:(base/'dns.prev').write_text(old)
 if not old or f'LISTEN={bind}:{port}\n' not in old:
  with socket.socket(socket.AF_INET6 if ip.version==6 else socket.AF_INET,socket.SOCK_DGRAM) as s:s.bind((str(ip),port))
 path.write_text(f'LISTEN={bind}:{port}\nZONE={domain}\n')
 ok=ctl('restart','nvdns')
 time.sleep(1)
 if not ok or not ctl('is-active','--quiet','nvdns'):
  ctl('stop','nvdns')
  if old:path.write_text(old);ctl('start','nvdns')
  else:path.unlink()
  raise ValueError('Error de dnstt. Configuración anterior restaurada')
 ctl('enable','nvdns')
 ports()
def updates():
 print('  Comprobando la versión publicada en GitHub...')
 url='https://raw.githubusercontent.com/marcoselmoreno563-stack/VPS/main/install.sh'
 tmp=pathlib.Path('/tmp/nvmenu-install.sh')
 try:
  import urllib.request
  urllib.request.urlretrieve(url,tmp)
  if not tmp.stat().st_size: raise ValueError('respuesta vacía')
  print('  Instalador encontrado. Se hará copia de seguridad antes de actualizar.')
  if input('  ¿Actualizar ahora? [s/N]: ').strip().lower() not in ('s','si','sí','y','yes'):return
  rc=sp.run(['bash',str(tmp),'--actualizar']).returncode
  print('  Actualización completada.' if rc==0 else '  La actualización no se aplicó; se conservó la versión anterior.')
 except Exception as e: print('  No se pudo comprobar: '+str(e))
def limits():
 v=input('GB decimales (vacío = ilimitados): ').strip().replace(',','.')
 d=input('Días desde ahora (vacío = sin caducidad): ').strip()
 n=int(decimal.Decimal(v)*10**9) if v else 0
 if (v and not 1<=n<=10**18) or (d and not 1<=int(d)<=36500):raise ValueError('Límite inválido')
 return n,int(time.time())+86400*int(d) if d else 0
def password():
 p=input('  Contraseña visible: ')
 if not 1<=len(p)<=128:raise ValueError('La contraseña no puede estar vacía')
 return p
def show(u):
 st=status(u)
 print('\n  '+ink(u['name'],'1;37')+'  '+ink(st.upper(),'32' if st=='activa' else '33'))
 line('Perfil',types[u['profile']])
 line('Clave SSH/DNS','No recuperable · opción 2 para cambiarla')
 cap=u['cap']
 limit=f'{cap/1e9:g} GB' if cap else 'sin límite'
 line('Consumo',f"{u['used']:,} bytes / {limit}")
 if cap:
  n=min(24,int(24*u['used']/cap))
  line('Cuota',ink('█'*n+'░'*(24-n))+' '+f"{100*u['used']/cap:.1f}%")
 line('Vencimiento',datetime.datetime.fromtimestamp(u['expiry'],datetime.timezone.utc).strftime('%d/%m/%Y %H:%M UTC') if u['expiry'] else 'Sin caducidad')
def profiles(u):
 host=address()
 from cryptography import x509
 cert=x509.load_pem_x509_certificate((base/'tls.crt').read_bytes())
 try:
  san=cert.extensions.get_extension_for_class(x509.SubjectAlternativeName).value
  names=[n for n in san.get_values_for_type(x509.DNSName) if '*' not in n and n!='nvmenu.local']
  if names:host=names[0]
 except x509.ExtensionNotFound:pass
 title('VLESS · datos privados')
 line('UUID',u['token'])
 line('Puerto',conf['vless'][-1])
 if not host:
  print('  Usa tu IP pública o el dominio del certificado como destino.')
  return
 from urllib.parse import quote
 dest=quote(host,safe='.-')
 head=f"vless://{u['token']}@{dest}:{conf['vless'][-1]}?encryption=none&security=tls"
 if not re.fullmatch('[0-9.]+',dest):head+='&sni='+dest
 for label,params in [('TCP','type=tcp'),('WebSocket','type=ws&path=%2Fvless')]:
  print('\n  '+ink(label+' + TLS','1;36')+'\n'+head+'&'+params+'#'+u['name']+'-'+label)
 print('\n  Verifica el destino y el certificado antes de importar.')
 print('  Con certificado propio, configura la confianza en el cliente.')
def choose():
 print('  [1] Todo · SSH, proxy, TLS, SlowDNS y VLESS')
 print('  [2] Solo SSH · directo, proxy y TLS')
 print('  [3] Solo DNS · SSH dentro de SlowDNS')
 print('  [0] Volver')
 while True:
  pick=input('  Perfil › ').strip()
  if pick in ('0',''):return None
  if pick in ('1','2','3'):return ('all','ssh','dns')[int(pick)-1]
  print('  Escribe 1, 2 o 3. Para cancelar, 0.')
def account(name):
 while True:
  clear()
  u=lookup(name)
  if not u:return
  title('FICHA DE CUENTA')
  show(u)
  print('\n  [1] Cambiar perfil\n  [2] Cambiar contraseña\n  [3] Cambiar GB y días\n  [4] Reiniciar consumo')
  if u['profile']=='all':print('  [5] UUID y enlaces VLESS\n  [6] Renovar UUID')
  print(ink('  [7] Eliminar cuenta','91')+'\n  [0] Volver a la lista')
  k=input('  Acción › ').strip()
  if k in ('0',''):return
  if k=='1':
   profile=choose()
   if profile and profile!=u['profile']:
    db.execute('update users set profile=?,token=? where name=?',(profile,str(uuid.uuid4()),name))
    print('  Perfil actualizado. Se cierran las sesiones y se invalida el UUID anterior.')
  elif k=='2':
   salt=secrets.token_bytes(16)
   p=password()
   db.execute('update users set salt=?,digest=? where name=?',(salt,digest(p,salt),name))
   print('  Contraseña nueva:',p)
  elif k=='3':
   print('  Sustituye ambos límites. Los días cuentan desde ahora.')
   db.execute('update users set cap=?,expiry=? where name=?',(*limits(),name))
  elif k=='4':
   if input('  Reiniciar consumo (SI): ')=='SI':db.execute('update users set used=0 where name=?',(name,))
  elif k=='5' and u['profile']=='all':profiles(u)
  elif k=='6' and u['profile']=='all':
   if input('  Invalidar UUID anterior (SI): ')=='SI':db.execute('update users set token=? where name=?',(str(uuid.uuid4()),name))
  elif k=='7':
   if input('  Repite el usuario para eliminar: ')==name:
    db.execute('delete from users where name=?',(name,));print('  Cuenta eliminada.');return
   print('  Eliminación cancelada.')
  else:print('  Elige una de las acciones disponibles.')
def accounts():
 while True:
  clear()
  rows=list(db.execute('select * from users order by name'))
  if not rows:print('  No hay cuentas. Usa 1 para crear la primera.');return
  for i,u in enumerate(rows,1):
   print(ink(f'  [{i:2}] ','96')+ink(u['name'],'1;97')+' · '+types[u['profile']]+' · '+status(u))
  k=input('\n  Número de cuenta · 0 volver › ').strip()
  if k in ('0',''):return
  if k.isdecimal() and 1<=int(k)<=len(rows):account(rows[int(k)-1]['name'])
  else:print('  Número fuera de la lista.')
def action(k):
 clear()
 if k=='2':return accounts()
 if k=='3':return ports()
 if k=='4':return dns()
 if k=='5':
  if input('  Parar SlowDNS (SI): ')=='SI':ctl('disable','--now','nvdns')
  return
 if k=='6':return updates()
 if k!='1':return
 profile=choose()
 if not profile:return
 if profile in ('dns','all') and not ctl('is-active','--quiet','nvdns'):
  print('  SlowDNS está inactivo. Configúralo en la opción 4.')
 print('  Usuario desde una letra · a-z, 0-9, _ o -')
 name=input('  Usuario (Enter para volver): ').strip()
 if not name:return
 if lookup(name):raise ValueError('Ya existe')
 p=password()
 create(name,p,*limits(),profile=profile)
 show(lookup(name))
 print('  Usuario:',name,'  Contraseña:',p)
 print('  SSH:',address(),conf['ssh'][-1],'  Proxy:',conf['proxy'][-1],'  TLS:',conf['tls'][-1])
 if profile in ('dns','all'):
  print('  Clave pública SlowDNS:',(base/'dns.pub').read_text().strip())
  print('  SlowDNS:',(base/'dns.env').read_text().strip() if (base/'dns.env').exists() else 'Configura la opción 4')
 print(ink('  Cuenta creada. Gestiona sus datos en la opción 2.','92'))
options={'1':'Crear cuenta','2':'Gestionar cuentas','3':'Puertos y claves','4':'Configurar SlowDNS','5':'Detener SlowDNS','6':'Buscar actualizaciones','0':'Salir'}
def memory():
 try:
  with open('/proc/meminfo') as f:
   m={line.split(':')[0]:int(line.split()[1]) for line in f}
  total=m['MemTotal'];used=total-m['MemAvailable']
  return round(100*used/total),round(used/1024),round(total/1024)
 except (OSError,ValueError,KeyError,ZeroDivisionError):return None
def render():
 import shutil
 if color:print('\033[2J\033[H',end='')
 width=max(28,min(94,shutil.get_terminal_size((80,24)).columns-1))
 wide=width>=69
 inner=width-2
 left=(inner-1)//2
 right=inner-1-left
 def edge(s):return ink(s,'38;5;39')
 def size(s):return len(re.sub(r'\x1b\[[\d;]*m','',s))
 def pad(s,n):
  return s+' '*max(0,n-size(s))
 def fit(s,n):
  return s if len(s)<=n else s[:max(0,n-1)]+'…'
 def center(s,n,c='─'):
  gap=max(0,n-size(s))
  return edge(c*(gap//2))+s+edge(c*(gap-gap//2))
 def row(s):
  print(edge('│')+pad(s,inner)+edge('│'))
 def pair(x,y):
  if wide:row(pad(x,left)+edge('│')+pad(y,right))
  else:row(x);row(y)
 def divider(label,n):
  return center(ink(' '+label+' ','1;96'),n)
 def field(label,value,n,style='1;97'):
  lead=' '+ink('◆','96')+' '+ink(label.ljust(8),'37')+' '
  return lead+ink(fit(value,n-size(lead)-1),style)
 def item(k,n):
  c={'1':'92','4':'93','5':'91','0':'97'}.get(k,'96')
  tag=' '+ink('[','90')+ink(k.rjust(2),'1;'+c)+ink(']','90')+' '
  return tag+ink(fit(options[k],n-7),'1;91' if k=='5' else '97')
 dnsfile=base/'dns.env'
 dns=dict(line.split('=',1) for line in dnsfile.read_text().splitlines() if '=' in line) if dnsfile.is_file() else {}
 nameserver=dns.get('ZONE','')
 users=list(db.execute('select * from users'))
 count=sum(status(u)=='activa' for u in users)
 ip=address() or next(iter(conf['local']),'—')
 heading=' NV MENU  │  SSH + VLESS + SLOWDNS ' if width>=42 else ' NV MENU '
 print(edge('╭')+center(ink(heading,'1;97;48;5;24'),inner)+edge('╮'))
 l,r=(left,right) if wide else (inner,inner)
 port=lambda key:str(conf[key][-1])
 pair(field('IP',ip,l),field('CUENTAS',f'{count} / {len(users)} activas',r,'1;92'))
 pair(field('NS',nameserver,l),field('SSH',port('ssh')+'   TLS '+port('tls'),r,'93'))
 udp=dns.get('LISTEN','').rsplit(':',1)[-1]
 pair(field('PROXY','Payload '+port('proxy'),l,'93'),field('VLESS',port('vless')+('   UDP '+udp if udp else ''),r,'93'))
 mem=memory()
 if mem and inner>=36:
  pct,used,total=mem
  print(edge('├'+'─'*left+('┴' if wide else '─')+'─'*right+'┤'))
  txt=f' {pct:3d}%   {used} / {total} MiB'
  n=inner-len(txt)-10
  if n>3:
   filled=round(n*pct/100)
   row('  RAM  '+ink('█'*filled,'92' if pct<80 else '93')+ink('░'*(n-filled),'90')+ink(txt,'97'))
 if wide:
  print(edge('├')+divider('CUENTAS',left)+edge('┬' if mem else '┼')+divider('SLOWDNS',right)+edge('┤'))
  for i,j in ((1,4),(2,5),(3,6)):pair(item(str(i),left),item(str(j),right))
  print(edge('├'+'─'*left+'┼'+'─'*right+'┤'))
  pair(item('0',left),item('0',right))
  print(edge('╰'+'─'*left+'┴'+'─'*right+'╯'))
 else:
  for group,nums in [('CUENTAS',range(1,3)),('CONEXIONES',range(3,7))]:
   print(edge('├')+divider(group,inner)+edge('┤'))
   for i in nums:row(item(str(i),inner))
  print(edge('├'+'─'*inner+'┤'))
  row(item('0',inner))
  print(edge('╰'+'─'*inner+'╯'))
if __name__=='__main__':
 if len(sys.argv)>1:ports();sys.exit()
 while True:
  try:
   render()
   k=input(ink('  ▸ ','1;96')+ink('Opción [0–6]  ','1;97')).strip()
   if not k:continue
   if k=='0':break
   if k not in options:print('  Selecciona un número del 0 al 6.')
   else:
    clear(); title(options[k])
    action(k)
  except (EOFError,KeyboardInterrupt):break
  except Exception as e:print(ink('  No se pudo completar: '+str(e),'31'))
  if sys.stdin.isatty():
   try:input('\n  Pulsa Enter para volver al menú… ')
   except (EOFError,KeyboardInterrupt):break

PY
python3 -m py_compile gateway.py menu.py
python3 - <<'PY'
import os,json,socket,subprocess
ips=[i['local'] for link in json.loads(subprocess.check_output(['ip','-j','addr'])) for i in link['addr_info'] if i['scope']=='global']
c={'local':ips}
if os.getenv('PUBLIC_IP'):
 import ipaddress
 c['public']=str(ipaddress.ip_address(os.environ['PUBLIC_IP']))
if os.getenv('NAT_UDP'):
 c['udp']=int(os.environ['NAT_UDP'])
 if not 1<=c['udp']<=65535:raise ValueError('UDP no válido')
if len(os.getenv('NAT_PORTS','').split()) not in (0,4):raise ValueError('Se requieren cuatro puertos NAT')
used=set()
def free(p):
 if not 1<=p<=65535 or p in used:return False
 try:
  with socket.socket() as s:s.bind(('',p))
  if socket.has_ipv6 and os.path.exists('/proc/net/if_inet6'):
   with socket.socket(socket.AF_INET6) as s:s.bind(('::',p))
 except OSError:return False
 used.add(p);return True
for k,ports in dict(ssh=[22,2222,22222],proxy=[80,8080,18080],tls=[4443,8443,14443],vless=[443,8444,14444]).items():
 p=next((x for x in ports if free(x)),None)
 if not p:raise SystemExit('Sin puerto libre para '+k)
 c[k]=[p]
for k,v in zip(('ssh','proxy','tls','vless'),os.environ.get('NAT_PORTS','').split()):
 p=int(v)
 if not free(p):raise SystemExit('Puerto NAT ocupado '+v)
 c[k].append(p)
print(c)
json.dump(c,open('config.json','w'))
PY
if [[ -z "${PUBLIC_IP:-}" ]]; then
 PUBLIC_IP=$(python3 -c 'import json,ipaddress;print(next((ip for ip in json.load(open("config.json"))["local"] if ":" not in ip and ipaddress.ip_address(ip).is_global),""))')
fi
sshport=$(python3 -c 'import json;print(json.load(open("config.json"))["ssh"][0])')
ssh-keygen -q -t ed25519 -N '' -f host
if [[ -n ${TLS_CERT:-} && -n ${TLS_KEY:-} ]]; then
 cp "$TLS_CERT" tls.crt;cp "$TLS_KEY" tls.key
else
 openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 365 -addext "basicConstraints=critical,CA:FALSE" -subj /CN=nvmenu.local -addext "subjectAltName=DNS:nvmenu.local,IP:127.0.0.1${PUBLIC_IP:+,IP:$PUBLIC_IP}" -keyout tls.key -out tls.crt
fi
PYTHONPATH=lib python3 -c 'import asyncssh,wsproto,ssl;ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER).load_cert_chain("tls.crt","tls.key")'
useradd --system --user-group --home-dir "$D" --no-create-home --shell /usr/sbin/nologin nvmenu
rollback(){
 trap - ERR
 systemctl disable --now nvmenu nvdns 2>/dev/null || :
 rm -f /etc/systemd/system/{nvmenu,nvdns}.service /usr/local/bin/menu
 systemctl daemon-reload
 rm -rf -- /opt/nvmenu /var/lib/nvmenu
 userdel nvmenu || :
 echo "Instalación revertida"
 exit 1
}
trap rollback ERR
install -d -m755 "$A"
install -d -o nvmenu -g nvmenu -m700 "$D"
cp -r lib "$A/"
chmod -R a+rX "$A/lib"
install -m644 gateway.py menu.py host.pub tls.crt config.json "$A/"
install -g nvmenu -m640 tls.key host "$A/"
install -m755 dns "$A/"
(cd /;runuser -u nvmenu -- "$A/dns" -gen-key -privkey-file "$D/dns.key" -pubkey-file "$D/dns.pub" >/dev/null)
install -g nvmenu -m640 "$D/dns.key" "$A/"
install -m644 "$D/dns.pub" "$A/"
rm -f "$D/dns.key" "$D/dns.pub"
cat >/usr/local/bin/menu <<'CMD'
#!/bin/bash
[[ $EUID == 0 ]] || { echo 'Usa sudo menu';exit 1; }
cd /opt/nvmenu
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
exec /usr/bin/python3 -I -B -c 'import sys,runpy;sys.path[:0]=["/opt/nvmenu","/opt/nvmenu/lib"];runpy.run_module("menu",run_name="__main__")' "$@"
CMD
chmod 755 /usr/local/bin/menu
for svc in nvmenu nvdns; do
 u=/etc/systemd/system/$svc.service
 cat >"$u" <<'UNIT'
[Unit]
After=network-online.target
Wants=network-online.target
[Service]
User=nvmenu
WorkingDirectory=/opt/nvmenu
UMask=0077
Restart=on-failure
RestartSec=4
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_BIND_SERVICE
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6
LimitNOFILE=4096
UNIT
 if [[ $svc == nvmenu ]];then
 cat >>"$u" <<'UNIT'
ReadWritePaths=/var/lib/nvmenu
Environment=PYTHONPATH=/opt/nvmenu/lib
ExecStart=/usr/bin/python3 -B /opt/nvmenu/gateway.py
UNIT
 else
 echo 'EnvironmentFile=/opt/nvmenu/dns.env' >>"$u"
 echo 'ExecStart=/opt/nvmenu/dns -udp ${LISTEN} -privkey-file /opt/nvmenu/dns.key ${ZONE} 127.0.0.2:'"$sshport" >>"$u"
 echo 'StandardError=null' >>"$u"
 fi
 printf '[Install]\nWantedBy=multi-user.target\n' >>"$u"
done
systemctl daemon-reload
systemctl enable --now nvmenu
sleep 3
systemctl is-active --quiet nvmenu
python3 - "$sshport" <<'PY'
import sys,socket
with socket.create_connection(('127.0.0.1',int(sys.argv[1])),5) as s:
 assert s.recv(64).startswith(b'SSH-')
PY
/usr/local/bin/menu status
touch "$A/.ready"
trap - ERR
echo 'Instalado. Ejecuta menu como root. Configura dnstt en la opción 4.'
