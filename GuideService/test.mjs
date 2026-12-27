import assert from 'node:assert/strict'
import worker from './worker.mjs'
function call(method,params={},id=1,headers={}) {
  return worker.fetch(new Request('https://example.test/mcp',{method:'POST',
    headers:{'content-type':'application/json',...headers},
    body:JSON.stringify({jsonrpc:'2.0',id,method,params})}))
}
const rpc=async (...args)=>(await call(...args)).json()
assert.equal((await rpc('initialize')).result.serverInfo.name,'Floppy Guides')
assert.equal((await worker.fetch(new Request('https://example.test/mcp',{method:'POST',
  headers:{'content-type':'application/json'},body:'{"jsonrpc":"2.0","method":"notifications/initialized"}'}))).status,202)
assert.equal((await call('ping',{},1,{origin:'https://other.test'})).status,403)
assert.equal((await call('ping',{value:'x'.repeat(16385)})).status,413)
assert.deepEqual((await rpc('tools/list')).result.tools.map(t=>t.name),['list_guides','read_guide'])
const origin = 'https://guides.example.test'
const config = {ALLOWED_ORIGIN:origin}
const preflight = new Request('https://example.test/mcp',{method:'OPTIONS',
  headers:{origin,'access-control-request-method':'POST','access-control-request-headers':'content-type,mcp-protocol-version'}})
assert.equal((await worker.fetch(preflight)).status,403)
const allowed = await worker.fetch(preflight,config)
assert.equal(allowed.status,204)
assert.equal(allowed.headers.get('access-control-allow-origin'),origin)
assert.match(allowed.headers.get('access-control-allow-headers'),/MCP-Protocol-Version/i)
const browser = await worker.fetch(new Request('https://example.test/mcp',{method:'POST',
  headers:{origin,'content-type':'application/json'},
  body:JSON.stringify({jsonrpc:'2.0',id:3,method:'ping'})}),config)
assert.equal(browser.headers.get('access-control-allow-origin'),origin)
assert.deepEqual((await browser.json()).result,{})
assert.equal((await worker.fetch(new Request('https://example.test/mcp'))).status,405)
const invoke=async (name,args)=>rpc('tools/call',{name,arguments:args})
const read=async (...args)=>JSON.parse((await invoke(...args)).result.content[0].text)
const topics=await read('list_guides',{})
assert.equal(topics.length,new Set(topics.map(t=>t.id)).size)
for(const topic of topics) {
  const guide=await read('read_guide',{id:topic.id})
  assert.equal(guide.title,topic.title)
  assert(guide.text.length>50)
}
for(const [name,args] of [['read_guide',{id:'../etc'}],['list_guides',{path:'/'}],
  ['scan',{}],['propose_trash',{id:'abc'}],['read_guide',{id:'npm',path:'abc'}]]) {
  assert.equal((await invoke(name,args)).error.code,-32602)
}
console.log('PASS read-only guide service,',topics.length,'articles, size, origin and input checks')
