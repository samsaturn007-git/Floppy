// Stateless MCP over HTTP. This worker imports only the static public guide catalog.
import '../Website/guides.js'
const guides = globalThis.floppyGuides
const topics = guides.map(({id,title})=>({id,title}))
const version = '2025-06-18'
const tools = [
  {name:'list_guides',description:'List public Floppy storage guides.',
    inputSchema:{type:'object',properties:{},additionalProperties:false}},
  {name:'read_guide',description:'Read a public guide by the ID from list_guides.',
    inputSchema:{type:'object',properties:{id:{type:'string'}},required:['id'],additionalProperties:false}}
]
const reply = (id,value,status=200)=>Response.json({jsonrpc:'2.0',id,...value},{status})
const error = (id,code,message,status)=>reply(id,{error:{code,message}},status)
const object = value=>value!==null&&typeof value==='object'&&!Array.isArray(value)
export default {
  async fetch(req,env={}) {
    const url = new URL(req.url)
    if (url.pathname!=='/mcp') return new Response(null,{status:404})
    const origin = req.headers.get('origin')
    if (origin && origin!==url.origin && (origin==='null' || origin!==env.ALLOWED_ORIGIN))
      return new Response(null,{status:403})
    const response = req.method==='POST' ? await handleRequest(req) :
      req.method==='OPTIONS' ? new Response(null,{status:204,headers:{
        'Access-Control-Allow-Methods':'POST',
        'Access-Control-Allow-Headers':'Content-Type, MCP-Protocol-Version',
        'Access-Control-Max-Age':'600'
      }}) : new Response(null,{status:405,headers:{Allow:'POST, OPTIONS'}})
    response.headers.set('Vary','Origin')
    if (origin) response.headers.set('Access-Control-Allow-Origin',origin)
    return response
  }
}
async function handleRequest(req) {
  if (req.headers.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/json')
    return new Response(null,{status:415})
  let rpc
  try {
    if (Number(req.headers.get('content-length'))>16384) return new Response(null,{status:413})
    const reader = req.body.getReader()
    let length = 0, body = ''
    const decoder = new TextDecoder('utf-8',{fatal:true})
    while(true) {
      const part = await reader.read()
      if (part.done) break
      length+=part.value.length
      if (length>16384) { await reader.cancel();return new Response(null,{status:413}) }
      body+=decoder.decode(part.value,{stream:true})
    }
    rpc=JSON.parse(body+decoder.decode())
  } catch { return error(null,-32700,'Invalid JSON',400) }
  if (!object(rpc) || rpc.jsonrpc!=='2.0' || typeof rpc.method!=='string')
    return error(null,-32600,'Invalid request',400)
  const {id,method,params={}}=rpc
  if (id===undefined) return new Response(null,{status:202})
  if (typeof id!=='string'&&!Number.isSafeInteger(id)) return error(null,-32600,'Invalid ID',400)
  if (!object(params)) return error(id,-32602,'Invalid parameters')
  if (method==='initialize') return reply(id,{result:{
    protocolVersion:version,capabilities:{tools:{}},serverInfo:{name:'Floppy Guides',version:'1.0.0'}
  }})
  if (method==='ping') return reply(id,{result:{}})
  if (method==='tools/list') return reply(id,{result:{tools}})
  if (method!=='tools/call') return error(id,-32601,'Method unavailable')
  const {name,arguments:args={}}=params
  if (!object(args)) return error(id,-32602,'Invalid arguments')
  let value
  if(name==='list_guides'&&Object.keys(args).length===0) value=topics
  if(name==='read_guide'&&Object.keys(args).length===1) value=guides.find(row=>row.id===args.id)
  if(!value) return error(id,-32602,'Choose a public guide ID or list_guides')
  return reply(id,{result:{content:[{type:'text',text:JSON.stringify(value)}]}})
}
