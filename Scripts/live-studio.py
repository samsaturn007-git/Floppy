#!/usr/bin/env python3
"""A 40 GB seekable 4K stream over loopback HTTPS WebDAV, without a 40 GB test disk."""
import http.server
import importlib.util
import math
import os
from pathlib import Path
import re
import shutil
import ssl
import struct
import subprocess as sp
import sys
import tempfile
import threading
import time

repo = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("live", repo/"Scripts/live-local.py")
live = importlib.util.module_from_spec(spec)
sys.dont_write_bytecode = True
spec.loader.exec_module(live)

def u32(i):
    return struct.pack(">I",i)

def atom(tag,payload):
    return u32(8+len(payload)) + tag + payload

def atoms(raw):
    pos=0
    while pos < len(raw):
        n,tag=struct.unpack_from(">I4s",raw,pos)
        assert n >= 8 and pos+n <= len(raw)
        yield tag,raw[pos+8:pos+n]
        pos+=n

def stream(raw):
    # Repeat independently decodable GOPs. Every byte of mdat is H.264 video.
    # Rebuild times, sync samples, sizes and 64-bit offsets in the front index.
    items=dict(atoms(raw))
    payload=items[b'mdat']
    copies=math.ceil(40_000_000_000/len(payload))
    ftyp=atom(b'ftyp',items[b'ftyp'])
    def rewrite(tag,body,start):
        if tag in (b'moov',b'trak',b'mdia',b'minf',b'stbl'):
            body=b''.join(rewrite(k,v,start) for k,v in atoms(body))
        if tag in (b'mvhd',b'mdhd',b'tkhd',b'stts'):
            i={b'mvhd':16,b'mdhd':16,b'tkhd':20,b'stts':8}[tag]
            assert body[0]==0
            old=struct.unpack_from('>I',body,i)[0]
            body=body[:i]+u32(old*copies)+body[i+4:]
        if tag==b'stss':
            points=struct.unpack('>4I',body[8:])
            assert points==(1,25,49,73)
            body=bytes(4)+u32(4*copies)+b''.join(u32(1+i*24) for i in range(copies*4))
        if tag==b'stsc':
            body=struct.pack('>5I',0,1,1,96,1)
        if tag==b'stsz':
            assert len(body)==12+96*4 and sum(struct.unpack('>96I',body[12:]))==len(payload)
            body=bytes(8)+u32(96*copies)+body[12:]*copies
        if tag==b'stco':
            tag=b'co64'
            body=bytes(4)+u32(copies)+b''.join(struct.pack('>Q',start+i*len(payload)) for i in range(copies))
        return atom(tag,body)
    size=len(payload)*copies
    offset=len(ftyp)+len(rewrite(b'moov',items[b'moov'],0))+16
    header=ftyp+rewrite(b'moov',items[b'moov'],offset)+struct.pack('>I4sQ',1,b'mdat',size+16)
    assert len(header)==offset
    def read(start,end):
        data=header[start:end]
        start=max(start,offset)
        while start<end:
            pos=(start-offset)%len(payload)
            chunk=payload[pos:pos+end-start]
            data+=chunk
            start+=len(chunk)
        return data
    return size+offset,read

