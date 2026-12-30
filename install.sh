#!/usr/bin/env bash
set -Eeuo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
[[ $EUID = 0 ]] || { echo "Ejecuta como root"; exit 1; }
A=/opt/nvmenu
D=/var/lib/nvmenu
if [[ -f $A/.ready ]]; then
 if [[ ${1:-} == --estado ]];then exec /usr/local/bin/menu status;fi
 [[ -f $0 ]] || { echo 'Descarga el instalador a un archivo: curl -fsSLo install.sh https://raw.githubusercontent.com/marcoselmoreno563-stack/VPS/main/install.sh && sudo bash install.sh';exit 1; }
 T=$(mktemp -d)
 trap 'rm -rf -- "$T"' EXIT
 python3 - "$0" "$T/gateway.py" "$@" <<'UPDATE'
import sys, pathlib
s=pathlib.Path(sys.argv[1]).read_text()
g=s.split("\ncat > gateway.py <<'PY'\n",1)[1].split("\nPY\n",1)[0]
compile(g,'gateway.py','exec')
m=s.split("\ncat > menu.py <<'PY'\n",1)[1].split("\nPY\n",1)[0]
compile(m,'menu.py','exec')
for filename,body in [('gateway.py',g),('menu.py',m)]:
 pathlib.Path(sys.argv[2]).with_name(filename).write_text(body+'\n')
UPDATE
 if cmp -s "$T/gateway.py" "$A/gateway.py" && cmp -s "$T/menu.py" "$A/menu.py";then echo 'Ya actualizado';exit 0;fi
 backup=$(mktemp -d /root/nvmenu-prev.XXXXXXXX)
 cp -p "$A/gateway.py" "$A/menu.py" "$backup/"
 echo "Copia de seguridad: $backup"
 if cmp -s "$T/gateway.py" "$A/gateway.py";then
  install -m644 "$T/menu.py" "$A/menu.next"
  mv "$A/menu.next" "$A/menu.py"
  if ! /usr/local/bin/menu status >/dev/null; then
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
 sed -i '/^ExecStart=\/opt\/nvmenu\/dns /s/ 127\.0\.0\.1:/ 127.0.0.2:/;/^StandardError=null$/d' "$dnsunit"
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
 /usr/local/bin/menu status >/dev/null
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
 apt-get update -qq
 DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends python3-pip
fi
PIP=(python3 -m pip)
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
types={'all':'Todo','ssh':'Solo SSH','dns':'Solo DNS','vless':'Solo VLESS'}
if 'profile' not in {r[1] for r in db.execute('pragma table_info(users)')}:
 db.execute("alter table users add column profile TEXT NOT NULL DEFAULT 'all' CHECK(profile IN ('all','ssh','dns','vless'))")
if 'devices' not in {r[1] for r in db.execute('pragma table_info(users)')}:
 db.execute("alter table users add column devices INTEGER NOT NULL DEFAULT 0")
def migrate():
 sql=db.execute("select sql from sqlite_master where name='users'").fetchone()[0]
 if "'vless'" in sql:return
 db.execute('begin immediate')
 try:
  db.execute("create table users_new(name TEXT PRIMARY KEY, salt BLOB, digest BLOB, token TEXT UNIQUE, cap INTEGER, expiry INTEGER, used INTEGER DEFAULT 0, enabled INTEGER DEFAULT 1, profile TEXT NOT NULL DEFAULT 'all' CHECK(profile IN ('all','ssh','dns','vless')), devices INTEGER NOT NULL DEFAULT 0)")
  db.execute("insert into users_new(name,salt,digest,token,cap,expiry,used,enabled,profile,devices) select name,salt,digest,token,cap,expiry,used,enabled,profile,devices from users")
  db.execute('drop table users')
  db.execute('alter table users_new rename to users')
  db.execute('commit')
 except Exception:
  db.execute('rollback');raise
try:migrate()
except sqlite3.OperationalError:pass
def purge():
 db.execute('delete from users where expiry>0 and expiry<=?',(time.time(),))
def lookup(name):
 return db.execute('select * from users where name=?',(name,)).fetchone()
def status(row):
 if not row or not row['enabled']:return 'suspendida'
 if row['expiry'] and row['expiry']<=time.time():return 'caducada'
 if row['cap'] and row['used']>=row['cap']:return 'agotada'
 return 'activa'
def digest(password,salt):
 return hashlib.pbkdf2_hmac('sha256',password.encode(),salt,600000)
def create(name,password,cap=0,expiry=0,profile='all',devices=0):
 if not re.fullmatch('[a-z][a-z0-9_-]{0,30}',name) or name=='root':raise ValueError('Usuario no válido')
 if not 1<=len(password)<=128:raise ValueError('La contraseña no puede estar vacía')
 salt=secrets.token_bytes(16)
 db.execute('insert into users(name,salt,digest,token,cap,expiry,profile,devices) values(?,?,?,?,?,?,?,?)',(name,salt,digest(password,salt),str(uuid.uuid4()),cap,expiry,profile,devices))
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
   if not allowed(ip):continue
   try:return await a.open_connection(str(ip),port,family=fam)
   except OSError:pass
 raise ValueError
active={}
ssh_sessions={}
vless_ips={}
UDPGW={7300,7200,7100,7555}
def allowed(ip):
 if not ip.is_global or ip.is_multicast or ip.is_reserved or str(ip) in conf['local']:return False
 return not (ip.version==6 and (ip.ipv4_mapped or ip.sixtofour or ip.teredo))
def dnsgw():
 try:
  for l in open('/etc/resolv.conf'):
   p=l.split()
   if len(p)>1 and p[0]=='nameserver':
    ip=ipaddress.ip_address(p[1].split('%')[0])
    if ip.version==4 and ip.is_global:return str(ip),53
 except (OSError,ValueError):pass
 return '1.1.1.1',53
