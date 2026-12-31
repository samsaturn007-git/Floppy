#!/usr/bin/env python3
"""Run real local MCP clients against an isolated Floppy journal. No model request."""
from pathlib import Path
import json
import os
import shutil
import signal
import subprocess as sp
import tempfile

repo = Path(__file__).resolve().parents[1]
agent = Path(os.environ.get("FLOPPY_DIST",repo/"dist")).resolve()/"Floppy.app/Contents/MacOS/floppy-agent"
def run(root):
    work = root/"workspace"
    work.mkdir()
    isolated = root/"settings"
    isolated.mkdir()
    env = {"HOME":str(root),"PATH":os.environ['PATH'],"CODEX_HOME":str(isolated),
           "CLAUDE_CONFIG_DIR":str(root/"client"), "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC":"1",
           "DISABLE_AUTOUPDATER":"1","DISABLE_TELEMETRY":"1","DISABLE_ERROR_REPORTING":"1",
           "OPENAI_BASE_URL":"http://127.0.0.1:1/v1","ANTHROPIC_BASE_URL":"http://127.0.0.1:1"}
    binary = Path(sp.check_output(['swift','build','--show-bin-path'],cwd=repo,text=True).strip())
    swift = root/'fixture.swift'
    swift.write_text("""
import Core
import Foundation
let base = URL(fileURLWithPath: fm.currentDirectoryPath)
let root = base.child("Downloads")
let db = try Journal(base.child("State"))
if CommandLine.arguments.last == "exclude" {
  try db.save(ScanOptions(excluded: [root.child("Sample.txt").path]))
} else if CommandLine.arguments.last == "reset" {
  for option in try db.load(ScanOptions.self) { try db.remove(option.id) }
  try check(try db.load(AgentProposal.self).isEmpty, "Stale proposal was persisted")
} else if CommandLine.arguments.count == 3 {
  try DesktopCatalog.export(to:base.child("Floppy Plugin"), agent:URL(fileURLWithPath:CommandLine.arguments[2]))
} else if CommandLine.arguments.count == 1 {
  try fm.createDirectory(at: root, withIntermediateDirectories: false)
  try Data("Sample".utf8).write(to: root.child("Sample.txt"))
  let token = AgentGrant.token()
  try db.save(AgentGrant(name:"Local",root:root,destination:nil,token:token))
  print(token)
} else {
  let records = try db.load(AgentProposal.self).filter { $0.status == "Pending" }
  try check(records.count == 1 && records[0].id.uuidString == CommandLine.arguments[1], "Unexpected proposal")
  try records[0].approve(db) { _,_ in }
}
""")
    fixture = root/'fixture'
    sp.run(['xcrun','swiftc','-I',binary,binary/'Core.o',swift,'-o',fixture],check=True)
    token = sp.check_output([fixture],cwd=root,text=True).strip()
    command = dict(command=str(agent),args=['--fixture',str(root/'State')],env={'FLOPPY_GRANT':token})
    if shutil.which("claude"):
        config = root/'client'
        config.mkdir()
        settings = {'projects':{str(work):{'hasTrustDialogAccepted':True,'mcpServers':{'floppy':command}}}}
        (config/'.claude.json').write_text(json.dumps(settings))
        result = sp.run(['claude','mcp','list'],env=env,cwd=work,capture_output=True,text=True,timeout=25)
        assert result.returncode==0 and 'floppy:' in result.stdout and 'Connected' in result.stdout, (
            'Claude Code did not connect',result.stdout.replace(token,'[redacted]')[:250])
        print("PASS Claude Code connected to the packaged stdio server")
    if not shutil.which("codex"):
        raise RuntimeError('Codex CLI is required for the host test')
    (isolated/'config.toml').write_text(
        'model_provider = "fixture"\n[model_providers.fixture]\nname = "Local fixture"\n'
        'base_url = "http://127.0.0.1:1/v1"\nwire_api = "responses"\n'
        '[mcp_servers.floppy]\ncommand = '+json.dumps(str(agent))+'\nargs = '+json.dumps(command['args'])+
        '\nenv = { FLOPPY_GRANT = '+json.dumps(token)+' }\n')
    def start_host():
        return sp.Popen(['codex','app-server'],env=env,cwd=work,text=True,stdin=sp.PIPE,stdout=sp.PIPE,
                    stderr=sp.DEVNULL,start_new_session=True)
    host = start_host()
    def rpc(method,params,*,expected_error=None):
        host.stdin.write(json.dumps(dict(id=1,method=method,params=params))+'\n')
        host.stdin.flush()
        for line in host.stdout:
            reply=json.loads(line)
            if reply.get('id')==1 and 'method' not in reply:
                if expected_error is not None:
                    assert reply.get('error',{}).get('code') == expected_error, 'Expected a rejected request'
                    return reply['error']
                if 'error' in reply: raise RuntimeError(str(reply['error']).replace(token,'[redacted]')[:240])
                return reply['result']
        raise RuntimeError("Codex app server exited")
    def timeout(*_):
        raise TimeoutError("Local host did not respond")
    signal.signal(signal.SIGALRM,timeout)
    def connect():
        rpc('initialize',{'clientInfo':{'name':'floppy_check','version':'1.0.0'},
                          'capabilities':{'experimentalApi':True}})
        host.stdin.write('{"method":"initialized"}\n')
        thread=rpc('thread/start',{'cwd':str(work),'ephemeral':True})['thread']['id']
        result=rpc('mcpServerStatus/list',{'threadId':thread,'serverName':'floppy'})
        server=next(s for s in result['data'] if s['name']=='floppy')
        assert len(server['tools'])==8, list(server['tools'])
        return thread
    signal.alarm(45)
    try:
        thread=connect()
        def call(name,**args):
            reply=rpc('mcpServer/tool/call',dict(threadId=thread,server='floppy',tool=name,arguments=args))
            assert not reply.get('isError')
            return json.loads(reply['content'][0]['text'])
        guides = call("list_guides")
        assert {"npm", "restore", "space", "preload"} <= {g["id"] for g in guides}
        for g in guides:
            guide = call("read_guide", id=g["id"])
            assert guide["title"] == g["title"] and guide["text"]
        assert "Put Back" in call("read_guide",id="restore")["text"]
        files=call("scan")
        assert len(files)==1 and set(files[0])=={'id','bytes'} and files==call("list_candidates")
        original=root/'Downloads/Sample.txt'
        sp.run([fixture,'exclude'],cwd=root,check=True)
        stale=rpc('mcpServer/tool/call',dict(threadId=thread,server='floppy',tool='propose_trash',
                                            arguments={'id':files[0]['id']}),expected_error=-32602)
        assert stale['message']=='Invalid, expired or unavailable request. Check access in Floppy.'
        assert original.exists() and call("list_candidates")==[]
        sp.run([fixture,'reset'],cwd=root,check=True)
        files=call("scan")
        assert len(files)==1
        print("PASS updated exclusions invalidated file IDs before a Trash proposal could be queued")
        request=call('propose_organization',id=files[0]['id'])
        assert original.exists()
        sp.run([fixture,request['proposal']],cwd=root,check=True)
        assert not original.exists()
        undo=call('request_undo',id=request['proposal'])
        assert not original.exists()
        sp.run([fixture,undo['proposal']],cwd=root,check=True)
        assert original.read_text()=='Sample'
        print("PASS Codex host listed eight tools, read every guide, scanned without names and requested approval for a move and undo")
        # Use fresh test files. Finder attributes may protect the restored document.
        batch = [root/'Downloads'/name for name in ('Draft.txt', 'Notes.txt')]
        for size, path in enumerate(batch, start=128):
            path.write_bytes(b'x' * size)
        entries = call("scan")
        assert all(set(row)=={'id','bytes'} for row in entries)
        ids = [row['id'] for row in entries if row['bytes'] in (128,129)]
        assert len(ids)==2
        request = call("propose_trash", ids=ids)
        assert len(set(request['proposals']))==2 and request['status']=='Awaiting approval in Floppy'
        assert all(path.read_bytes()==b'x'*size for size,path in enumerate(batch,start=128))
        print("PASS Codex requested two Trash approvals together and both files stayed in place")
    finally:
        signal.alarm(0)
        if host.poll() is None:
            os.killpg(host.pid, signal.SIGTERM)
            host.wait(timeout=8)

    # Exercise the app's exported compatibility catalog in a new host, with
    # no manually configured server, account credentials or real grant.
    sp.run([fixture,'catalog',agent],cwd=root,check=True)
    catalog=root/'Floppy Plugin'
    config=isolated/'config.toml'
    config.write_text(config.read_text().split('[mcp_servers.floppy]')[0])
    for args in [['marketplace','add','.'],['add','floppy@floppy-local']]:
        sp.run(['codex','plugin',*args],env=env,cwd=catalog,check=True,timeout=30,stdout=sp.DEVNULL)
    assert 'mcp_servers.floppy' not in config.read_text()
    host=start_host()
    signal.alarm(45)
    try:
        connect()
        print('PASS Codex installed the exported local plugin and discovered all eight tools')
    finally:
        signal.alarm(0)
        if host.poll() is None:
            os.killpg(host.pid, signal.SIGTERM)
            host.wait(timeout=8)

if __name__=='__main__':
    with tempfile.TemporaryDirectory(prefix='FloppyMCP-') as folder:
        run(Path(folder).resolve())
