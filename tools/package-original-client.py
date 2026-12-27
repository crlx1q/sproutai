"""Incrementally package our previous native ARM64 Flutter container with the newly compiled app.
Usage: package-original-client.py Sprout-AI-2.1.2-QA-arm64.apk path/to/app.so output-unsigned.apk
Input must be the exact canonical 2.1.2 QA APK. Sign result with a separate private test key.
"""
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_STORED
from struct import pack,pack_into,unpack_from
from hashlib import sha256
import sys
base, aot, out = map(Path,sys.argv[1:])
def req(test,why):
 if not test: raise ValueError(why)
req(sha256(base.read_bytes()).hexdigest()=='41867dbbfc288a3c7cd8a14b99453b1e62bd5ba017f5fd7b13d9633fbc7438e1','unexpected base APK')
def rep(b,old,new,n):
 o=old.encode('utf-16-le');v=new.encode('utf-16-le')
 req(len(o)==len(v) and b.count(o)==n,'unexpected string pool');return b.replace(o,v)
def manifest(raw):
 b=bytearray(raw)
 b=rep(b,'com.crlx1q.sproutai.rustqa','com.crlx1q.sproutai.online',6)
 b=rep(b,'Sprout AI QA','Sprout AI Go',1)
 b=rep(b,'2.1.2','2.1.3',1)
 pos=8; attrs=[];changed=[]
 while pos<len(b):
  typ,head,length=unpack_from('<HHI',b,pos);req(length>=8,'XML chunk')
  if typ==0x180: attrs=list(unpack_from('<%dI'%((length-head)//4),b,pos+head))
  if typ==0x102:
   off,size,num=unpack_from('<HHH',b,pos+24)
   for i in range(num):
    k=pos+16+off+size*i;name=unpack_from('<I',b,k+4)[0]
    rid=attrs[name] if name<len(attrs) else 0
    if rid in (0x0101021b,0x010104ec):
     old,new={0x0101021b:(2005,2006),0x010104ec:(0xffffffff,0)}[rid]
     req(unpack_from('<I',b,k+16)[0]==old,'unexpected attribute');pack_into('<I',b,k+16,new);changed.append(rid)
  pos+=length
 req(sorted(changed)==[0x0101021b,0x010104ec],'version and HTTPS policy')
 return b
app=aot.read_bytes()
req(b'https://sproutai.crlx1q.com' in app and b'http://127.0.0.1:3000' not in app,'API origin')
req(all(s in app for s in [b'sprout_alloc',b'libsprout_core.so']),'Rust symbols')
with ZipFile(base) as src,ZipFile(out,'w',compresslevel=6) as dest:
 for old in src.infolist():
  name=old.filename; data=src.read(old)
  if name=='AndroidManifest.xml':data=manifest(data)
  elif name=='resources.arsc':data=rep(data,'com.crlx1q.sproutai.rustqa','com.crlx1q.sproutai.online',1)
  elif name=='lib/arm64-v8a/libapp.so':data=app
  n=ZipInfo(name,old.date_time);n.compress_type=old.compress_type;n.external_attr=old.external_attr
  if n.compress_type==ZIP_STORED:
   alignment=16384 if name.endswith('.so') else 4
   missing=(-(dest.fp.tell()+30+len(name.encode())))%alignment
   if missing:
    if missing<4:missing+=alignment
    n.extra=pack('<HH',0xd935,missing-4)+bytes(missing-4)
  dest.writestr(n,data)
print('Wrote unsigned APK; sign separately:',out)