async def udpgw(u,r,w):
 loop=a.get_running_loop();conns={};out=a.Queue()
 class P(a.DatagramProtocol):
  def __init__(s,cid,c):s.cid,s.c=cid,c
  def datagram_received(s,d,addr):
   if addr[0]==s.c['real'][0]:out.put_nowait((s.cid,d))
  def error_received(s,e):pass
 async def reader():
  while True:
   n=int.from_bytes(await r.readexactly(2),'little')
   pkt=await r.readexactly(n)
   if n<3:continue
   flags=pkt[0];cid=int.from_bytes(pkt[1:3],'little')
   if flags&1:continue
   v6=bool(flags&8);size=18 if v6 else 6
   if n<3+size:continue
   try:dst=ipaddress.ip_address(pkt[3:1+size])
   except ValueError:continue
   port=int.from_bytes(pkt[3+size-2:3+size],'big');data=pkt[3+size:]
   real=dnsgw() if flags&4 else (str(dst),port)
   rip=ipaddress.ip_address(real[0])
   if not 0<real[1]<=65535 or (not flags&4 and not allowed(rip)):continue
   c=conns.get(cid)
   if c and c['fam']!=rip.version:
    c['tr'].close();del conns[cid];c=None
   if not c:
    if len(conns)>=64:
     old=min(conns,key=lambda k:conns[k]['last']);conns.pop(old)['tr'].close()
    c={'dst':(dst.packed,port,v6),'real':real,'fam':rip.version,'last':time.time()}
    try:c['tr'],_=await loop.create_datagram_endpoint(lambda:P(cid,c),family=socket.AF_INET6 if rip.version==6 else socket.AF_INET)
    except OSError:continue
    conns[cid]=c
   elif flags&2:c['dst']=(dst.packed,port,v6);c['real']=real
   c['last']=time.time()
   if debit(u,len(data))<len(data):return
   with suppress(OSError):c['tr'].sendto(data,real)
 async def pump():
  while True:
   try:cid,d=await a.wait_for(out.get(),15)
   except a.TimeoutError:
    for k,c in list(conns.items()):
     if time.time()-c['last']>60:c['tr'].close();del conns[k]
    continue
   c=conns.get(cid)
   if not c:continue
   packed,port,v6=c['dst']
   pkt=bytes([8 if v6 else 0])+cid.to_bytes(2,'little')+packed+port.to_bytes(2,'big')+d
   if len(pkt)>65535 or debit(u,len(d))<len(d):continue
   c['last']=time.time()
   await send(w,len(pkt).to_bytes(2,'little')+pkt)
 try:await both(reader(),pump())
 finally:
  for c in conns.values():c['tr'].close()