def run(root,ffmpeg):
    live.create_tls(root)
    src=root/'clip.mp4'
    sp.run([ffmpeg,'-loglevel','error','-nostdin','-f','lavfi','-i','testsrc2=size=3840x2160:rate=24:duration=4',
            '-c:v','libx264','-preset','ultrafast','-tune','zerolatency','-pix_fmt','yuv420p','-g','24',
            '-sc_threshold','0','-bf','0','-threads','4','-b:v','40M','-video_track_timescale','24000',
            '-movflags','faststart','-use_editlist','0',src],check=True)
    length,read=stream(src.read_bytes())
    ranges=[]
    paced='--playback' in sys.argv
    started=time.monotonic()
    link=threading.Lock()
    class DAV(http.server.BaseHTTPRequestHandler):
        protocol_version="HTTP/1.1"
        def log_message(self,*args): pass
        def handle(self):
            try: super().handle()
            except (BrokenPipeError, ConnectionResetError, ssl.SSLEOFError): pass
        def send(self,status,n):
            self.send_response(status)
            self.send_header('Content-Length',str(n))
            self.send_header('Accept-Ranges','bytes')
            self.send_header('Last-Modified','Thu, 01 May 2025 00:00:00 GMT')
            self.send_header('ETag','"studio"')
            self.send_header('Content-Type','application/xml' if status==207 else 'video/mp4')
        def do_PROPFIND(self):
            self.rfile.read(int(self.headers.get('Content-Length','0')))
            names=['/dav/Studio.mp4'] if self.path.endswith('mp4') else ['/dav/']
            if names==['/dav/'] and self.headers.get('Depth')!='0': names.append('/dav/Studio.mp4')
            body='<d:multistatus xmlns:d="DAV:">'
            for name in names:
                kind='<d:collection/>' if name.endswith('/') else ''
                body+=f"""<d:response><d:href>{name}</d:href><d:propstat><d:prop>
                <d:resourcetype>{kind}</d:resourcetype><d:getcontentlength>{0 if kind else length}</d:getcontentlength>
                <d:getlastmodified>Thu, 01 May 2025 00:00:00 GMT</d:getlastmodified>
                <d:getetag>"studio"</d:getetag></d:prop><d:status>HTTP/1.1 200 OK</d:status>
                </d:propstat></d:response>"""
            data=(body+'</d:multistatus>').encode()
            self.send(207,len(data))
            self.end_headers()
            self.wfile.write(data)
        def do_HEAD(self):
            self.send(200,length)
            self.end_headers()
        def do_GET(self):
            match=re.fullmatch(r'bytes=(\d+)-(\d+)',self.headers.get('Range',''))
            if not match or self.path!='/dav/Studio.mp4':
                ranges.append((0,length))
                return self.send_error(416)
            first,last=map(int,match.groups())
            end=min(last+1,length)
            ranges.append((first,end-first))
            if os.getenv('FLOPPY_TRACE_STUDIO'):
                print('GET',round(time.monotonic()-started,2),first,end-first)
            if not 0<end-first<=1048576: return self.send_error(416)
            if paced: time.sleep(.02)
            self.send(206,end-first)
            self.send_header('Content-Range',f'bytes {first}-{end-1}/{length}')
            self.end_headers()
            try:
                data=read(first,end)
                if paced:
                    # Model 20 ms response latency and share 80 Mbit/s across requests.
                    for i in range(0,len(data),65536):
                        block=data[i:i+65536]
                        # Reserve the bandwidth, then release the shared timer
                        # before writing. A paused range can block its socket.
                        with link:
                            time.sleep(len(block)/10_000_000)
                        self.wfile.write(block)
                else:
                    self.wfile.write(data)
            except (BrokenPipeError, ConnectionResetError, ssl.SSLError): pass
    server=http.server.ThreadingHTTPServer(('127.0.0.1',0),DAV)
    ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(root/'certs/public.crt',root/'certs/private.key')
    server.socket=ctx.wrap_socket(server.socket,server_side=True)
    thread=threading.Thread(target=server.serve_forever,daemon=True)
    thread.start()
    try:
        print('Studio movie size',length)
        sp.run([repo/'Scripts/test-cloud-drive.sh','--packaged','--studio'],cwd=repo,timeout=290,check=True,
               env=dict(os.environ,FLOPPY_STUDIO_PORT=str(server.server_port),
                        FLOPPY_STUDIO_PLAYBACK='1' if paced else '0',
                        FLOPPY_TEST_FFMPEG=ffmpeg,FLOPPY_DRIVE_CA=str(root/'ca.crt')))
        total=sum(n for start,n in ranges)
        assert total<length//20 and max(start for start,n in ranges)>length*.95
        assert all(0<n<=1048576 for start,n in ranges)
        print('PASS',len(ranges),'HTTPS ranges, maximum 1 MiB,',total,'requested bytes, farthest offset',
              max(start for start,n in ranges))
    finally:
        server.shutdown()
        server.server_close()

if __name__=='__main__':
    codec=shutil.which('ffmpeg')
    if not codec:
        import imageio_ffmpeg
        codec=imageio_ffmpeg.get_ffmpeg_exe()
    with tempfile.TemporaryDirectory(prefix='FloppyStudio-') as folder:
        root = Path(folder).resolve()
        if '--small-disk' in sys.argv:
            image = root / 'studio.sparseimage'
            # Keep the mount outside the automatic scratch cleanup, even if detach fails.
            mount = Path(tempfile.mkdtemp(prefix='FloppyStudioMount-')).resolve()
            try:
                sp.run(['hdiutil','create','-size','8g','-fs','APFS','-volname','FloppyStudio',
                        '-type','SPARSE',image],check=True)
                sp.run(['hdiutil','attach','-nobrowse','-mountpoint',mount,image],check=True)
                try:
                    os.environ['FLOPPY_STUDIO_DISK']=str(mount)
                    run(root,codec)
                finally:
                    sp.run(['hdiutil','detach',mount],check=True)
            finally:
                if not os.path.ismount(mount):
                    mount.rmdir()
        else:
            run(root,codec)