async def udp_tunnel(u,r,w):
 try:
  if not valid(u):return
  active[w]=u
  await udpgw(u,r,w)
 except (EOFError,OSError,ValueError,asyncssh.Error):pass
 finally:
  active.pop(w,None);w.close()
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
 def connection_lost(self,e):
  active.pop(self.c,None);ssh_sessions.pop(self.c,None)
 def password_auth_supported(self):return True
 async def validate_password(self,name,pw):
  self.tries+=1
  if self.tries>3 or len(pw)>128:return False
  if gate.locked():await a.sleep(0.5);return False
  u=lookup(name)
  async with gate:
   check=await a.to_thread(digest,pw,u['salt'] if u else bytes(16))
  if u and hmac.compare_digest(check,u['digest']) and valid(u) and u['profile'] in ('all',self.mode):
   if u['devices'] and sum(1 for n in ssh_sessions.values() if n==u['name'])>=u['devices']:return False
   self.u=u
   ssh_sessions[self.c]=u['name']
   return True
  return False
 def auth_completed(self):active[self.c]=self.u
 def connection_requested(self,host,port,*args):
  if port in UDPGW and host in ('127.0.0.1','localhost'):
   async def handle(r,w):await udp_tunnel(self.u,r,w)
   return handle if valid(self.u) else False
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
 if not re.fullmatch(rb'GET /[^ \r\n]* HTTP/1\.[01]',lines[0]):raise ValueError
 fields={}
 for line in lines[1:-2]:
  k,sep,v=line.partition(b':')
  if not sep:continue
  fields.setdefault(k.strip().lower(),[]).append(v.strip())
 def tokens(k):return {x.strip().lower() for v in fields.get(k,[]) for x in v.split(b',')}
 if b'websocket' not in tokens(b'upgrade') or b'upgrade' not in tokens(b'connection'):raise ValueError
 if fields.get(b'sec-websocket-version')!=[b'13']:raise ValueError
 keys=fields.get(b'sec-websocket-key',[])
 if len(keys)!=1 or len(base64.b64decode(keys[0],validate=True))!=16:raise ValueError
 accept=base64.b64encode(hashlib.sha1(keys[0]+b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest())
 early=echo=b''
 offered=fields.get(b'sec-websocket-protocol',[b''])[0].split(b',')[0].strip()
 if offered and b'ed=' in lines[0]:
  try:early=base64.urlsafe_b64decode(offered+b'='*(-len(offered)%4));echo=b'Sec-WebSocket-Protocol: '+offered+b'\r\n'
  except ValueError:early=b''
 await send(w,b'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: '+accept+b'\r\n'+echo+b'\r\n')
 ws=BinaryWS(r,w);ws.buf.extend(early)
 return ws

async def vless(r,w):
 peer=w.get_extra_info('peername')[0];reg=None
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
   if status(u)!='activa' or u['profile'] not in ('all','vless'):return
   await take((await take(1))[0])
   if await take(1)!=b'\1':return
   p=int.from_bytes(await take(2),'big');kind=(await take(1))[0]
   if kind==2:host=(await take((await take(1))[0])).decode('ascii')
   elif kind in (1,3):host=str(ipaddress.ip_address(await take(4 if kind==1 else 16)))
   else:return
  ips=vless_ips.setdefault(u['name'],{})
  if u['devices'] and peer not in ips and len(ips)>=u['devices']:return
  ips[peer]=ips.get(peer,0)+1;reg=(ips,peer)
  await tunnel(u,host,p,r,w,True)
 except (EOFError,OSError,ValueError,a.LimitOverrunError):pass
 finally:
  if reg:
   reg[0][reg[1]]-=1
   if reg[0][reg[1]]<=0:del reg[0][reg[1]]
  w.close()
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
async def readblock(r,buf):
 while len(buf)<32768:
  buf=LEAD.sub(b'',buf,count=1)
  if buf.startswith(b'SSH-'):return None,buf
  m=END.search(buf)
  if b'SSH-' in buf:
   early=BANNER.search(buf)
   if early and (not m or early.start()<m.start()):m=early
  if m:
   header=re.sub(NL,b'\n',buf[:m.start()],flags=re.I)
   if not header or b'\0' in header:raise ValueError
   return header,buf[m.end():]
  try:
   b=await a.wait_for(r.read(4096),1.5 if buf.strip() else 10)
  except a.TimeoutError:
   if not buf.strip():raise
   b=b'\n' if LAST.search(buf) else b'\n\n'
  if not b:raise EOFError
  buf+=b
 raise ValueError
async def answer(w,header):
 fields={}
 for line in header.splitlines():
  k,sep,v=line.partition(b':')
  if sep:
   k=k.lower().strip()
   if k in (b'upgrade',b'connection',b'sec-websocket-protocol') and k in fields:
    fields[k]+=b', '+v.strip()
   else:fields[k]=v.strip()
 key=fields.get(b'sec-websocket-key')
 if key:
  try:
   if len(base64.b64decode(key,validate=True))!=16:key=None
  except ValueError:key=None
 ws=proto=None
 upgrade=fields.get(b'upgrade',b'').lower()
 if key or b'websocket' in upgrade or (not upgrade and b'upgrade' in fields.get(b'connection',b'').lower()):
  out=b'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n'
  if key:
   ws=Connection(ConnectionType.SERVER)
   out+=b'Sec-WebSocket-Accept: '+base64.b64encode(hashlib.sha1(key+b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest())+b'\r\n'
   for val in fields.get(b'sec-websocket-protocol',b'').split(b','):
    if val.strip() in (b'binary',b'ssh',b'base64'):
     proto=val.strip();out+=b'Sec-WebSocket-Protocol: '+proto+b'\r\n';break
  await send(w,out+b'\r\n')
  return ws,proto,True
 if upgrade in (b'ssh',b'ssh/2.0'):
  await send(w,b'HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: SSH/2.0\r\n\r\n')
  return None,None,True
 version=b'HTTP/1.0' if header.splitlines()[0].rstrip().upper().endswith(b'HTTP/1.0') else b'HTTP/1.1'
 await send(w,version+b' 200 Connection Established\r\n\r\n')
 return None,None,False
async def negotiate(r,w):
 buf=await r.readexactly(1)
 if buf[0] in (4,5):return await socks(r,w,buf[0])
 for _ in range(8):
  header,rest=await readblock(r,buf)
  if header is None:return None,rest,None
  ws,proto,final=await answer(w,header)
  if final:return ws,rest,proto
  if rest:buf=rest
  else:
   try:buf=await a.wait_for(r.read(4096),0.7)
   except a.TimeoutError:return None,b'',None
   if not buf:raise EOFError
 raise ValueError
async def strip_http(r,upstream,buf):
 while True:
  buf=LEAD.sub(b'',buf,count=1)
  if buf.startswith(b'SSH-'):
   await send(upstream,buf);return True
  m=END.search(buf)
  if m and buf[:1].isalpha():buf=buf[m.end():];continue
  if len(buf)>32768:raise ValueError
  b=await r.read(4096)
  if not b:return False
  buf+=b
async def front(r,w,tls=False):
 upstream=None
 try:
  ws,rest,proto=(None,b'',None) if tls else await a.wait_for(negotiate(r,w),10)
  rr,upstream=await a.open_connection('127.0.0.1',conf['ssh'][0])
  if not ws:
   async def up():
    if await strip_http(r,upstream,rest):await copy(r,upstream)
   await both(up(),copy(rr,w))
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
  listeners.append(await asyncssh.create_server(SSH,'',p,server_host_keys=[str(base/'host')],encoding=None,login_timeout=25,compression_algs=None,keepalive_interval=30,keepalive_count_max=3))
 async def tls(r,w):await front(r,w,True)
 for kind,handler in [('proxy',front),('tls',tls),('vless',vless)]:
  for p in conf[kind]:
   listeners.append(await a.start_server(handler,None,p,**({} if kind=='proxy' else dict(ssl=ctx,ssl_handshake_timeout=10))))
 nxt=0
 while True:
  await a.sleep(1)
  if time.time()>=nxt:purge();nxt=time.time()+30
  for c,u in list(active.items()):
   if not valid(u):
    with suppress(Exception):c.close()
    active.pop(c,None)
if __name__=='__main__':a.run(serve())

PY
cat > menu.py <<'PY'
from gateway import *
import subprocess as sp,datetime,decimal,atexit
def fixown():
 sp.run(['chown','-R','nvmenu:nvmenu','/var/lib/nvmenu'],stdout=sp.DEVNULL,stderr=sp.DEVNULL)
def ctl(*args):
 return sp.run(['systemctl',*args],stdout=sp.DEVNULL,stderr=sp.DEVNULL).returncode==0
color=sys.stdout.isatty() and os.getenv('TERM')!='dumb' and 'NO_COLOR' not in os.environ
def ink(s,c='36'):
 return f'\033[{c}m{s}\033[0m' if color else str(s)
def clear():
 if color: print('\033[2J\033[H',end='',flush=True)
def width():
 import shutil
 return max(30,min(60,shutil.get_terminal_size((80,24)).columns-2))
def plain(s):
 return len(re.sub(r'\x1b\[[\d;]*m','',s))
def head(t,c='38;5;39'):
 print('\n'+ink('╭─',c)+ink(f' {t} ','1;97;48;5;24')+ink('─'*max(1,width()-len(t)-5),c))
def foot(c='38;5;39'):
 print(ink('╰'+'─'*(width()-2),c))
def bar(s='',c='38;5;39'):
 print(ink('│',c)+'  '+s)
def line(k,v,c='1;97'):
 bar(ink(k.ljust(15),'37')+ink(v,c))
def box(t,items):
 n=width()-2
 print('\n'+ink('╭','38;5;39')+ink(f' {t} '.center(n,'─'),'1;96')+ink('╮','38;5;39'))
 for key,name,desc,c in items:
  text=' '+ink(f'[{key}]','1;'+c)+' '+ink(name,'1;97')
  room=n-plain(text)-4
  if desc and room>4:text+=ink(' · ','90')+ink(desc if len(desc)<=room else desc[:room-1]+'…','37')
  print(ink('│','38;5;39')+text+' '*max(0,n-plain(text))+ink('│','38;5;39'))
  if desc and room<len(desc):
   extra='     '+desc[:n-6]
   print(ink('│','38;5;39')+ink(extra,'37')+' '*max(0,n-len(extra))+ink('│','38;5;39'))
 print(ink('╰'+'─'*n+'╯','38;5;39'))
def ask(t):
 return input('  '+ink('▸ ','1;96')+ink(t+': ','1;97')).strip()
def ok(t):print('  '+ink('✔ '+t,'1;92'))
def bad(t):print('  '+ink('✘ '+t,'1;91'))
def warn(t):print('  '+ink('! '+t,'1;93'))
def pause():
 if sys.stdin.isatty():input(ink('\n  Pulsa Enter para continuar… ','90'))
def address():
 return conf.get('public') or next((x for x in conf['local'] if ipaddress.ip_address(x).is_global and ':' not in x),'')
def udpport():
 if conf.get('udp'):return int(conf['udp'])
 try:p=int(dnsenv().get('LISTEN','').rsplit(':',1)[-1])
 except ValueError:return 53
 if p!=53:
  try:
   f=base/'config.json';d=json.loads(f.read_text());d['udp']=p;f.write_text(json.dumps(d));conf['udp']=p
  except OSError:pass
 return p
def dnsinfo(c='38;5;39'):
 env=dnsenv();zone=env.get('ZONE')
 try:key=(base/'dns.pub').read_text().strip()
 except OSError:key='no encontrada en '+str(base/'dns.pub')
 bar(ink('SLOWDNS','1;96'),c)
 bar(ink('NS'.ljust(15),'37')+ink(zone or 'sin configurar (opción 4 del menú)','1;97' if zone else '1;93'),c)
 bar(ink('Resolver'.ljust(15),'37')+ink('8.8.8.8:53  o  1.1.1.1:53','1;92'),c)
 bar(ink('Puerto del DNS'.ljust(15),'37')+ink('53 UDP' if udpport()==53 else f"53 UDP externo → {udpport()} en el VPS",'1;92'),c)
 bar(ink('Puerto SSH'.ljust(15),'37')+ink(f"{conf['ssh'][0]} (el que usa el túnel DNS)",'1;97'),c)
 bar(ink('Clave pública','37'),c)
 print('   '+ink(key,'1;93'))
def localip():
 try:
  with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as x:
   x.connect(('8.8.8.8',80));mine=x.getsockname()[0]
  if mine in conf['local']:return ipaddress.ip_address(mine)
 except OSError:pass
 return next((ipaddress.ip_address(x) for x in conf['local'] if ':' not in x),None) or ipaddress.ip_address(conf['local'][0])
def listening(p):
 try:
  with socket.create_connection(('127.0.0.1',p),1.5):return True
  return True
 except OSError:return False
def ports():
 head('DATOS DE CONEXIÓN')
 line('Servidor',address() or 'consulta tu proveedor','1;96')
 bar()
 for k,n in [('ssh','SSH'),('proxy','Payload'),('tls','TLS'),('vless','VLESS')]:
  line(n,'   '.join(f"{p} {'✔' if listening(p) else '✘'}" for p in conf[k]),'1;92')
 bar(ink('Usa el último puerto de cada fila en la app. ✔ = el servidor lo escucha','90'))
 bar(ink('VLESS: cualquier ruta WS, Host y SNI vale','90'))
 bar();line('UDPGW','127.0.0.1:7300 (va dentro del SSH)','1;92')
 bar();dnsinfo()
 foot()
def dnsenv():
 p=base/'dns.env'
 return dict(x.split('=',1) for x in p.read_text().splitlines() if '=' in x) if p.is_file() else {}
RESOLVERS4=[('1.1.1.1',53),('8.8.8.8',53),('9.9.9.9',53)]
RESOLVERS6=[('2606:4700:4700::1111',53),('2001:4860:4860::8888',53)]
def skipname(d,i):
 while d[i]:
  if d[i]>=192:return i+2
  i+=d[i]+1
 return i+1
def dnsquery(name,kind,server):
 ident=secrets.token_bytes(2)
 q=b''.join(bytes([len(x)])+x.encode() for x in name.split('.'))+b'\0'
 packet=ident+b'\1\0\0\1\0\0\0\0\0\0'+q+kind.to_bytes(2,'big')+b'\0\1'
 try:
  with socket.socket(socket.AF_INET6 if ':' in server[0] else socket.AF_INET,socket.SOCK_DGRAM) as s:
   s.settimeout(5);s.connect(server);s.send(packet)
   d=s.recv(4096)
  if d[:2]!=ident:return []
  i=12
  for _ in range(int.from_bytes(d[4:6],'big')):i=skipname(d,i)+4
  out=[]
  for _ in range(int.from_bytes(d[6:8],'big')):
   i=skipname(d,i)
   t=int.from_bytes(d[i:i+2],'big');n=int.from_bytes(d[i+8:i+10],'big')
   out.append((t,d[i+10:i+10+n]));i+=10+n
  return out
 except (OSError,IndexError):return []
def checkzone(sock,domain,resolvers):
 """Escucha en el puerto DNS y pide a resolvers públicos un nombre aleatorio de la zona.
 Devuelve (llegó la consulta al VPS, volvió la respuesta)."""
 import threading
 token='nv'+secrets.token_hex(8)
 nonce=secrets.token_hex(8).encode()
 arrived=threading.Event();stop=threading.Event()
 def answer():
  sock.settimeout(0.3)
  while not stop.is_set():
   try:
    d,peer=sock.recvfrom(4096)
    if len(d)<17 or d[2]&0x80:continue
    end=skipname(d,12)+4
    if token.encode() not in d[12:end].lower():continue
    arrived.set()
    txt=d[end-4:end-2]==b'\0\x10'
    rr=b'\xc0\x0c\0\x10\0\1\0\0\0\0'+(len(nonce)+1).to_bytes(2,'big')+bytes([len(nonce)])+nonce if txt else b''
    sock.sendto(d[:2]+b'\x84\0\0\1'+(b'\0\1' if txt else b'\0\0')+b'\0\0\0\0'+d[12:end]+rr,peer)
   except (OSError,IndexError):pass
 t=threading.Thread(target=answer,daemon=True);t.start()
 back=False
 try:
  for server in resolvers:
   if any(k==16 and nonce in v for k,v in dnsquery(f'{token}.{domain}',16,server)):
    back=True;break
 finally:
  stop.set();t.join()
 return arrived.is_set(),back
def validhost(x):
 return len(x)<=200 and len(x.split('.'))>=3 and all(re.fullmatch('[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?',p) for p in x.split('.'))
def applydns(ip,port,domain,ns_host):
 """Comprueba la delegación y solo guarda la configuración si funciona."""
 bind=f'[{ip}]' if ip.version==6 else str(ip)
 path=base/'dns.env'
 old=path.read_text() if path.exists() else ''
 running=ctl('is-active','--quiet','nvdns')
 saved=False
 resolvers=RESOLVERS6 if ip.version==6 else RESOLVERS4
 if running:ctl('stop','nvdns')
 try:
  print('\n  '+ink('Comprobando tu configuración (hasta 30 s)…','1;96'))
  public=address()
  found=[]
  for server in resolvers:
   found=[socket.inet_ntoa(v) for t,v in dnsquery(ns_host,1,server) if t==1 and len(v)==4]
   if found:break
  if not found:bad(f'Registro A: {ns_host} no existe todavía')
  elif public and ':' not in public and public not in found:bad(f'Registro A: apunta a {", ".join(found)} y debe ser {public}')
  else:ok('Registro A correcto')
  try:
   with socket.socket(socket.AF_INET6 if ip.version==6 else socket.AF_INET,socket.SOCK_DGRAM) as sock:
    sock.bind((str(ip),port))
    arrived,back=checkzone(sock,domain,resolvers)
  except OSError:
   bad(f'El puerto UDP {port} está ocupado por otro programa');return False
  if not arrived:
   bad('La consulta de prueba NO llegó a este VPS')
   warn(f'Revisa el NS: {domain} → {ns_host}')
   warn(f'Abre el puerto UDP {port} en el firewall del proveedor')
   if port!=53:warn(f'VPS NAT: el UDP 53 externo debe reenviarse al {port} interno')
   warn('Si acabas de crear los registros, espera unos minutos')
   return False
  ok('Registro NS correcto: la consulta llegó al VPS')
  if not back:
   bad('La respuesta no volvió (firewall o NAT)');return False
  ok('La respuesta vuelve correctamente')
  path.write_text(f'LISTEN={bind}:{port}\nZONE={domain}\n')
  started=ctl('restart','nvdns')
  time.sleep(1)
  if not started or not ctl('is-active','--quiet','nvdns'):
   bad('El servicio SlowDNS no arrancó');return False
  ctl('enable','nvdns')
  saved=True
  return True
 finally:
  if not saved:
   ctl('stop','nvdns')
   if old:path.write_text(old)
   else:path.unlink(missing_ok=True)
   if running:ctl('start','nvdns')
def dns():
 ip=localip()
 port=udpport() if ip.version==4 else 53
 zone=dnsenv().get('ZONE')
 if zone and ctl('is-active','--quiet','nvdns'):
  head('SLOWDNS FUNCIONANDO','1;92')
  dnsinfo('1;92')
  foot('1;92')
  if ask('¿Cambiar la configuración? (s/N)').lower() not in ('s','si','sí'):return False
 while True:
  clear()
  head('CONFIGURAR SLOWDNS')
  bar('Escribe el subdominio para SlowDNS (el NS).')
  bar(ink('Ejemplo: dns.tudominio.com','90'))
  foot()
  domain=ask('Subdominio NS (Enter = volver)').lower().rstrip('.')
  if not domain:return False
  if not validhost(domain):
   bad('Dominio no válido. Debe ser como dns.tudominio.com');pause();continue
  parent='.'.join(domain.split('.')[-2:])
  ns_host=ask(f'Host del registro A (Enter = ns2.{parent})').lower().rstrip('.') or f'ns2.{parent}'
  if not validhost(ns_host) or ns_host==domain or ns_host.endswith('.'+domain):
   bad('El host A debe ser otro nombre, fuera del subdominio NS');pause();continue
  head('CREA ESTOS 2 REGISTROS DNS','38;5;214')
  bar(ink('1) Tipo A','1;93'),'38;5;214')
  bar('   Nombre:  '+ink(ns_host,'1;97'),'38;5;214')
  bar('   IPv4:    '+ink(address() or 'IP pública del VPS','1;92'),'38;5;214')
  bar('   Proxy:   '+ink('DNS only (nube gris)','1;93'),'38;5;214')
  bar('',  '38;5;214')
  bar(ink('2) Tipo NS','1;93'),'38;5;214')
  bar('   Nombre:  '+ink(domain,'1;97'),'38;5;214')
  bar('   Destino: '+ink(ns_host,'1;97'),'38;5;214')
  foot('38;5;214')
  if ask('Enter cuando estén creados (0 = salir)')=='0':return False
  if applydns(ip,port,domain,ns_host):break
  print('\n  '+ink(' NO ESTÁ BIEN CONFIGURADO ','1;97;41'))
  if ask('Enter para configurar de nuevo (0 = salir)')=='0':return False
 head('SLOWDNS FUNCIONANDO','1;92')
 dnsinfo('1;92')
 foot('1;92')
def dnsdiag():
 env=dnsenv();zone=env.get('ZONE');listen=env.get('LISTEN','')
 def row(good,text):
  (ok if good else bad)(text);return good
 head('DIAGNÓSTICO SLOWDNS')
 foot()
 row(bool(zone),'Dominio: '+(zone or 'sin configurar (opción 4)'))
 act=ctl('is-active','--quiet','nvdns')
 row(act,'Servicio nvdns '+('activo' if act else 'PARADO'))
 port=int(listen.rsplit(':',1)[-1]) if listen else 0
 bound=False
 for f in ('/proc/net/udp','/proc/net/udp6'):
  try:bound=bound or any(int(l.split()[1].split(':')[1],16)==port for l in open(f).read().splitlines()[1:])
  except (OSError,IndexError,ValueError):pass
 row(bound and port>0,f'Puerto UDP {port} abierto por el servicio')
 try:
  with socket.create_connection(('127.0.0.2',conf['ssh'][0]),5) as x:banner=x.recv(64)
  row(banner.startswith(b'SSH-'),f"SSH interno 127.0.0.2:{conf['ssh'][0]} responde")
 except OSError:row(False,f"SSH interno 127.0.0.2:{conf['ssh'][0]} NO responde")
 try:key=(base/'dns.pub').read_text().strip();row(len(key)==64,'Clave pública de 64 caracteres: '+key[:12]+'…'+key[-6:])
 except OSError:row(False,'Falta dns.pub')
 try:log=sp.run(['journalctl','-u','nvdns','-n','12','--no-pager','-o','cat'],capture_output=True,text=True).stdout.strip()
 except OSError:log=''
 print('\n  '+ink('Últimas líneas del registro DNS:','1;96'));print(log or '  (vacío)')
 warn('Conecta desde el móvil y mira en vivo: journalctl -fu nvdns')
 warn('Si al conectar no sale ninguna línea nueva, la consulta no llega al VPS')
def updates():
 import tempfile,urllib.request
 url='https://raw.githubusercontent.com/marcoselmoreno563-stack/VPS/main/install.sh'
 head('ACTUALIZAR')
 bar('Buscando la última versión en GitHub…')
 foot()
 try:
  with urllib.request.urlopen(url,timeout=20) as r:new=r.read().decode()
  parts={f:new.split(f"\ncat > {f} <<'PY'\n",1)[1].split("\nPY\n",1)[0] for f in ('menu.py','gateway.py')}
  for f,src in parts.items():compile(src,f,'exec')
 except (OSError,IndexError,SyntaxError,UnicodeDecodeError) as e:
  bad('No se pudo leer la versión de GitHub: '+str(e)[:80]);return
 if all(parts[f].rstrip()==(base/f).read_text().rstrip() for f in parts):
  ok('Ya tienes la última versión');return
 head('HAY UNA VERSIÓN NUEVA','1;92')
 bar('Se guarda copia de seguridad en /root.','1;92')
 if parts['gateway.py'].rstrip()!=(base/'gateway.py').read_text().rstrip():
  bar('Cambia el motor: los túneles se reinician unos segundos.','1;93')
 else:bar('Solo cambia el menú: los túneles no se tocan.','1;92')
 foot('1;92')
 if ask('¿Actualizar ahora? (s/N)').lower() not in ('s','si','sí','y','yes'):return False
 with tempfile.TemporaryDirectory() as d:
  tmp=Path(d)/'install.sh'
  tmp.write_text(new)
  r=sp.run(['bash',str(tmp),'--actualizar'],capture_output=True,text=True)
  if r.returncode:
   bad('No se pudo actualizar; sigues con la versión anterior')
   print('\n'.join((r.stdout+r.stderr).strip().splitlines()[-6:]));return
 ok('Actualizado')
 pause()
 fixown()
 os.execv('/usr/local/bin/menu',['menu'])
def askpassword():
 while True:
  p=ask('Contraseña')
  if 1<=len(p)<=128:return p
  bad('No puede estar vacía (máximo 128)')
def askdevices():
 while True:
  v=ask('Dispositivos a la vez (Enter = ilimitados)')
  if not v:return 0
  if v.isdecimal() and 1<=int(v)<=1000:return int(v)
  bad('Escribe un número, por ejemplo 1 o 2')
def limits():
 while True:
  v=ask('GB de datos (Enter = ilimitado)').replace(',','.')
  try:
   n=int(decimal.Decimal(v)*10**9) if v else 0
   if not v or 1<=n<=10**18:break
  except (ArithmeticError,ValueError):pass
  bad('Escribe un número, por ejemplo 10 o 2.5')
 while True:
  d=ask('Días de duración (Enter = sin caducidad)')
  if not d:return n,0
  if d.isdecimal() and 1<=int(d)<=36500:return n,int(time.time())+86400*int(d)
  bad('Escribe un número de días, por ejemplo 30')
def expires(u):
 return datetime.datetime.fromtimestamp(u['expiry']).strftime('%d/%m/%Y %H:%M') if u['expiry'] else 'Nunca'
def show(u):
 st=status(u)
 head(u['name'].upper())
 line('Estado',st.upper(),'1;92' if st=='activa' else '1;93')
 line('Tipo',types[u['profile']])
 cap=u['cap']
 line('Consumo',f"{u['used']/1e9:.2f} GB de "+(f'{cap/1e9:g} GB' if cap else '∞'))
 if cap:
  n=min(24,int(24*u['used']/cap))
  line('',ink('█'*n,'92')+ink('░'*(24-n),'90')+f" {100*u['used']/cap:.0f}%")
 line('Caduca',expires(u))
 line('Dispositivos',str(u['devices']) if u['devices'] else '∞')
 if u['profile'] in ('all','dns'):
  bar();dnsinfo()
 foot()
def created(u,password_):
 profile=u['profile']
 head('CUENTA CREADA','1;92')
 line('Usuario',u['name'])
 line('Contraseña',password_,'1;93')
 line('Tipo',types[profile])
 line('Datos',f"{u['cap']/1e9:g} GB" if u['cap'] else 'Ilimitados')
 line('Caduca',expires(u))
 line('Dispositivos',str(u['devices']) if u['devices'] else 'Ilimitados')
 if profile in ('all','ssh'):
  bar('','1;92');bar(ink('PUERTOS SSH','1;96'),'1;92')
  for k,n in [('ssh','Directo'),('proxy','Payload'),('tls','TLS')]:line(n,str(conf[k][-1]))
 if profile in ('all','dns'):
  bar('','1;92');dnsinfo('1;92')
 if profile=='all':
  bar('','1;92');bar(ink('Enlaces VLESS en Gestionar cuentas','90'),'1;92')
 if profile=='vless':
  bar('','1;92');line('Puerto VLESS',str(conf['vless'][-1]))
 foot('1;92')
def profiles(u):
 host=address()
 from cryptography import x509
 cert=x509.load_pem_x509_certificate((base/'tls.crt').read_bytes())
 try:
  san=cert.extensions.get_extension_for_class(x509.SubjectAlternativeName).value
  names=[n for n in san.get_values_for_type(x509.DNSName) if '*' not in n and n!='nvmenu.local']
  if names:host=names[0]
 except x509.ExtensionNotFound:pass
 head('VLESS · '+u['name'])
 line('UUID','')
 print(u['token'])
 line('Puerto',str(conf['vless'][-1]))
 foot()
 if not host:
  warn('No hay IP pública ni dominio para crear los enlaces');return
 from urllib.parse import quote
 dest=quote(host,safe='.-')
 link=f"vless://{u['token']}@{dest}:{conf['vless'][-1]}?encryption=none&security=tls"
 if not re.fullmatch('[0-9.]+',dest):link+='&sni='+dest
 if cert.issuer==cert.subject:link+='&allowInsecure=1'
 for label,params in [('TCP','type=tcp'),('WebSocket','type=ws&path=%2Fvless')]:
  print('\n  '+ink(label+' + TLS','1;96')+'\n'+link+'&'+params+'#'+u['name']+'-'+label)
 ok('Ruta WS, Host y SNI: pon los que quieras, conecta igual')
 if cert.issuer==cert.subject:warn('Certificado propio: activa "permitir inseguro" en la app')
def choose():
 box('TIPO DE CUENTA',[('1','Todo','SSH, proxy, TLS, SlowDNS y VLESS','92'),
  ('2','Solo SSH','directo, proxy y TLS','96'),
  ('3','Solo DNS','SSH dentro de SlowDNS','93'),
  ('4','Solo VLESS','TCP y WebSocket con TLS','95'),
  ('0','Volver','','91')])
 while True:
  pick=ask('Perfil')
  if pick in ('0',''):return None
  if pick in ('1','2','3','4'):return ('all','ssh','dns','vless')[int(pick)-1]
  bad('Escribe 1, 2, 3, 4 o 0')
def newaccount():
 profile=choose()
 if not profile:return False
 clear()
 head('NUEVA CUENTA · '+types[profile])
 bar(ink('Usuario: empieza por letra · a-z 0-9 _ -','90'))
 foot()
 while True:
  name=ask('Usuario (Enter = volver)')
  if not name:return False
  if not re.fullmatch('[a-z][a-z0-9_-]{0,30}',name) or name=='root':bad('Usuario no válido (usa minúsculas)')
  elif lookup(name):bad('Ese usuario ya existe')
  else:break
 p=askpassword()
 lim=limits()
 create(name,p,*lim,profile=profile,devices=askdevices())
 clear()
 created(lookup(name),p)
 if profile=='vless':profiles(lookup(name))
def account(name):
 while True:
  clear()
  u=lookup(name)
  if not u:return
  show(u)
  acts=[('type','Cambiar tipo','Todo, SSH, DNS o VLESS','96'),('pass','Cambiar contraseña','','96'),('limits','Cambiar GB, días y dispositivos','límites nuevos desde hoy','96'),('reset','Reiniciar consumo','pone los GB a cero','93'),
   ('toggle','Reactivar cuenta' if not u['enabled'] else 'Suspender cuenta','corta las sesiones al instante' if u['enabled'] else 'vuelve a dejarla conectar','93')]
  if u['profile'] in ('all','vless'):acts+=[('links','Ver enlaces VLESS','TCP y WebSocket con TLS','92'),('uuid','Renovar UUID','invalida el enlace actual','93')]
  acts.append(('del','Eliminar cuenta','no se puede deshacer','91'))
  box('ACCIONES',[(str(i),l,d,c) for i,(_,l,d,c) in enumerate(acts,1)]+[('0','Volver','','90')])
  k=ask('Acción')
  if k in ('0',''):return
  if not (k.isdecimal() and 1<=int(k)<=len(acts)):
   bad('Opción no válida');pause();continue
  act=acts[int(k)-1][0]
  if act=='type':
   profile=choose()
   if not profile or profile==u['profile']:continue
   db.execute('update users set profile=?,token=? where name=?',(profile,str(uuid.uuid4()),name))
   ok('Tipo cambiado. Sesiones cerradas y UUID renovado')
  elif act=='pass':
   salt=secrets.token_bytes(16)
   p=askpassword()
   db.execute('update users set salt=?,digest=? where name=?',(salt,digest(p,salt),name))
   ok('Contraseña nueva: '+p)
  elif act=='limits':
   warn('Sustituye los límites; los días cuentan desde hoy')
   lim=limits()
   db.execute('update users set cap=?,expiry=?,devices=? where name=?',(*lim,askdevices(),name))
   ok('Límites actualizados')
  elif act=='reset':
   if ask('Escribe SI para reiniciar el consumo').upper()!='SI':continue
   db.execute('update users set used=0 where name=?',(name,));ok('Consumo a cero')
  elif act=='toggle':
   db.execute('update users set enabled=? where name=?',(0 if u['enabled'] else 1,name))
   ok('Cuenta suspendida' if u['enabled'] else 'Cuenta reactivada')
  elif act=='links':clear();profiles(u)
  elif act=='uuid':
   if ask('Escribe SI para invalidar el UUID actual').upper()!='SI':continue
   db.execute('update users set token=? where name=?',(str(uuid.uuid4()),name));ok('UUID renovado')
  elif act=='del':
   if ask(f'Escribe "{name}" para eliminarla')==name:
    db.execute('delete from users where name=?',(name,));ok('Cuenta eliminada');pause();return
   warn('Eliminación cancelada')
  pause()
def left(u):
 st=status(u)
 if st!='activa':return st
 d=f"{max(1,int((u['expiry']-time.time()+86399)//86400))} días" if u['expiry'] else 'sin caducidad'
 g=f"{u['used']/1e9:.1f}/{u['cap']/1e9:g} GB" if u['cap'] else f"{u['used']/1e9:.1f} GB usados"
 return d+' · '+g
def accounts():
 while True:
  clear()
  purge()
  rows=list(db.execute('select * from users order by name'))
  if not rows:warn('No hay cuentas. Crea la primera con la opción 1.');return
  items=[(str(i),u['name']+' · '+types[u['profile']],left(u),'92' if status(u)=='activa' else '91') for i,u in enumerate(rows,1)]
  box(f'CUENTAS ({len(rows)})',items+[('0','Volver','','90')])
  k=ask('Número de cuenta')
  if k in ('0',''):return False
  if k.isdecimal() and 1<=int(k)<=len(rows):account(rows[int(k)-1]['name'])
  else:bad('Número fuera de la lista');pause()
def action(k):
 clear()
 return {'1':newaccount,'2':accounts,'3':ports,'4':dns,'5':dnsdiag,'6':updates}[k]()
options={'1':'Crear cuenta','2':'Gestionar cuentas','3':'Datos de conexión','4':'SlowDNS','5':'Diagnóstico DNS','6':'Actualizar','0':'Salir'}
hints={'1':'usuario, GB y días','2':'editar, suspender, borrar','3':'IP, puertos y enlaces','4':'dominio NS y clave','5':'qué falla en SlowDNS','6':'buscar versión nueva'}
def render():
 clear()
 purge()
 users=list(db.execute('select * from users'))
 live=[u for u in users if status(u)=='activa']
 soon=[u['name'] for u in live if u['expiry'] and u['expiry']-time.time()<3*86400]
 full=[u['name'] for u in live if u['cap'] and u['used']>=0.9*u['cap']]
 zone=dnsenv().get('ZONE')
 head('NV MENU')
 line('Servidor',address() or 'sin IP pública','1;96')
 up=ctl('is-active','--quiet','nvmenu')
 line('Túneles','● activos' if up else '● CAÍDOS','1;92' if up else '1;91')
 if not zone:line('SlowDNS','sin configurar','1;93')
 elif ctl('is-active','--quiet','nvdns'):line('SlowDNS','● '+zone,'1;92')
 else:line('SlowDNS','● CAÍDO','1;91')
 line('Cuentas',f'{len(live)} activas de {len(users)}')
 line('Tráfico',f"{sum(u['used'] for u in users)/1e9:.2f} GB gastados")
 if soon:line('Caducan pronto',', '.join(soon),'1;93')
 if full:line('Casi sin GB',', '.join(full),'1;93')
 foot()
 box('MENÚ',[(k,v,hints.get(k,''),{'1':'92','4':'93','0':'91'}.get(k,'96')) for k,v in options.items()])
if __name__=='__main__':
 atexit.register(fixown)
 if len(sys.argv)>1:ports();sys.exit()
 while True:
  try:
   render()
   k=input(ink('  ▸ ','1;96')+ink('Opción [0–6]  ','1;97')).strip()
   if not k:continue
   if k=='0':break
   if k not in options:bad('Elige un número del 0 al 6')
   elif action(k) is False:continue
  except (EOFError,KeyboardInterrupt):break
  except Exception as e:bad('No se pudo completar: '+str(e))
  try:pause()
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
for k,ports in dict(ssh=[22,2222,22222,2200,2022,222],proxy=[80,8080,18080,8880,8000,8888],tls=[4443,8443,14443,2053,2083,9443],vless=[443,8444,14444,2087,2096,10443]).items():
 p=next((x for x in ports if free(x)),None) or next((x for x in range(20000,60000) if free(x)),None)
 if not p:raise SystemExit('Sin puerto libre para '+k)
 c[k]=[p]
for k,v in zip(('ssh','proxy','tls','vless'),os.environ.get('NAT_PORTS','').split()):
 p=int(v)
 if not free(p):raise SystemExit(f'El puerto NAT {v} lo usa otro programa en este VPS. Libéralo o pide a tu proveedor otro puerto: el externo y el interno deben coincidir.')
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
